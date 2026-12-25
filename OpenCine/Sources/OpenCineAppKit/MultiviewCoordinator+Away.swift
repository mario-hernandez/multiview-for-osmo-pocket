import Foundation
import OpenCineCore
import OpenCineMulticam

// The app leaves the screen while cameras record (block F): iOS then puts it to sleep, so the
// notices that say so are scheduled at that moment. Nothing is sent to a camera.

/// What the screen shows of it on coming back. Written only when it changes.
public struct MultiviewAwayState: Hashable, Sendable {
    /// How long nobody watched the cameras, for a moment after coming back to the app; else nil.
    public var seconds: Int?

    public init() {}
}

/// What it remembers meanwhile. No view reads it.
struct MultiviewAwayMemory {
    /// A shorter absence is not worth a word.
    static let worthTelling: TimeInterval = 10
    static let toldFor: TimeInterval = 20

    /// When the app left the screen with a camera recording. Its notices wait as long as it is set.
    var leftAt: Date?
    var backAt: Date?
    /// iOS may still hold the notices of an app that it closed.
    var mayWait = true

    init() {}
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// `inBackground` has just changed. Leaving, the app has only this moment: no pulse follows.
    func awayChanged() {
        if inBackground { leftScreen() } else { cameBack() }
    }

    /// The operator has opened the ready sheet, never during a take: the time to ask iOS for its
    /// notices. iOS puts the question only once; later it just answers.
    public func readinessOpened() {
        guard !anyRecording, !recordWatch.isWatching else { return }
        host?.askForPhoneNotices()
    }

    /// The operator has read how long he was away.
    public func dismissAwayNote() {
        if away != MultiviewAwayState() { away = MultiviewAwayState() }
    }

    /// The stage stopped: no notice of it may arrive later.
    func awayStopped() {
        endAwayNotices()
        dismissAwayNote()
    }

    /// Once a second, also for the few seconds the app stays awake off screen.
    func awayTick(_ pulse: MultiviewTakePulse) {
        if awayMemory.mayWait, awayMemory.leftAt == nil, !inBackground {
            awayMemory.mayWait = false
            host?.replacePhoneNotices(.away, with: [])
        }
        if let left = awayMemory.leftAt {
            // The stop went out before leaving and the cameras confirm it now. A take that ends
            // without having been told to keeps its notices: the operator does not know.
            let ended = !recordWatch.isWatching && !pulse.readings.isEmpty
                && pulse.readings.allSatisfy { reading in
                    reading.recording == false && !reading.commandPending
                        && reading.reportedAt.map { $0 >= left } == true
                }
            if ended { endAwayNotices() }
        }
        if away.seconds != nil, let back = awayMemory.backAt,
            pulse.at.timeIntervalSince(back) >= MultiviewAwayMemory.toldFor
        {
            dismissAwayNote()
        }
    }

    private func leftScreen() {
        dismissAwayNote()
        // A camera that has gone quiet, or has not confirmed its start yet, counts: it may record.
        guard running, anyRecording || recordWatch.isWatching else { return }
        let now = clock.date()
        awayMemory.leftAt = now
        host?.replacePhoneNotices(.away, with: MultiviewPhoneNoticePlan.away(since: now))
    }

    private func cameBack() {
        guard let left = awayMemory.leftAt else { return }
        endAwayNotices()
        let now = clock.date()
        let seconds = now.timeIntervalSince(left)
        guard seconds >= MultiviewAwayMemory.worthTelling else { return }
        awayMemory.backAt = now
        away.seconds = Int(seconds)
    }

    private func endAwayNotices() {
        guard awayMemory.leftAt != nil else { return }
        awayMemory.leftAt = nil
        host?.replacePhoneNotices(.away, with: [])
    }
}
