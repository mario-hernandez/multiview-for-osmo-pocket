import Foundation

// What the wrist needs besides the cameras' state to be trusted in the dark: that its touches make
// no sound, and that its hour of alerts does not run out in silence.

/// Whether the watch beeps. Every touch also sounds unless the watch is in silent mode, the cameras
/// would record it, and an app can neither read that mode nor set it. So the wrist gives one touch
/// on purpose, before the first take, and asks.
public struct WatchSilenceCheck: Codable, Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// The touch has just been given: did it sound?
        case asking
        /// It did: how to silence the watch.
        case explaining
    }

    /// One answer is good for the day. Counted in hours, so midnight in the middle of a job is not
    /// a new day.
    public static let every: TimeInterval = 12 * 3600
    /// Without an answer it asks again, but not at every glance and not for ever.
    public static let again: TimeInterval = 5 * 60
    public static let times = 3
    /// The cameras must say for this long that they are idle.
    static let idleFor: TimeInterval = 3
    static let asksFor: TimeInterval = 45
    /// Longer: finding the bell takes the operator out of the app.
    static let explainsFor: TimeInterval = 180

    /// What is on the wrist now.
    public private(set) var step: Step?
    private var stepSince: Date?
    private var idleSince: Date?
    private var answeredAt: Date?
    private var askedAt: Date?
    private var asked = 0

    /// Only what outlives the app: a question is never found open.
    private enum CodingKeys: String, CodingKey { case answeredAt, askedAt, asked }

    public init() {}

    /// Call it once a second. True when it has just begun to ask: give the touch now.
    /// - Parameter looking: the operator has the app in front of him and nothing else to read.
    public mutating func observe(_ group: WatchGroup?, looking: Bool, at now: Date) -> Bool {
        if step != nil {
            let limit = step == .asking ? Self.asksFor : Self.explainsFor
            let open = stepSince.map { now.timeIntervalSince($0) } ?? limit
            // A take that starts, also from the phone, takes the question away.
            if group == nil || group?.anyRecording == true || open >= limit { close() }
            return false
        }
        // A camera that does not say what it does may be recording, and it would hear the watch.
        guard let group, !group.isStale(at: now), group.phoneActive, group.press != .waiting,
            !group.cameras.isEmpty, group.cameras.allSatisfy({ $0.recording == false }),
            group.alerts.isEmpty
        else {
            idleSince = nil
            return false
        }
        let since = idleSince ?? now
        idleSince = since
        guard looking, now.timeIntervalSince(since) >= Self.idleFor, isDue(at: now) else { return false }
        if !within(Self.every, of: askedAt, at: now) { asked = 0 }
        asked += 1
        begin(.asking, at: now)
        return true
    }

    /// The operator's answer. A watch that sounded is explained, and asked about again.
    public mutating func answer(sounded: Bool, at now: Date) {
        guard step == .asking else { return }
        if sounded {
            begin(.explaining, at: now)
        } else {
            answeredAt = now
            close()
        }
    }

    /// The operator has silenced it: the same touch and the same question.
    public mutating func askAgain(at now: Date) { begin(.asking, at: now) }

    /// Something else needs the screen.
    public mutating func close() {
        step = nil
        stepSince = nil
        idleSince = nil
    }

    private mutating func begin(_ next: Step, at now: Date) {
        step = next
        stepSince = now
        if next == .asking { askedAt = now }
    }

    private func isDue(at now: Date) -> Bool {
        if within(Self.every, of: answeredAt, at: now) { return false }
        guard within(Self.every, of: askedAt, at: now) else { return true }
        return asked < Self.times && !within(Self.again, of: askedAt, at: now)
    }

    /// A date in the future comes from a clock that was put back: it says nothing.
    private func within(_ span: TimeInterval, of date: Date?, at now: Date) -> Bool {
        guard let date else { return false }
        return (0..<span).contains(now.timeIntervalSince(date))
    }
}

/// When to say that the hour watchOS grants is running out. A look at the watch renews it, so it is
/// said while there is still time to look: during a take, and also between takes, where a wait of
/// two hours is the usual thing and the cameras are guarded all the same.
public struct WatchHourReminder: Equatable, Sendable {
    /// Seconds left when it is first said.
    public static let first: TimeInterval = 10 * 60
    /// Between takes, seconds left when it is said again, for the last time.
    public static let last: TimeInterval = 3 * 60
    /// During a take it is repeated this often.
    public static let repeats: TimeInterval = 2 * 60

    private var toldAt: Date?
    private var toldLast = false

    public init() {}

    /// - Parameters:
    ///   - left: what remains of the hour; nil while there is none.
    ///   - waiting: no take, and the phone hears the cameras.
    public mutating func isDue(left: TimeInterval?, inTake: Bool, waiting: Bool, at now: Date) -> Bool {
        guard let left, left < Self.first else {
            self = WatchHourReminder()
            return false
        }
        guard inTake || waiting else { return false }
        if let toldAt {
            let again = inTake
                ? now.timeIntervalSince(toldAt) > Self.repeats : left < Self.last && !toldLast
            guard again else { return false }
        }
        toldAt = now
        if left < Self.last { toldLast = true }
        return true
    }
}
