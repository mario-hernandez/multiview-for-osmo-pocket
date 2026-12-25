import Foundation
import OpenCineCore
import OpenCineMulticam

// The pause after a take (block F): since when nothing records, and a notice at the hour the
// operator chooses. It reads and never sends an order.

/// What the screen shows of it. Written only when it changes.
public struct MultiviewPauseState: Hashable, Sendable {
    /// Whole minutes since the last camera stopped. Nil during the first one, while a camera
    /// records, and while one of them does not say, unless it was already lost in the whole take.
    public var minutes: Int?
    /// For a moment after a long take: the choice of a notice.
    public var offers = false
    /// The minutes chosen last time, which the choice points at.
    public var usual: Int?
    /// The hour of the notice that waits, `21:24`. Nil when there is none.
    public var noticeHour: String?

    public init() {}
}

/// What it remembers between pulses. No view reads it.
struct MultiviewPauseMemory {
    /// A shorter take is a test or a retry: nobody goes for a coffee after it.
    static let longTake: TimeInterval = 300
    static let offersFor: TimeInterval = 10
    /// A take that ended longer ago, while the app was away or a camera quiet, offers nothing.
    static let justEnded: TimeInterval = 60

    /// The take seen running on this stage, until it is seen ended.
    var ranTake: Int?
    /// Cameras on the stage that said nothing in all of that take: it went on without them.
    var absent: Set<MonitorEntryID> = []
    private var absentFrom: Int?
    var offeredAt: Date?
    var noticeAt: Date?
    /// iOS may hold notices of a pause: this stage's, or those of an app that iOS closed.
    var mayWait = true

    init() {}

    /// One second of a running take. One whose alarm is on, or was in this take, may record.
    mutating func follow(
        _ take: Int, stage: [MonitorEntryID], heard: [MonitorEntryID], alarmed: [MonitorEntryID]
    ) {
        if absentFrom != take { (absentFrom, absent) = (take, Set(stage)) }
        absent.subtract(heard + alarmed)
    }
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// The operator wants to be told in `minutes` if nothing records.
    public func remindAfterPause(minutes: Int) {
        guard !anyRecording, !recordWatch.isWatching else { return }
        // Not asked yet: he wants a notice now, and no take runs.
        if host?.phoneNoticesAllowed == nil { host?.askForPhoneNotices() }
        let at = clock.date().addingTimeInterval(TimeInterval(minutes * 60))
        host?.replacePhoneNotices(.pause, with: MultiviewPhoneNoticePlan.pause(minutes: minutes))
        host?.keepTakeValue(Data(String(minutes).utf8), .pause)
        takePauseMemory.mayWait = true
        takePauseMemory.noticeAt = at
        takePauseMemory.offeredAt = nil
        var next = takePause
        next.offers = false
        next.noticeHour = MultiviewPhoneNoticePlan.hour(at)
        if next != takePause { takePause = next }
    }

    /// He does not want it any more.
    public func cancelPauseNotice() {
        endPauseNotices()
        if takePause.noticeHour != nil { takePause.noticeHour = nil }
    }

    func pauseTick(_ pulse: MultiviewTakePulse) {
        awayTick(pulse)
        // Off screen no camera is heard: what waits goes on waiting.
        guard pulse.hearing else { return }
        let heard = pulse.facts.filter { !$0.isStale(at: pulse.at) }
        if heard.contains(where: { $0.recording == true }) {
            if takePauseMemory.mayWait { endPauseNotices() }
            takePauseMemory.offeredAt = nil
            if let take = pulse.take, take.running {
                takePauseMemory.ranTake = take.number
                takePauseMemory.follow(
                    take.number, stage: pulse.facts.map(\.entry), heard: heard.map(\.entry),
                    alarmed: recordWatch.alerts.map(\.entry))
            }
            if takePause != MultiviewPauseState() { takePause = MultiviewPauseState() }
            return
        }
        if let at = takePauseMemory.noticeAt {
            let over = pulse.at.timeIntervalSince(at) >= (MultiviewPhoneNoticePlan.pauseRepeats.last ?? 0)
            // iOS has just been told no: a notice that will not come is not promised.
            if over || host?.phoneNoticesAllowed == false { endPauseNotices() }
        }
        var next = takePause
        if takePauseMemory.noticeAt == nil { next.noticeHour = nil }
        let idle = !heard.isEmpty && heard.allSatisfy { $0.recording == false }
            && pulse.facts.allSatisfy {
                !$0.isStale(at: pulse.at) || takePauseMemory.absent.contains($0.entry)
            } && !recordWatch.isWatching
        if idle, let take = pulse.take, !take.running, let ended = take.ended {
            let since = pulse.at.timeIntervalSince(ended)
            next.minutes = since >= 60 ? Int(since) / 60 : nil
            offerNotice(after: take, since: since, at: pulse.at, in: &next)
        } else {
            next.minutes = nil
        }
        if let offered = takePauseMemory.offeredAt,
            pulse.at.timeIntervalSince(offered) >= MultiviewPauseMemory.offersFor
        {
            takePauseMemory.offeredAt = nil
        }
        next.offers = takePauseMemory.offeredAt != nil
        if next != takePause { takePause = next }
    }

    /// The stage stopped: no notice of it may arrive later.
    func pauseStopped() {
        if takePauseMemory.noticeAt != nil { endPauseNotices() }
        takePauseMemory = MultiviewPauseMemory()
        if takePause != MultiviewPauseState() { takePause = MultiviewPauseState() }
    }

    /// Once per take, in the second in which it is seen ended.
    private func offerNotice(
        after take: MultiviewTakeSpan, since: TimeInterval, at now: Date,
        in state: inout MultiviewPauseState
    ) {
        guard takePauseMemory.ranTake == take.number else { return }
        takePauseMemory.ranTake = nil
        guard (take.seconds ?? 0) > MultiviewPauseMemory.longTake,
            since < MultiviewPauseMemory.justEnded, host?.phoneNoticesAllowed != false
        else { return }
        takePauseMemory.offeredAt = now
        state.usual = host?.takeValue(.pause).flatMap { Int(String(decoding: $0, as: UTF8.self)) }
    }

    private func endPauseNotices() {
        takePauseMemory.noticeAt = nil
        takePauseMemory.mayWait = false
        host?.replacePhoneNotices(.pause, with: [])
    }
}
