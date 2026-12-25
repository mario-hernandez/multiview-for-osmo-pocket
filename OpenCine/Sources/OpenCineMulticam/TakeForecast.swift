import Foundation
import OpenCineCore

/// Says, while a take runs, that a camera is about to run out of card or battery, in time to do
/// something about it. `RecordWatch` answers for what already went wrong; this, for what will. It
/// only reads the cameras' own facts: it never asks them, and never sends them anything.
///
/// Each step speaks once per camera and take. A value that wobbles around it does not repeat it,
/// and a camera that goes quiet keeps what was last known of it.
public struct TakeForecast: Hashable, Sendable {
    public enum Cause: Hashable, Sendable, CaseIterable {
        case card, battery
    }

    public struct Warning: Hashable, Sendable {
        public let entry: MonitorEntryID
        public let cause: Cause
        /// The step it stands for: minutes of card, percent of battery.
        public let level: Int
        /// The app worked it out; the camera did not count it.
        public let estimated: Bool

        public init(entry: MonitorEntryID, cause: Cause, level: Int, estimated: Bool = false) {
            self.entry = entry
            self.cause = cause
            self.level = level
            self.estimated = estimated
        }
    }

    /// Minutes of card left, loosest first.
    public static let cardSteps = [10, 3]
    /// Percent of battery left, loosest first.
    public static let batterySteps = [20, 10, 5]
    /// A camera unplugged for less than this still counts as charging: a loose cable must not
    /// make its warning come and go.
    static let unpluggedAfter: TimeInterval = 10

    private struct Take: Hashable, Sendable {
        var card = WarningSteps()
        var battery = WarningSteps()
        var meter = CardMeter()
        var chargedAt: Date?
        var charging = false
        var charge = ChargeTrend()
    }

    private var roll = TakeRoll()
    private var takes: [MonitorEntryID: Take] = [:]
    /// What the operator should know now, in the order the cameras were read.
    public private(set) var warnings: [Warning] = []

    public init() {}

    /// - Parameter stopped: cameras that stopped by themselves. They keep their warnings, which
    ///   may well be the reason; every other camera's end with its take.
    public mutating func observe(
        _ facts: [TakeFacts], keeping stopped: Set<MonitorEntryID> = [], at now: Date
    ) {
        roll.observe(facts, keeping: stopped, at: now)
        takes = takes.filter { roll.cameras.contains($0.key) }
        for camera in facts where roll.cameras.contains(camera.entry) && !camera.isStale(at: now) {
            var take = takes[camera.entry] ?? Take()
            if camera.recording == true, let left = take.meter.read(camera, at: now) {
                take.card.read(
                    left.minutes, steps: Self.cardSteps, estimated: left.estimated, at: now)
            }
            if camera.charging == true { take.chargedAt = now }
            take.charging =
                take.chargedAt.map { now.timeIntervalSince($0) < Self.unpluggedAfter } ?? false
            if let percent = camera.batteryPercent {
                take.battery.read(Double(percent), steps: Self.batterySteps, at: now)
                if take.charging { take.charge.read(percent) } else { take.charge = ChargeTrend() }
            }
            takes[camera.entry] = take
        }
        warnings = facts.flatMap { shown($0.entry) }
    }

    /// The operator has seen one: quiet until its next, tighter step.
    public mutating func acknowledge(_ entry: MonitorEntryID, _ cause: Cause) {
        switch cause {
        case .card: takes[entry]?.card.dismissed = true
        case .battery: takes[entry]?.battery.dismissed = true
        }
        warnings.removeAll { $0.entry == entry && $0.cause == cause }
    }

    private func shown(_ entry: MonitorEntryID) -> [Warning] {
        guard let take = takes[entry] else { return [] }
        var shown: [Warning] = []
        if let level = take.card.reached, !take.card.dismissed {
            shown.append(
                Warning(entry: entry, cause: .card, level: level, estimated: take.card.estimated))
        }
        if let level = take.battery.reached, !take.battery.dismissed,
            !take.charging || take.charge.falls
        {
            shown.append(Warning(entry: entry, cause: .battery, level: level))
        }
        return shown
    }
}

/// Which cameras are in the running take, by their own word: from the first report that says it
/// records until it has said otherwise for a few seconds. A camera that goes quiet stays in.
struct TakeRoll: Hashable, Sendable {
    /// One odd idle report ends nothing.
    static let endsAfter: TimeInterval = 3

    private(set) var cameras: Set<MonitorEntryID> = []
    private var idleSince: [MonitorEntryID: Date] = [:]

    /// - Parameter stopped: cameras that stopped by themselves: the take still waits for them.
    mutating func observe(
        _ facts: [TakeFacts], keeping stopped: Set<MonitorEntryID>, at now: Date
    ) {
        cameras.formIntersection(facts.map(\.entry))
        for camera in facts where !camera.isStale(at: now) {
            guard let recording = camera.recording else { continue }
            if recording {
                cameras.insert(camera.entry)
                idleSince[camera.entry] = nil
            } else if cameras.contains(camera.entry), !stopped.contains(camera.entry) {
                let since = idleSince[camera.entry] ?? now
                idleSince[camera.entry] = since
                if now.timeIntervalSince(since) >= Self.endsAfter { cameras.remove(camera.entry) }
            }
        }
        idleSince = idleSince.filter { cameras.contains($0.key) }
    }
}

/// The steps of one warning, on one camera or on the phone: each speaks once, as the value falls
/// past it.
struct WarningSteps: Hashable, Sendable {
    /// One odd reading raises nothing, and clears nothing.
    static let confirmedAfter: TimeInterval = 1
    /// How far over its step a value must climb for the step to be past: a battery that charged,
    /// or a reading that was wrong. Less than that is the same value wobbling.
    static let margin = 5.0

    /// The tightest step reached; nil while there is nothing to say.
    private(set) var reached: Int?
    /// Whether that step was reached on a figure the app worked out.
    private(set) var estimated = false
    /// The operator has seen the step reached.
    var dismissed = false
    private var changingSince: Date?

    /// - Parameter steps: loosest first.
    mutating func read(_ value: Double, steps: [Int], estimated: Bool = false, at now: Date) {
        let step = steps.last { value <= Double($0) }
        let tighter = step.map { step in reached.map { step < $0 } ?? true } ?? false
        let past = reached.map { value >= Double($0) + Self.margin } ?? false
        guard tighter || past else {
            changingSince = nil
            return
        }
        let since = changingSince ?? now
        changingSince = since
        guard now.timeIntervalSince(since) >= Self.confirmedAfter else { return }
        reached = step
        self.estimated = estimated
        // Back up to a looser step: whoever dismissed the tighter one already knows it.
        dismissed = dismissed && !tighter && step != nil
        changingSince = nil
    }
}

/// Which way a battery goes while it is plugged in: a charger weaker than the device only slows
/// the fall, and then "charging" is no reason to be quiet.
struct ChargeTrend: Hashable, Sendable {
    /// Less than this is the same value wobbling.
    static let margin = 3

    private(set) var falls = false
    /// The farthest it has gone that way.
    private var farthest: Int?
    /// One odd reading turns nothing: a value counts the second time it is read.
    private var last: Int?

    mutating func read(_ percent: Int) {
        defer { last = percent }
        guard percent == last else { return }
        let from = farthest ?? percent
        if falls ? percent >= from + Self.margin : percent <= from - Self.margin {
            falls.toggle()
            farthest = percent
        } else {
            farthest = falls ? min(from, percent) : max(from, percent)
        }
    }
}

/// How long one camera's card lasts: its own count or, where it gives none, the pace at which this
/// take eats the free space, once it has been measured.
private struct CardMeter: Hashable, Sendable {
    /// A running count moves at least once a minute. One that has not is no longer counting, and
    /// the time since is taken off it.
    static let countStands: TimeInterval = 90
    /// The least time between the first and the last drop of the free space that gives a pace.
    static let measuredOver: TimeInterval = 60

    private struct Reading: Hashable, Sendable {
        var value: Double
        var at: Date
    }

    /// The camera's own count, in seconds, and when it last moved.
    private var count: Reading?
    private var free: Double?
    /// The first and the last time the free space went down. Between drops it says nothing: some
    /// cameras report it in large steps.
    private var firstDrop: Reading?
    private var lastDrop: Reading?
    private var drops = 0

    mutating func read(_ camera: TakeFacts, at now: Date) -> (minutes: Double, estimated: Bool)? {
        if let bytes = camera.freeBytes { follow(Double(bytes), at: now) }
        if let seconds = camera.cardSeconds.map({ Double($0) }), seconds != count?.value {
            count = Reading(value: seconds, at: now)
        }
        guard let count else {
            return measured(at: now).map { (minutes: max(0, $0) / 60, estimated: true) }
        }
        let since = now.timeIntervalSince(count.at)
        if camera.cardSeconds != nil, since <= Self.countStands { return (count.value / 60, false) }
        return (max(0, count.value - since) / 60, true)
    }

    private mutating func follow(_ bytes: Double, at now: Date) {
        guard let before = free else {
            free = bytes
            return
        }
        guard bytes != before else { return }
        free = bytes
        guard bytes < before else {
            // More room than before: another card, or a file closed. The pace starts again.
            (firstDrop, lastDrop, drops) = (nil, nil, 0)
            return
        }
        let drop = Reading(value: bytes, at: now)
        if firstDrop == nil {
            firstDrop = drop
        } else {
            lastDrop = drop
            drops += 1
        }
    }

    /// Seconds left at this take's own pace; nil until it is known.
    private func measured(at now: Date) -> Double? {
        guard let firstDrop, let lastDrop else { return nil }
        let span = lastDrop.at.timeIntervalSince(firstDrop.at)
        guard span >= Self.measuredOver, firstDrop.value > lastDrop.value else { return nil }
        let pace = (firstDrop.value - lastDrop.value) / span
        // Since the last drop some more is gone, but never more than a drop's worth: a figure that
        // stops moving must not run out by itself.
        let since = min(now.timeIntervalSince(lastDrop.at), span / Double(drops))
        return lastDrop.value / pace - since
    }
}
