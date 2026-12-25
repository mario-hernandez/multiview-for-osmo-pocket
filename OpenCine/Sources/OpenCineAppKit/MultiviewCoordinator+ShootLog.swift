import Foundation
import Observation
import OpenCineCore
import OpenCineMulticam

// The shoot's report: takes, stretches per camera, incidents, marks (block 4). It reads and never
// sends an order. The rules are `ShootLog`'s; this hands it what the stage hears.

/// The last mark, as the operator is told of it.
public struct MultiviewShootMark: Hashable, Sendable {
    public let take: Int
    /// Its place in the take, from 1.
    public let number: Int
    /// How far into the take it is.
    public let seconds: Int
    public let origin: MultiviewMarkOrigin
    /// The name it took from the run sheet; empty without one.
    public let name: String

    /// `12:41`, or `1:12:41`.
    public var time: String { ShootReport.length(TimeInterval(seconds)) }
}

/// What the screen shows of the report. Written only when it changes.
public struct MultiviewShootLogState: Hashable, Sendable {
    /// The take being written; nil while none runs.
    public var take: Int?
    public var lastMark: MultiviewShootMark?

    public init() {}
}

/// Carries a camera's own "I changed" out of Observation's callback. It keeps the stage out of a
/// closure that may run anywhere.
@MainActor
final class MultiviewShootLogRelay {
    var flipped: (@MainActor (Int) -> Void)?
}

/// The report being written. No view reads it.
struct MultiviewShootLogMemory {
    var log = ShootLog(
        app: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    /// Between the stage's first pulse and its stop.
    var running = false
    var savedRevision = 0
    var relay: MultiviewShootLogRelay?
    /// Slots whose next change of take state is waited for.
    var followed: Set<Int> = []

    init() {}
}

/// Where a mark was asked from.
public enum MultiviewMarkOrigin: Hashable, Sendable {
    case phone, wrist
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// The shoot's report so far; nil until its first take.
    public var shootReport: ShootReport? { shootLogMemory.log.report }

    /// Goes on with the report this phone was writing when the app last closed, if it is still the
    /// same shoot.
    public func resumeShootReport(_ report: ShootReport) {
        guard shootLogMemory.log.resume(report, at: clock.date()) else { return }
        publishShootLog()
    }

    /// Notes one second of the stage.
    func shootLogTick(_ pulse: MultiviewTakePulse) {
        let first = !shootLogMemory.running
        shootLogMemory.running = true
        if first { resumeRunSheet() }
        followCameraFlips()
        var warnings = takeWarnings.warnings.compactMap { warning in
            ShootLog.Warning.Cause(warning.cause).map { cause in
                ShootLog.Warning(
                    entry: warning.entry, cause: cause, level: warning.level,
                    estimated: warning.estimated)
            }
        }
        warnings += moved.entries.map { ShootLog.Warning(entry: $0, cause: .moved) }
        shootLogMemory.log.observe(
            ShootLog.Second(
                at: pulse.at, facts: pulse.facts, readings: pulse.readings, hearing: pulse.hearing,
                phone: pulse.phone, alerts: recordWatch.alerts, warnings: warnings),
            clipSeconds: { self.clipSeconds($0) })
        publishShootLog()
        // The app may keep a report that its last closing cut short.
        if first { host?.shootLogChanged() }
    }

    /// A start or a stop is about to go out to `entries`: what they do next was asked for.
    func shootLogWillSend(_ direction: RecordDirection, to entries: [MonitorEntryID], at now: Date) {
        shootLogMemory.log.willSend(direction, to: entries, at: now)
    }

    /// That order ended. `result` is nil when nothing was sent (the cameras had changed).
    func shootLogDidFinish(_ plan: RecordPlan, result: RecordResult?, at now: Date) {
        guard result != nil else {
            shootLogMemory.log.didNotSend()
            return
        }
        hearCameras(at: now)
    }

    /// A take is open, so a mark has somewhere to go.
    public var canMark: Bool { shootLog.take != nil || anyRecording }

    /// Marks `moment` in the open take: when the operator pressed, however late it arrives. No
    /// order reaches a camera. False when there is no take to mark.
    @discardableResult
    public func mark(from origin: MultiviewMarkOrigin, at moment: Date) -> Bool {
        let now = clock.date()
        // A camera that has just started may not have been read yet.
        hearCameras(at: now)
        let selected = presentation.selected
        let large =
            presentation.layout == .centerStage && memberSlots.contains(selected)
            ? members[selected].entryID : nil
        guard
            let mark = shootLogMemory.log.mark(
                origin == .wrist ? .watch : .phone, at: moment, large: large,
                name: runSheet.nextName ?? "", now: now)
        else { return false }
        // The same press noted twice takes one name.
        if mark.isNew, runSheet.nextName != nil { moveRunSheet(by: 1) }
        let told = MultiviewShootMark(
            take: mark.take, number: mark.number, seconds: mark.seconds, origin: origin,
            name: mark.name)
        if shootLog.lastMark != told { shootLog.lastMark = told }
        publishShootLog()
        return true
    }

    /// The stage stopped; the cameras may roll on.
    func shootLogStopped() {
        guard shootLogMemory.running else { return }
        let now = clock.date()
        hearCameras(at: now)
        shootLogMemory.running = false
        shootLogMemory.log.stop(at: now)
        publishShootLog()
    }

    /// The latest report of every camera, or of one slot's, between two pulses.
    private func hearCameras(_ slots: [Int]? = nil, at now: Date) {
        guard shootLogMemory.running else { return }
        for slot in slots ?? memberSlots {
            guard let facts = takeFacts(slot: slot), let report = links[slot].recordReport else {
                continue
            }
            let reading = RecordWatch.Reading(
                entry: members[slot].entryID, recording: report.recording,
                reportedAt: report.receivedAt,
                commandPending: members[slot].recordingBusy || groupRecordingBusy,
                stoppedElsewhere: host?.liveViewStop(slot: slot).map {
                    now.timeIntervalSince($0) < 10
                } ?? false)
            shootLogMemory.log.hear(reading, facts, at: now, clipSeconds: { self.clipSeconds($0) })
        }
        publishShootLog()
    }

    /// The camera's own count of the clip it records, asked only when nobody saw it begin.
    private func clipSeconds(_ entry: MonitorEntryID) -> Int? {
        guard let slot = memberSlots.first(where: { members[$0].entryID == entry }) else { return nil }
        return host?.readings(slot: slot)?.recordingSeconds
    }

    /// Hears a camera start or stop in the report that says so: the pulse alone would write it down
    /// up to a second late. A link that is not observable is read by the pulse.
    private func followCameraFlips() {
        let relay = shootLogMemory.relay ?? MultiviewShootLogRelay()
        if shootLogMemory.relay == nil {
            relay.flipped = { [weak self] slot in self?.cameraFlipped(slot) }
            shootLogMemory.relay = relay
        }
        for slot in links.indices where shootLogMemory.followed.insert(slot).inserted {
            withObservationTracking {
                _ = links[slot].recordReport?.recording
            } onChange: {
                // It is called before the value changes.
                Task { @MainActor in relay.flipped?(slot) }
            }
        }
    }

    private func cameraFlipped(_ slot: Int) {
        shootLogMemory.followed.remove(slot)
        guard shootLogMemory.running else { return }
        followCameraFlips()
        hearCameras([slot], at: clock.date())
    }

    /// Shows what changed, and hands the report to the app when it is worth keeping.
    func publishShootLog() {
        let take = shootLogMemory.log.runningTake
        if take != shootLog.take {
            if let ended = shootLog.take { host?.log("multiview: take \(ended) ended") }
            if let take { host?.log("multiview: take \(take) started") }
            var next = shootLog
            next.take = take
            // A mark belongs to its take: the next one starts counting again.
            if take != nil { next.lastMark = nil }
            shootLog = next
        }
        let revision = shootLogMemory.log.revision
        guard revision != shootLogMemory.savedRevision else { return }
        shootLogMemory.savedRevision = revision
        host?.shootLogChanged()
    }
}

extension ShootLog.Warning.Cause {
    /// Nil for what is said between takes: the report is about takes.
    init?(_ cause: MultiviewTakeWarning.Cause) {
        switch cause {
        case .card: self = .card
        case .battery: self = .battery
        case .noSound: self = .noSound
        case .hours: self = .hours
        case .quiet: return nil
        }
    }
}
