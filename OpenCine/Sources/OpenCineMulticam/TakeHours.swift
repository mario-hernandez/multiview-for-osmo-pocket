import Foundation
import OpenCineCore

/// Until what hour each camera and this phone last, were they all to record from now on: the card
/// and the battery of each camera, and the phone's battery. It only reads what they say of
/// themselves, and never guesses: a battery has an hour once its own pace has been measured.
public struct TakeHours: Hashable, Sendable {
    /// What runs out.
    public enum Limit: Hashable, Sendable, CaseIterable { case card, battery }

    public enum Owner: Hashable, Sendable {
        case camera(MonitorEntryID)
        case phone
    }

    public enum Until: Hashable, Sendable {
        case hour(Date)
        /// A battery that charges does not run out.
        case charging
        /// It will be known once it has recorded for a while.
        case learning
        /// Its camera, or the phone, does not say what it takes to know it.
        case unsaid
    }

    public struct Reading: Hashable, Sendable {
        public let owner: Owner
        public let limit: Limit
        public let until: Until

        public init(owner: Owner, limit: Limit, until: Until) {
            self.owner = owner
            self.limit = limit
            self.until = until
        }
    }

    /// A camera's own count of its card, and when it last moved.
    private struct Count: Hashable, Sendable {
        let seconds: Int
        let at: Date
    }

    public private(set) var battery: BatteryPace
    /// Only of the cameras that record.
    private var counts: [MonitorEntryID: Count] = [:]

    public init(battery: BatteryPace = BatteryPace()) { self.battery = battery }

    /// Once a second.
    /// - Parameter keys: each camera's own name between sessions: its entry changes in each one.
    public mutating func observe(
        _ facts: [TakeFacts], keys: [MonitorEntryID: String], phone: TakePhone?, at now: Date
    ) {
        let present = Set(facts.map(\.entry))
        counts = counts.filter { present.contains($0.key) }
        let answering = facts.filter { !$0.isStale(at: now) }
        for fact in answering {
            if fact.recording == false {
                counts[fact.entry] = nil
            } else if fact.recording == true, let seconds = fact.cardSeconds,
                counts[fact.entry]?.seconds != seconds
            {
                counts[fact.entry] = Count(seconds: seconds, at: now)
            }
            if let key = keys[fact.entry] { battery.observe(Self.device(fact, key), at: now) }
        }
        guard let phone else { return }
        // What this phone spends is learned while it watches a take.
        let words = answering.map(\.recording)
        let recording: Bool? =
            words.contains(true) ? true : words.isEmpty || words.contains(nil) ? nil : false
        battery.observe(Self.device(phone, recording: recording), at: now)
    }

    /// Everything that is looked at, in the order of `facts` and the phone last.
    /// - Parameter cards: what earlier takes proved about the cards that count no minutes.
    public func readings(
        _ facts: [TakeFacts], keys: [MonitorEntryID: String], phone: TakePhone?,
        cards: TakeReadiness.CardPace = TakeReadiness.CardPace(), at now: Date
    ) -> [Reading] {
        var readings: [Reading] = []
        for fact in facts {
            let quiet = fact.isStale(at: now)
            let left = keys[fact.entry].map { battery.left(Self.device(fact, $0), at: now) }
            readings.append(
                Reading(
                    owner: .camera(fact.entry), limit: .card,
                    until: quiet ? .unsaid : card(fact, cards, at: now)))
            readings.append(
                Reading(
                    owner: .camera(fact.entry), limit: .battery,
                    until: quiet ? .unsaid : Self.until(left ?? .unsaid, at: now)))
        }
        if let phone {
            let left = battery.left(Self.device(phone, recording: nil), at: now)
            readings.append(
                Reading(owner: .phone, limit: .battery, until: Self.until(left, at: now)))
        }
        return readings
    }

    /// Seconds of battery of the cameras for which they are known.
    public func batterySeconds(
        _ facts: [TakeFacts], keys: [MonitorEntryID: String], at now: Date
    ) -> [MonitorEntryID: TimeInterval] {
        var seconds: [MonitorEntryID: TimeInterval] = [:]
        for fact in facts where !fact.isStale(at: now) {
            guard let key = keys[fact.entry],
                case .seconds(let left) = battery.left(Self.device(fact, key), at: now)
            else { continue }
            seconds[fact.entry] = left
        }
        return seconds
    }

    /// The hour to print: five minutes down, and still the one already `shown` until the hour is
    /// earlier than that, or ten minutes later. A figure that moves all the time is not read.
    public static func settled(_ hour: Date, shown: Date?) -> Date {
        if let shown, shown <= hour, hour.timeIntervalSince(shown) < 600 { return shown }
        let five = (hour.timeIntervalSinceReferenceDate / 300).rounded(.down) * 300
        return Date(timeIntervalSinceReferenceDate: five)
    }

    private func card(_ fact: TakeFacts, _ cards: TakeReadiness.CardPace, at now: Date) -> Until {
        if let seconds = fact.cardSeconds {
            // While it records, from when the count last moved: one that has stopped counting must
            // not put its hour off for ever.
            let count = fact.recording == true ? counts[fact.entry] : nil
            let from = count.map { $0.seconds == seconds ? $0.at : now } ?? now
            return .hour(from.addingTimeInterval(TimeInterval(seconds)))
        }
        if let seconds = cards.seconds(for: fact) {
            return .hour(now.addingTimeInterval(TimeInterval(seconds)))
        }
        return fact.freeBytes == nil ? .unsaid : .learning
    }

    private static func until(_ left: BatteryPace.Left, at now: Date) -> Until {
        switch left {
        case .seconds(let seconds): .hour(now.addingTimeInterval(seconds))
        case .charging: .charging
        case .learning: .learning
        case .unsaid: .unsaid
        }
    }

    private static func device(_ fact: TakeFacts, _ key: String) -> BatteryPace.Device {
        BatteryPace.Device(
            id: key, format: fact.resolution.flatMap { size in fact.fps.map { "\(size) \($0)p" } },
            percent: fact.batteryPercent, charging: fact.charging, recording: fact.recording)
    }

    private static func device(_ phone: TakePhone, recording: Bool?) -> BatteryPace.Device {
        BatteryPace.Device(
            id: "phone", format: "stage", percent: phone.batteryPercent, charging: phone.charging,
            recording: recording)
    }
}

extension TakeHours {
    /// How fast each battery falls while it records, measured on its own takes and kept between
    /// sessions. A camera spends more at 60p than at 25p: each format has its own pace, and one
    /// never tried is not known.
    public struct BatteryPace: Hashable, Sendable {
        /// One battery as it says it is now.
        public struct Device: Hashable, Sendable {
            /// The same in every session. Never a serial number.
            public let id: String
            /// What it records; nil until it is known.
            public let format: String?
            /// 0...100.
            public let percent: Int?
            public let charging: Bool?
            public let recording: Bool?

            public init(
                id: String, format: String?, percent: Int?, charging: Bool? = nil,
                recording: Bool? = nil
            ) {
                self.id = id
                self.format = format
                self.percent = percent
                self.charging = charging
                self.recording = recording
            }
        }

        public enum Left: Hashable, Sendable {
            case seconds(TimeInterval)
            case charging
            /// Not measured yet in this format.
            case learning
            /// It has not said its charge.
            case unsaid
        }

        private struct Learned: Hashable, Sendable, Codable {
            /// Percent.
            let perSecond: Double
            /// How many points its gauge falls at once: a phone may move five by five.
            let step: Int
            let at: Date
        }

        /// The last of a battery is not counted on.
        public static let reserve = 5
        /// A shorter take says little of a long one.
        public static let learnsAfter: TimeInterval = 600
        /// Points that have to fall, from one drop to another, to give a pace.
        static let leastFall = 3
        /// A camera unplugged for less than this still counts as charging, as in `TakeForecast`.
        static let unpluggedAfter: TimeInterval = 10
        /// One odd idle report ends nothing.
        static let endsAfter: TimeInterval = 3
        /// Batteries remembered.
        static let most = 12

        /// By battery, and then by format.
        private var learned: [String: [String: Learned]] = [:]
        private var meters: [String: Meter] = [:]
        private var chargedAt: [String: Date] = [:]
        /// It moves when something was learned: time to keep `data` again.
        public private(set) var revision = 0

        public init() {}

        /// - Parameter data: what `data` gave in an earlier session.
        public init(data: Data) {
            let saved =
                (try? JSONDecoder().decode([String: [String: Learned]].self, from: data)) ?? [:]
            learned = saved.mapValues { $0.filter { $0.value.perSecond > 0 } }
        }

        /// What was learned, to be kept between sessions.
        public var data: Data? {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try? encoder.encode(learned)
        }

        /// A take is being measured.
        public var measuring: Bool { !meters.isEmpty }

        /// Once a second.
        public mutating func observe(_ device: Device, at now: Date) {
            if device.charging == true { chargedAt[device.id] = now }
            // What falls, or does not, with a charger on says nothing of the battery alone.
            if charges(device.id, at: now) {
                meters[device.id] = nil
                return
            }
            guard device.recording == true else {
                guard device.recording == false, var meter = meters[device.id] else { return }
                let since = meter.idleSince ?? now
                meter.idleSince = since
                let over = now.timeIntervalSince(since) >= Self.endsAfter
                meters[device.id] = over ? nil : meter
                return
            }
            guard let percent = device.percent, let format = device.format else { return }
            var meter = Meter(format: format, percent: percent, at: now)
            if let running = meters[device.id], running.format == format { meter = running }
            meter.idleSince = nil
            meter.read(percent, at: now)
            meters[device.id] = meter
            if let pace = meter.pace(at: now) {
                learn(pace, step: meter.step, device.id, format, at: now)
            }
        }

        /// How long it lasts recording from now on, down to the reserve.
        public func left(_ device: Device, at now: Date) -> Left {
            if device.charging == true || charges(device.id, at: now) { return .charging }
            guard let percent = device.percent else { return .unsaid }
            let meter = meters[device.id].flatMap { $0.format == device.format ? $0 : nil }
            let charge = (meter?.low.percent ?? percent) - Self.reserve
            guard charge > 0 else { return .seconds(0) }
            let known = device.format.flatMap { learned[device.id]?[$0] }
            guard let pace = meter?.pace(at: now) ?? known?.perSecond else { return .learning }
            guard let meter else { return .seconds(Double(charge) / pace) }
            // In a take it has not fallen faster than this, whatever was learned before: one that
            // is plugged in without saying so does not fall at all.
            let step = Double(max(meter.step, known?.step ?? 1))
            let slowest = min(pace, meter.fastest(step: step, at: now))
            // Since its last drop some more is gone, but never more than the next one.
            let since = min(now.timeIntervalSince(meter.low.at), step / slowest)
            return .seconds(max(0, Double(charge) / slowest - since))
        }

        private func charges(_ id: String, at now: Date) -> Bool {
            chargedAt[id].map { now.timeIntervalSince($0) < Self.unpluggedAfter } ?? false
        }

        private mutating func learn(
            _ pace: Double, step: Int, _ id: String, _ format: String, at now: Date
        ) {
            let before = learned[id]?[format]
            guard before?.perSecond != pace || before?.step != step else { return }
            learned[id, default: [:]][format] = Learned(perSecond: pace, step: step, at: now)
            revision += 1
            guard learned.count > Self.most else { return }
            let last = learned.mapValues { $0.values.map(\.at).max() ?? .distantPast }
            if let oldest = last.min(by: { $0.value < $1.value })?.key { learned[oldest] = nil }
        }
    }

    /// One battery through one take. Its pace goes from one drop to another: between two of them
    /// the gauge does not say how much is left of its last point.
    private struct Meter: Hashable, Sendable {
        struct Mark: Hashable, Sendable {
            let percent: Int
            let at: Date
        }

        /// Up by this much, somebody charged it or changed it. Less is the same value wobbling.
        static let charged = 3

        let format: String
        let start: Mark
        private var first: Mark?
        /// The last drop, or the start.
        private(set) var low: Mark
        private(set) var step = 1
        var idleSince: Date?
        private var seen: Int
        private var readAt: Date
        /// The value read now came right after another: the app was not away in between.
        private var followed = true

        init(format: String, percent: Int, at now: Date) {
            self.format = format
            start = Mark(percent: percent, at: now)
            low = start
            seen = percent
            readAt = now
        }

        /// One odd reading is not believed: a value counts the second time it is read.
        mutating func read(_ percent: Int, at now: Date) {
            let sure = percent == seen
            if !sure { followed = now.timeIntervalSince(readAt) <= 5 }
            seen = percent
            readAt = now
            guard sure else { return }
            if percent >= low.percent + Self.charged {
                self = Meter(format: format, percent: percent, at: now)
                return
            }
            guard percent < low.percent else { return }
            if followed { step = max(step, min(10, low.percent - percent)) }
            low = Mark(percent: percent, at: now)
            if first == nil { first = low }
        }

        /// Percent a second; nil until ten minutes have been seen.
        func pace(at now: Date) -> Double? {
            guard now.timeIntervalSince(start.at) >= BatteryPace.learnsAfter, let first,
                first.percent - low.percent >= BatteryPace.leastFall
            else { return nil }
            let span = low.at.timeIntervalSince(first.at)
            return span > 0 ? Double(first.percent - low.percent) / span : nil
        }

        /// The most it can have fallen in this take, percent a second.
        func fastest(step: Double, at now: Date) -> Double {
            let elapsed = now.timeIntervalSince(start.at)
            return elapsed > 0
                ? (Double(start.percent - low.percent) + step) / elapsed : .infinity
        }
    }
}
