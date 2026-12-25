import Foundation
import OpenCineCore

/// Watches that every camera that should be rolling keeps rolling, and says so when one does not.
/// `RecordAll` answers for the press; this answers for the take. It only reads the cameras' own
/// reports: it never sends, retries or stops anything.
///
/// A camera is expected to roll from the moment a start is sent to it, or it reports recording
/// (also when started on its body), until a stop is sent to it.
public struct RecordWatch: Hashable, Sendable {
    public enum Problem: Hashable, Sendable {
        /// It was rolling, nobody asked it to stop, and it reports that it stopped.
        case stopped
        /// It was asked to start and reports that it is not rolling.
        case notStarted
        /// It should be rolling and its reports stopped arriving. It may still be recording.
        case silent
    }

    public struct Alert: Hashable, Sendable, Identifiable {
        public let entry: MonitorEntryID
        public let problem: Problem
        public var id: MonitorEntryID { entry }

        public init(entry: MonitorEntryID, problem: Problem) {
            self.entry = entry
            self.problem = problem
        }
    }

    /// One camera's latest own report.
    public struct Reading: Hashable, Sendable {
        public var entry: MonitorEntryID
        /// Nil until the camera reported a take state.
        public var recording: Bool?
        public var reportedAt: Date?
        /// A record command waits for this camera's confirmation.
        public var commandPending: Bool
        /// The operator has just asked this camera to stop from another screen (Live View).
        public var stoppedElsewhere: Bool

        public init(
            entry: MonitorEntryID, recording: Bool?, reportedAt: Date?, commandPending: Bool = false,
            stoppedElsewhere: Bool = false
        ) {
            self.entry = entry
            self.recording = recording
            self.reportedAt = reportedAt
            self.commandPending = commandPending
            self.stoppedElsewhere = stoppedElsewhere
        }
    }

    private struct Take: Hashable, Sendable {
        var expected = false
        var seenRolling = false
        /// A stop was sent and the camera has not reported it yet.
        var stopSentAt: Date?
        var idleSince: Date?
        var problem: Problem?
    }

    /// Reports older than this are silence. Cameras report several times a second.
    public let silentAfter: TimeInterval
    /// How long a camera must keep reporting idle: one odd report raises no alarm.
    public let stoppedAfter: TimeInterval
    private var takes: [MonitorEntryID: Take] = [:]
    /// Cameras that need the operator now, in the order they were read.
    public private(set) var alerts: [Alert] = []

    public init(silentAfter: TimeInterval = 6, stoppedAfter: TimeInterval = 1) {
        self.silentAfter = silentAfter
        self.stoppedAfter = stoppedAfter
    }

    /// Whether any camera is expected to be rolling.
    public var isWatching: Bool { takes.values.contains { $0.expected } }

    /// A start or stop is about to be sent to `entries`.
    public mutating func willSend(
        _ direction: RecordDirection, to entries: [MonitorEntryID], at now: Date
    ) {
        for entry in entries {
            var take = Take()
            if direction == .start { take.expected = true } else { take.stopSentAt = now }
            takes[entry] = take
        }
        alerts.removeAll { entries.contains($0.entry) }
    }

    /// The operator has seen this camera's alert: quiet until it rolls again.
    public mutating func acknowledge(_ entry: MonitorEntryID) {
        takes[entry] = Take()
        alerts.removeAll { $0.entry == entry }
    }

    public mutating func observe(_ readings: [Reading], at now: Date) {
        let present = Set(readings.map(\.entry))
        takes = takes.filter { present.contains($0.key) }
        for reading in readings {
            var take = takes[reading.entry] ?? Take()
            update(&take, reading, now)
            if take == Take() { takes[reading.entry] = nil } else { takes[reading.entry] = take }
        }
        alerts = readings.compactMap { reading in
            takes[reading.entry]?.problem.map { Alert(entry: reading.entry, problem: $0) }
        }
    }

    private func update(_ take: inout Take, _ reading: Reading, _ now: Date) {
        let fresh = reading.reportedAt.map { now.timeIntervalSince($0) < silentAfter } ?? false
        if let sent = take.stopSentAt {
            // Rolling after a stop is the stop's own result (its tile says so). Once the command
            // is over and the camera still reports a take, it is a running take again.
            if fresh, reading.recording == false {
                take = Take()
            } else if fresh, reading.recording == true, !reading.commandPending,
                let at = reading.reportedAt, at.timeIntervalSince(sent) > silentAfter
            {
                take = Take(expected: true, seenRolling: true)
            }
            return
        }
        guard fresh, let recording = reading.recording else {
            if take.expected, !reading.commandPending { take.problem = .silent }
            return
        }
        if recording {
            take = Take(expected: true, seenRolling: true)
            return
        }
        guard take.expected, !reading.commandPending else { return }
        if reading.stoppedElsewhere, take.seenRolling {
            take = Take()
            return
        }
        let since = take.idleSince ?? now
        take.idleSince = since
        if now.timeIntervalSince(since) >= stoppedAfter {
            take.problem = take.seenRolling ? .stopped : .notStarted
        }
    }
}
