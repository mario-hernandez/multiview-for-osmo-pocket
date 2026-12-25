import Foundation
import OpenCineCore
import OpenCineMulticam

// What is about to go wrong with the running take: card, battery, sound, the hour (blocks 2 and C),
// and between takes, a camera that stops answering or runs low. The red alarm (`recordAlerts`) says
// what already went wrong, and always comes first.

/// One warning on one camera. The phone's strip, the wrist and the take's report all read this
/// value, so its fields and causes are a contract between them.
public struct MultiviewTakeWarning: Hashable, Sendable, Identifiable {
    public enum Cause: Hashable, Sendable, CaseIterable {
        case card, battery, noSound
        /// By the hour, its card or its battery will not reach the end of the planned take.
        case hours
        /// Between takes: it was ready and no longer answers.
        case quiet
    }

    /// One warning per camera and cause: a tighter one replaces the last.
    public struct ID: Hashable, Sendable {
        public let entry: MonitorEntryID
        public let cause: Cause

        public init(entry: MonitorEntryID, cause: Cause) {
            self.entry = entry
            self.cause = cause
        }
    }

    public let entry: MonitorEntryID
    public let cause: Cause
    /// The step it stands for: minutes of card, percent of battery. Nil for the other causes.
    public let level: Int?
    /// The app worked it out; the camera did not say it.
    public let estimated: Bool
    /// Until when it lasts (`hours`), or when it last spoke (`quiet`).
    public let hour: Date?
    /// What runs out first, for `hours`.
    public let limit: HoursWatch.Limit?
    /// In the operator's words, for the phone.
    public let text: String
    public var id: ID { ID(entry: entry, cause: cause) }

    public init(
        entry: MonitorEntryID, cause: Cause, level: Int? = nil, estimated: Bool = false,
        hour: Date? = nil, limit: HoursWatch.Limit? = nil, text: String
    ) {
        self.entry = entry
        self.cause = cause
        self.level = level
        self.estimated = estimated
        self.hour = hour
        self.limit = limit
        self.text = text
    }
}

extension MultiviewTakeWarning {
    /// What it says without naming the camera, so several of one camera fit on its line.
    var phrase: String {
        Self.phrase(cause, level: level, estimated: estimated, hour: hour, limit: limit)
    }

    static func phrase(
        _ cause: Cause, level: Int?, estimated: Bool, hour: Date? = nil,
        limit: HoursWatch.Limit? = nil
    ) -> String {
        let level = level ?? 0
        if let hour {
            let clock = hour.formatted(date: .omitted, time: .shortened)
            switch (cause, limit) {
            case (.hours, .card?):
                return localized("it may not reach the planned end (card, until \(clock))")
            case (.hours, .battery?):
                return localized("it may not reach the planned end (battery, until \(clock))")
            case (.quiet, _): return localized("it is not answering (last heard \(clock))")
            default: break
            }
        }
        return switch cause {
        case .card where estimated: localized("about \(level) min of card left (estimate)")
        case .card: localized("\(level) min of card left, or less")
        case .battery: localized("battery at \(level)% or less")
        case .noSound: localized("it has stopped hearing: check its microphone")
        case .hours: localized("it may not last until the end")
        case .quiet: localized("it has stopped answering")
        }
    }
}

/// The warnings on screen now. Written only when they change.
public struct MultiviewTakeWarningsState: Hashable, Sendable {
    /// In the operator's order.
    public var warnings: [MultiviewTakeWarning] = []
    /// This phone's heat is critical during a take. Not one of `warnings`: those belong to a
    /// camera, and every camera goes on recording without the phone.
    public var phoneTooHot = false
    /// The step this phone's battery has reached during a take, in percent, while nothing charges it.
    public var phoneBattery: Int?

    public init() {}

    /// One line per camera: everything that is wrong with it, together.
    public struct Line: Hashable, Sendable, Identifiable {
        public let id: MonitorEntryID
        public let text: String
        public let warnings: [MultiviewTakeWarning.ID]
    }

    public var lines: [Line] {
        var lines: [Line] = []
        for warning in warnings {
            if let last = lines.last, last.id == warning.entry {
                lines[lines.count - 1] = Line(
                    id: last.id, text: "\(last.text) · \(warning.phrase)",
                    warnings: last.warnings + [warning.id])
            } else {
                lines.append(
                    Line(id: warning.entry, text: warning.text, warnings: [warning.id]))
            }
        }
        return lines
    }

    /// Whether something here was not in `old`, or has reached a tighter step: worth a vibration.
    /// A warning that goes away, or a letter that changes, is not.
    public func hasNews(since old: Self) -> Bool {
        if phoneTooHot, !old.phoneTooHot { return true }
        if let phoneBattery, phoneBattery < old.phoneBattery ?? .max { return true }
        return warnings.contains { warning in
            guard let before = old.warnings.first(where: { $0.id == warning.id }) else {
                return true
            }
            return (warning.level ?? 0) < (before.level ?? 0)
        }
    }
}

/// What the rules remember between pulses. No view reads it.
struct MultiviewTakeWarningsMemory {
    var forecast = TakeForecast()
    var audio = AudioWatch()
    var hours = HoursWatch()
    /// Between takes: who stops answering or runs low. It outlives them, to know who is ready.
    var wait = WaitWatch()
    /// It outlives a take: what was seen in one song is not news in the next.
    var phoneBattery = PhoneBatteryWatch()
    /// A take runs, or the last camera to speak was in one.
    var taking = false
    private var phoneIsCritical = false
    private var phoneDismissed = false

    init() {}

    var phoneTooHot: Bool { phoneIsCritical && !phoneDismissed }

    /// The phone cools and heats around its limit: only a clearly cooler one ends the warning.
    mutating func read(_ heat: TakePhone.Heat?) {
        switch heat {
        case .critical: phoneIsCritical = true
        case .normal, .warm: (phoneIsCritical, phoneDismissed) = (false, false)
        case .hot, nil: break
        }
    }

    mutating func dismissPhone() { phoneDismissed = true }

    /// Which cameras hear is all that outlives a take here; what outlives it by itself says so.
    mutating func endTake() {
        forecast = TakeForecast()
        hours = HoursWatch()
        audio.endTake()
        (phoneIsCritical, phoneDismissed) = (false, false)
    }
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// Judges the running take once a second.
    func warningsTick(_ pulse: MultiviewTakePulse) {
        // Off screen no camera is heard: what was known stays as it was.
        guard pulse.hearing else { return }
        let heard = pulse.facts.filter { !$0.isStale(at: pulse.at) }
        let inTake = recordWatch.isWatching || heard.contains { $0.recording == true }
        // Every camera silent (the network fell) and their alarms dismissed: no camera has said that
        // the take ended, so what was known stays.
        let unknown = !inTake && heard.isEmpty && !pulse.facts.isEmpty
        // A camera that stopped by itself keeps its warnings under its red alarm: they may be why.
        let stopped = Set(recordWatch.alerts.filter { $0.problem == .stopped }.map(\.entry))
        if inTake || unknown {
            takeWarningsMemory.forecast.observe(pulse.facts, keeping: stopped, at: pulse.at)
        } else {
            takeWarningsMemory.endTake()
        }
        if !unknown {
            // A step on screen when the take ends has been said, touched or not.
            if takeWarningsMemory.taking, !inTake, takeWarnings.phoneBattery != nil {
                takeWarningsMemory.phoneBattery.acknowledge()
            }
            takeWarningsMemory.taking = inTake
        }
        if inTake {
            takeWarningsMemory.read(pulse.phone?.heat)
            followHours(pulse)
        }
        takeWarningsMemory.phoneBattery.observe(pulse.phone, at: pulse.at)
        takeWarningsMemory.wait.observe(
            pulse.facts, waiting: !takeWarningsMemory.taking, at: pulse.at)
        // Also between takes, when it learns which cameras hear.
        takeWarningsMemory.audio.observe(pulse.facts, keeping: stopped, at: pulse.at)
        showTakeWarnings(pulse.facts)
    }

    /// The hours of this same second are already worked out (`takeHoursTick`).
    private func followHours(_ pulse: MultiviewTakePulse) {
        let taken = pulse.take.map { $0.running ? pulse.at.timeIntervalSince($0.started) : 0 } ?? 0
        takeWarningsMemory.hours.observe(
            takeHours.short.map { short in
                HoursWatch.Short(
                    entry: short.entry, limit: short.limit == .card ? .card : .battery,
                    until: short.until)
            }, facts: pulse.facts, taken: taken, forecast: takeWarningsMemory.forecast.warnings,
            at: pulse.at)
    }

    /// The operator has seen one: it stays quiet until its next, tighter step; a camera without
    /// sound, until it hears again; the hour, for the rest of the take; and one that stopped
    /// answering or runs low between takes, for the rest of the wait.
    public func acknowledgeTakeWarning(_ id: MultiviewTakeWarning.ID) {
        switch id.cause {
        case .card: takeWarningsMemory.forecast.acknowledge(id.entry, .card)
        case .battery:
            takeWarningsMemory.forecast.acknowledge(id.entry, .battery)
            takeWarningsMemory.wait.acknowledge(id.entry, .battery)
        case .noSound: takeWarningsMemory.audio.acknowledge(id.entry)
        case .hours: takeWarningsMemory.hours.acknowledge(id.entry)
        case .quiet: takeWarningsMemory.wait.acknowledge(id.entry, .quiet)
        }
        guard takeWarnings.warnings.contains(where: { $0.id == id }) else { return }
        takeWarnings.warnings.removeAll { $0.id == id }
    }

    /// The operator has seen that the phone is too hot: quiet until it cools and heats again.
    public func acknowledgePhoneHeat() {
        takeWarningsMemory.dismissPhone()
        if takeWarnings.phoneTooHot { takeWarnings.phoneTooHot = false }
    }

    /// The operator has seen this phone's battery: quiet until its next, tighter step.
    public func acknowledgePhoneBattery() {
        takeWarningsMemory.phoneBattery.acknowledge()
        if takeWarnings.phoneBattery != nil { takeWarnings.phoneBattery = nil }
    }

    /// The stage stopped.
    func warningsStopped() {
        takeWarningsMemory = MultiviewTakeWarningsMemory()
        if takeWarnings != MultiviewTakeWarningsState() {
            takeWarnings = MultiviewTakeWarningsState()
        }
    }

    /// Letters and order are the ones on the tiles now, also after the operator moves them.
    private func showTakeWarnings(_ cameras: [TakeFacts]) {
        let forecast = takeWarningsMemory.forecast.warnings
        let deaf = takeWarningsMemory.audio.deaf
        let hours = takeWarningsMemory.hours.warnings
        let wait = takeWarningsMemory.wait.warnings
        var next = MultiviewTakeWarningsState()
        next.phoneTooHot = takeWarningsMemory.phoneTooHot
        next.phoneBattery =
            takeWarningsMemory.taking ? takeWarningsMemory.phoneBattery.level : nil
        for camera in cameras {
            func add(
                _ cause: MultiviewTakeWarning.Cause, level: Int? = nil, estimated: Bool = false,
                hour: Date? = nil, limit: HoursWatch.Limit? = nil
            ) {
                let phrase = MultiviewTakeWarning.phrase(
                    cause, level: level, estimated: estimated, hour: hour, limit: limit)
                next.warnings.append(
                    MultiviewTakeWarning(
                        entry: camera.entry, cause: cause, level: level, estimated: estimated,
                        hour: hour, limit: limit, text: "\(camera.letter): \(phrase)"))
            }
            for warning in forecast where warning.entry == camera.entry {
                add(
                    warning.cause == .card ? .card : .battery, level: warning.level,
                    estimated: warning.estimated)
            }
            if deaf.contains(camera.entry) { add(.noSound) }
            for short in hours where short.entry == camera.entry {
                add(.hours, estimated: true, hour: short.until, limit: short.limit)
            }
            for warning in wait where warning.entry == camera.entry {
                switch warning.cause {
                case .quiet: add(.quiet, hour: warning.since)
                case .battery: add(.battery, level: WaitWatch.lowBattery)
                }
            }
        }
        if next != takeWarnings { takeWarnings = next }
    }
}
