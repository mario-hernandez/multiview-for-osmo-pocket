import Foundation
import OpenCineCore

/// When to look again for one camera the stage gave up on: after 10, 20, 40 and 60 s, then every
/// 60 s for as long as its caller asks, and at once when this phone is back on the network. It
/// only counts: the caller looks for the camera and says when a look ended without it.
///
/// `RecoveryBudget` stops after two attempts, so a failing camera leaves the others alone. This
/// goes on from there, slowly: during a take nobody is looking at the phone.
public struct PatientRetry: Hashable, Sendable {
    /// The waits before each look; the last one repeats.
    public static let waits: [Duration] = [.seconds(10), .seconds(20), .seconds(40), .seconds(60)]
    /// One look in this many searches the whole network. The others only ask the camera's own
    /// address, which costs the cameras that are fine nothing.
    public static let searchesEvery = 3

    /// Looks that ended without the camera.
    public private(set) var misses = 0
    /// When the next look is due.
    public private(set) var nextAt: MonotonicInstant
    /// The wait that follows the next miss, as an index into `waits`.
    private var following = 1

    public init(lostAt: MonotonicInstant) { nextAt = lostAt + Self.waits[0] }

    public func isDue(at now: MonotonicInstant) -> Bool { now >= nextAt }

    /// How long until the next look; zero once it is due.
    public func wait(at now: MonotonicInstant) -> Duration { max(.zero, nextAt - now) }

    /// Whether the next look searches the whole network, not only the camera's own address.
    public var searchesNetwork: Bool { (misses + 1) % Self.searchesEvery == 0 }

    /// A look ended at `now` and the camera was not there.
    public mutating func missed(at now: MonotonicInstant) {
        misses += 1
        nextAt = now + Self.waits[following]
        following = min(following + 1, Self.waits.count - 1)
    }

    /// This phone is on the network again: look now, and start the waits over (a camera takes a
    /// little longer than the phone to come back).
    public mutating func networkReturned(at now: MonotonicInstant) {
        nextAt = now
        following = 0
    }
}

/// Which cameras may be recording, and whether the take still matters, as the retries need it.
///
/// `RecordWatch` stops expecting a camera when the operator dismisses its alert. This does not: a
/// camera last heard recording may still be, whatever was pressed on the phone.
public struct TakeRecall: Hashable, Sendable {
    /// How long a take still matters after the last camera heard stops.
    public static let lingers: TimeInterval = 600

    /// Cameras whose last word was that they record.
    private var rolling: Set<MonitorEntryID> = []
    /// Cameras whose last word was that they do not. One that never spoke is in neither.
    private var idle: Set<MonitorEntryID> = []
    /// A camera is heard recording, or nobody has said that the take ended.
    public private(set) var isRunning = false
    private var lastRanAt: Date?

    public init() {}

    /// One second of the stage.
    /// - Parameters:
    ///   - readings: what every camera on the stage last said about its take.
    ///   - unanswered: cameras that should be recording and went silent (`RecordWatch`'s `silent`
    ///     alerts): one lost before it confirmed its start never said that it records.
    public mutating func observe(
        _ readings: [RecordWatch.Reading], unanswered: Set<MonitorEntryID> = [], at now: Date
    ) {
        rolling.formIntersection(readings.map(\.entry))
        idle.formIntersection(readings.map(\.entry))
        var heard = false
        var heardRolling = false
        var waitedFor = false
        for reading in readings {
            guard Self.isFresh(reading, at: now), let recording = reading.recording else {
                if unanswered.contains(reading.entry) {
                    rolling.insert(reading.entry)
                    idle.remove(reading.entry)
                    waitedFor = true
                }
                continue
            }
            heard = true
            if recording {
                heardRolling = true
                rolling.insert(reading.entry)
                idle.remove(reading.entry)
            } else {
                rolling.remove(reading.entry)
                idle.insert(reading.entry)
            }
        }
        // With every camera silent, nobody said that the take ended: it goes on.
        isRunning = heardRolling || waitedFor || (!heard && !rolling.isEmpty)
        if isRunning { lastRanAt = now }
    }

    /// The camera spoke a moment ago.
    public static func isFresh(_ reading: RecordWatch.Reading, at now: Date) -> Bool {
        reading.reportedAt.map { now.timeIntervalSince($0) < TakeFacts.staleAfter } ?? false
    }

    /// The take runs, or ended less than ten minutes ago.
    public func matters(at now: Date) -> Bool {
        if isRunning { return true }
        return lastRanAt.map { now.timeIntervalSince($0) < Self.lingers } ?? false
    }

    /// `entry`'s camera last said that it records, and that is recent enough to count.
    public func mayBeRecording(_ entry: MonitorEntryID, at now: Date) -> Bool {
        rolling.contains(entry) && matters(at: now)
    }

    /// `entry`'s camera last said that it records, however long ago.
    public func lastHeardRecording(_ entry: MonitorEntryID) -> Bool { rolling.contains(entry) }

    /// `entry`'s camera last said that it does not record, however long ago.
    public func lastHeardIdle(_ entry: MonitorEntryID) -> Bool { idle.contains(entry) }

    /// `entry`'s camera left the stage: whoever takes its place starts clean.
    public mutating func forget(_ entry: MonitorEntryID) {
        rolling.remove(entry)
        idle.remove(entry)
    }
}
