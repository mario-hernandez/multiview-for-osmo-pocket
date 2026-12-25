import Foundation
import OpenCineCore
import OpenCineMulticam

// Until what hour each camera and this phone last (block B). It reads and never sends an order.

/// What the ready sheet says of the hours. Written only when it changes.
public struct MultiviewTakeHoursState: Hashable, Sendable {
    /// What a camera runs out of first.
    public typealias Limit = TakeHours.Limit

    /// A camera of the running take that will not reach the end planned for it.
    public struct Short: Hashable, Sendable {
        public let entry: MonitorEntryID
        public let limit: Limit
        public let until: Date

        public init(entry: MonitorEntryID, limit: Limit, until: Date) {
            self.entry = entry
            self.limit = limit
            self.until = until
        }
    }

    /// Empty outside a take, and while nothing is known: never a guess. The warnings of the same
    /// second read it.
    public var short: [Short] = []
    /// Nil while the cameras are not heard, and on an empty stage.
    public var line: MultiviewTakeHoursLine?

    public init() {}
}

/// The hours in the operator's words. They live apart from the ready sentence: a figure that moves
/// by itself there would close the question about recording.
public struct MultiviewTakeHoursLine: Hashable, Sendable {
    /// "They last until 22:40 · B runs out first, battery"; nil while no hour is known.
    public let text: String?
    /// Something ends before the take planned: it is amber.
    public let warning: String?
    /// What is not counted in that hour, and why.
    public let notes: [String]
}

public enum MultiviewTakeHoursCopy {
    /// As this phone prints its clock.
    public static func hour(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// - Parameters:
    ///   - readings: with their hours as they are to be printed.
    ///   - falls: something ends before `minutes` have gone by.
    static func line(
        _ readings: [TakeHours.Reading], letters: [MonitorEntryID: String], falls: Bool, minutes: Int
    ) -> MultiviewTakeHoursLine {
        var first: (reading: TakeHours.Reading, hour: Date)?
        for reading in readings {
            guard case .hour(let hour) = reading.until else { continue }
            if let known = first, known.hour <= hour { continue }
            first = (reading, hour)
        }
        // Whatever is not known may end before.
        let whole = !readings.contains { $0.until == .learning || $0.until == .unsaid }
        let text = first.map { sentence($0.reading, hour($0.hour), letters: letters, whole: whole) }

        func who(_ limit: TakeHours.Limit, _ until: TakeHours.Until) -> String? {
            let names = readings.filter { $0.limit == limit && $0.until == until }.map {
                name($0.owner, letters)
            }
            return names.isEmpty ? nil : MultiviewReadinessCopy.list(names)
        }
        var notes: [String] = []
        if let cards = who(.card, .learning) {
            notes.append(localized("Card of \(cards): known once you have recorded for a while"))
        }
        if let batteries = who(.battery, .learning) {
            notes.append(
                localized("Battery of \(batteries): known once you have recorded for a while"))
        }
        if let charging = who(.battery, .charging) {
            notes.append(localized("Not counting the battery of \(charging), which is charging"))
        }
        if text != nil {
            notes.append(localized("Worked out as if they all recorded from now on"))
        }
        return MultiviewTakeHoursLine(
            text: text, warning: falls ? localized("Not enough for \(minutes) min") : nil,
            notes: notes)
    }

    private static func sentence(
        _ first: TakeHours.Reading, _ hour: String, letters: [MonitorEntryID: String], whole: Bool
    ) -> String {
        let limit = MultiviewReadinessCopy.name(first.limit == .card ? .card : .battery)
        guard case .camera(let entry) = first.owner else {
            return whole
                ? localized("They last until \(hour) · this phone runs out first, \(limit)")
                : localized("Until \(hour) at most · this phone, \(limit)")
        }
        let letter = letters[entry] ?? ""
        guard whole else { return localized("Until \(hour) at most · \(letter), \(limit)") }
        return letters.count == 1
            ? localized("It lasts until \(hour), \(limit)")
            : localized("They last until \(hour) · \(letter) runs out first, \(limit)")
    }

    private static func name(_ owner: TakeHours.Owner, _ letters: [MonitorEntryID: String]) -> String {
        switch owner {
        case .camera(let entry): letters[entry] ?? ""
        case .phone: localized("this phone")
        }
    }
}

/// What the rule remembers between pulses. No view reads it.
struct MultiviewTakeHoursMemory {
    /// What an hour on screen is about.
    struct Place: Hashable {
        let owner: TakeHours.Owner
        let limit: TakeHours.Limit
    }

    /// Less than a minute short is not short.
    static let slack: TimeInterval = 60
    /// Once short, a camera has to gain this much not to be.
    static let regained: TimeInterval = 300
    /// The least time between two writes of what is being learned in a take.
    static let keepsEvery: TimeInterval = 600

    var hours = TakeHours()
    /// What earlier sessions learned has been read.
    var loaded = false
    /// The last `BatteryPace.revision` that was kept, and when.
    var kept = 0
    var keptAt: Date?
    /// The hours on screen.
    var shown: [Place: Date] = [:]
    /// The cameras that were short a second ago: one odd figure is no news.
    var falling: Set<MonitorEntryID> = []

    init() {}
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// Works the hours out once a second, before the warnings.
    func takeHoursTick(_ pulse: MultiviewTakePulse) {
        guard pulse.hearing else {
            // Just back, or off screen: what was true before is not known to be true now.
            if takeHours != MultiviewTakeHoursState() { takeHours = MultiviewTakeHoursState() }
            return
        }
        if !takeHoursMemory.loaded, let host {
            takeHoursMemory.loaded = true
            if let saved = host.takeValue(.batteryPace) {
                takeHoursMemory.hours = TakeHours(battery: TakeHours.BatteryPace(data: saved))
            }
        }
        let keys = batteryKeys()
        takeHoursMemory.hours.observe(pulse.facts, keys: keys, phone: pulse.phone, at: pulse.at)
        keepBatteryPace(at: pulse.at, closing: false)
        judgeHours(pulse)
    }

    /// The stage stopped.
    func takeHoursStopped() {
        keepBatteryPace(at: clock.date(), closing: true)
        takeHoursMemory = MultiviewTakeHoursMemory()
        if takeHours != MultiviewTakeHoursState() { takeHours = MultiviewTakeHoursState() }
    }

    /// How each camera is known in every session: its entry is new in each one.
    func batteryKeys() -> [MonitorEntryID: String] {
        var keys: [MonitorEntryID: String] = [:]
        for slot in memberSlots {
            guard let camera = members[slot].camera else { continue }
            keys[members[slot].entryID] = describe(camera).id.uuidString
        }
        return keys
    }

    func judgeHours(_ pulse: MultiviewTakePulse) {
        let readings = takeHoursMemory.hours.readings(
            pulse.facts, keys: batteryKeys(), phone: pulse.phone, cards: readinessMemory.pace,
            at: pulse.at)
        let printed = readings.map { settle($0) }
        let started = pulse.take.flatMap { $0.running ? $0.started : nil }
        let minutes = presentation.plannedMinutes
        let end = (started ?? pulse.at).addingTimeInterval(TimeInterval(minutes * 60))
        var next = takeHours
        next.short = started == nil ? [] : short(pulse, readings, printed, end)
        if started == nil { takeHoursMemory.falling = [] }
        if pulse.facts.isEmpty {
            next.line = nil
        } else {
            let falls = readings.contains { reading in
                if case .hour(let hour) = reading.until { hour < end } else { false }
            }
            let letters = Dictionary(
                pulse.facts.map { ($0.entry, $0.letter) }, uniquingKeysWith: { a, _ in a })
            next.line = MultiviewTakeHoursCopy.line(
                printed, letters: letters, falls: falls, minutes: minutes)
        }
        if next != takeHours { takeHours = next }
    }

    /// The same reading with the hour that is printed.
    private func settle(_ reading: TakeHours.Reading) -> TakeHours.Reading {
        guard case .hour(let hour) = reading.until else { return reading }
        let place = MultiviewTakeHoursMemory.Place(owner: reading.owner, limit: reading.limit)
        let shown = TakeHours.settled(hour, shown: takeHoursMemory.shown[place])
        takeHoursMemory.shown[place] = shown
        return TakeHours.Reading(owner: reading.owner, limit: reading.limit, until: .hour(shown))
    }

    /// The cameras of the running take that do not reach `end`, each with what runs out first.
    private func short(
        _ pulse: MultiviewTakePulse, _ readings: [TakeHours.Reading],
        _ printed: [TakeHours.Reading], _ end: Date
    ) -> [MultiviewTakeHoursState.Short] {
        let before = takeHoursMemory.falling
        let said = Set(takeHours.short.map(\.entry))
        var falling: Set<MonitorEntryID> = []
        var short: [MultiviewTakeHoursState.Short] = []
        for fact in pulse.facts where fact.recording == true && !fact.isStale(at: pulse.at) {
            var first: (hour: Date, limit: TakeHours.Limit, printed: Date)?
            for (reading, onScreen) in zip(readings, printed) where reading.owner == .camera(fact.entry) {
                guard case .hour(let hour) = reading.until, case .hour(let shown) = onScreen.until
                else { continue }
                if let known = first, known.hour <= hour { continue }
                first = (hour, reading.limit, shown)
            }
            let margin =
                said.contains(fact.entry)
                ? MultiviewTakeHoursMemory.regained : -MultiviewTakeHoursMemory.slack
            guard let first, first.hour < end.addingTimeInterval(margin) else { continue }
            falling.insert(fact.entry)
            guard before.contains(fact.entry) else { continue }
            short.append(.init(entry: fact.entry, limit: first.limit, until: first.printed))
        }
        takeHoursMemory.falling = falling
        return short
    }

    /// Keeps what was learned: when a take ends, and now and then while it runs.
    private func keepBatteryPace(at now: Date, closing: Bool) {
        let battery = takeHoursMemory.hours.battery
        guard takeHoursMemory.loaded, battery.revision != takeHoursMemory.kept else { return }
        let due =
            takeHoursMemory.keptAt.map {
                now.timeIntervalSince($0) >= MultiviewTakeHoursMemory.keepsEvery
            } ?? true
        guard closing || !battery.measuring || due, let data = battery.data else { return }
        takeHoursMemory.kept = battery.revision
        takeHoursMemory.keptAt = now
        host?.keepTakeValue(data, .batteryPace)
    }
}
