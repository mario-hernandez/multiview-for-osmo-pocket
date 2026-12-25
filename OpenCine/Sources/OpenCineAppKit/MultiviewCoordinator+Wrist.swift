import Foundation
import OpenCineCore
import OpenCineMulticam
import OpenCineRelay

/// The stage on the wrist: its cameras as a `WatchGroup`, and the wrist's orders through the same
/// plans, checks and confirmations as the stage's own record button.
@available(macOS 14, *)
extension MultiviewCoordinator {
    /// What the watch shows now. `previous` keeps the take's start steady between readings, and
    /// carries on what the wrist still has to hear (`WatchGroup.after`).
    public func wristGroup(previous: WatchGroup? = nil) -> WatchGroup {
        let now = clock.date()
        let context = recordContext(slot: nil)
        let blocks = Dictionary(
            context.plan.exclusions.map { ($0.entry, WatchGroup.Block($0.reason)) },
            uniquingKeysWith: { first, _ in first })
        let problems = Dictionary(
            recordWatch.alerts.map { ($0.entry, WatchGroup.Problem($0.problem)) },
            uniquingKeysWith: { first, _ in first })
        let warnings = Dictionary(grouping: takeWarnings.warnings, by: \.entry)
        var seconds: [Int] = []
        // The operator's own order and letters, as on the phone's tiles.
        let cameras = wristSlots.compactMap { slot -> WatchGroup.Camera? in
            guard let camera = members[slot].camera else { return nil }
            let entry = members[slot].entryID
            let readings = host?.readings(slot: slot)
            // A report older than the stage's freshness rule says nothing about now.
            let recording = members[slot].recordingAvailable ? recordingActive(slot: slot) : nil
            if recording == true { seconds.append(max(0, readings?.recordingSeconds ?? 0)) }
            return WatchGroup.Camera(
                id: presentation.letter(slot), name: describe(camera).name, recording: recording,
                problem: problems[entry], batteryPercent: readings?.power?.wristPercent,
                block: blocks[entry], warnings: (warnings[entry] ?? []).map(\.wristText))
        }
        let press: WatchGroup.Press
        let ready: Int
        if context.busy || context.closing {
            (press, ready) = (.waiting, 0)
        } else if context.plan.isExecutable {
            (press, ready) = (.all, context.plan.targets.count)
        } else if let subset = context.subset {
            (press, ready) = (.some, subset.targets.count)
        } else {
            (press, ready) = (.none, 0)
        }
        return WatchGroup(
            cameras: cameras, press: press, stops: context.stopping, ready: ready,
            canStartMissing: canRecordMissing,
            rollingSince: WatchGroup.rollingSince(
                seconds: seconds, previous: previous?.rollingSince, now: now),
            phoneActive: running && !inBackground,
            marks: canMark ? shootLog.lastMark?.number ?? 0 : nil, lastMark: previous?.lastMark,
            advice: WatchGroup.advice(previous: previous, press: press, rolling: anyRecording),
            soundsUnrecorded: waiting.soundsUnrecorded, sentAt: now)
    }

    private var wristSlots: [Int] { presentation.order.filter { members[$0].camera != nil } }

    /// What the ready check holds against starting `plan` now, in one sentence. It is said and
    /// nothing else: the take starts all the same. What counts is the phone's own rule
    /// (`startFindings`), so the two never disagree about the same press.
    private func wristAdvice(_ plan: RecordPlan) -> String? {
        let (report, red) = startFindings(plan)
        let doubts = red.compactMap { finding -> String? in
            let letters = wristSlots.filter { finding.entries.contains(members[$0].entryID) }
                .map(presentation.letter)
            guard !letters.isEmpty, let doubt = WatchGroupCopy.Doubt(finding.cause) else { return nil }
            return WatchGroupCopy.doubt(
                doubt, letters,
                value: doubt == .card ? "\(report.plannedMinutes) min" : finding.wristValue)
        }
        return WatchGroupCopy.startedAnyway(doubts)
    }

    /// Answers at once whether the order went out; its result arrives in the next states.
    /// - Parameter shown: the last state sent to the wrist; only its alerts can be dismissed, and
    ///   the mark it already answers is not noted again.
    public func wristCommand(_ command: WatchGroupCommand, shown: WatchGroup? = nil) -> WatchCommandResult {
        func answer(_ error: String?, note: String? = nil, mark: Int? = nil) -> WatchCommandResult {
            WatchCommandResult(
                accepted: error == nil, isRecording: anyRecording, error: error, note: note,
                mark: mark)
        }
        func send(_ plan: RecordPlan) -> WatchCommandResult {
            let start = plan.direction == .start
            // The order goes first and cuts the copy: whoever is at the wrist does not see it. The
            // copy from one camera never runs during a take; the one to every camera may.
            let cut: String? =
                host?.setsAllNow == true ? WatchGroupCopy.allCut(stopping: !start)
                : start && host?.copiesSettings == true ? WatchGroupCopy.matchCut : nil
            let note = start ? wristAdvice(plan) ?? cut : cut
            Task { await self.record(plan, together: true) }
            return answer(nil, note: note)
        }
        // A phone off screen hears no camera, but its report still takes a mark.
        guard running, !inBackground || command.isMark else { return answer(WatchGroupCopy.openPhone) }
        guard !memberSlots.isEmpty else { return answer(WatchGroupCopy.noCameras) }
        switch command {
        case .mark(let mark):
            // It only reaches the report: no plan, no order, no camera.
            if let last = shown?.lastMark, last.id == mark.id {
                return answer(last.number == nil ? WatchGroupCopy.nothingToMark : nil, mark: last.number)
            }
            let moment = clock.date().addingTimeInterval(-max(0, mark.elapsed))
            guard self.mark(from: .wrist, at: moment) else { return answer(WatchGroupCopy.nothingToMark) }
            return answer(nil, mark: shootLog.lastMark?.number)
        case .dismissAlerts:
            for alert in recordWatch.alerts {
                let slot = memberSlots.first { members[$0].entryID == alert.entry }
                let letter = slot.map(presentation.letter)
                let seen = shown.map { group in
                    group.alerts.contains { $0.id == letter && $0.problem == .init(alert.problem) }
                }
                if seen ?? true { acknowledgeRecordAlert(alert.entry) }
            }
            if waiting.soundsUnrecorded, shown.map({ $0.soundsUnrecorded == true }) ?? true {
                acknowledgeUnrecordedSound()
            }
            return answer(nil)
        case .startMissing:
            if canRecordMissing { return send(recordMissingPlan) }
            if busy || closing || groupRecordingBusy { return answer(WatchGroupCopy.waiting) }
            guard anyRecording else { return answer(WatchGroupCopy.noneRolling) }
            let blocked = WatchGroupCopy.blocks(wristGroup().cameras)
            return answer(blocked.isEmpty ? WatchGroupCopy.nothingMissing : blocked)
        case .startAll, .stopAll, .startReady, .stopReady:
            let context = recordContext(slot: nil)
            guard !context.busy, !context.closing else { return answer(WatchGroupCopy.waiting) }
            // The order says start or stop; what the cameras do now decides whether it applies.
            guard context.stopping == command.stops else {
                return answer(command.stops ? WatchGroupCopy.alreadyStopped : WatchGroupCopy.alreadyRolling)
            }
            if context.plan.isExecutable { return send(context.plan) }
            // "All" is strict to start. To stop, the ones that answer always do.
            if command != .startAll, let subset = context.subset {
                return send(subset)
            }
            let blocked = WatchGroupCopy.blocks(wristGroup().cameras)
            return answer(blocked.isEmpty ? WatchGroupCopy.waiting : blocked)
        }
    }
}

extension WatchGroup.Block {
    init(_ reason: ExclusionReason) {
        switch reason {
        case .busy, .cameraTransitioning: self = .busy
        case .rejected(.recordingStateUnknown): self = .unknown
        case .rejected(.unavailable(.mode)): self = .mode
        default: self = .disconnected
        }
    }
}

extension WatchGroup.Problem {
    init(_ problem: RecordWatch.Problem) {
        switch problem {
        case .stopped: self = .stopped
        case .notStarted: self = .notStarted
        case .silent: self = .silent
        }
    }
}

extension WatchGroupCopy.Doubt {
    /// Nil for what the edit can repair: the wrist does not mention it.
    init?(_ cause: TakeReadiness.Cause) {
        switch cause {
        case .answer: self = .silent
        case .playback: self = .clips
        case .mode: self = .mode
        case .frameRate: self = .speed
        case .orientation: self = .position
        case .color: self = .color
        case .card: self = .card
        case .resolution, .balance, .exposure, .iso, .isoCeiling, .shutter, .flicker, .battery,
            .sound, .lens:
            return nil
        }
    }
}

extension TakeReadiness.Finding {
    /// What the cameras to look at say, when they all say the same.
    fileprivate var wristValue: String? {
        guard let group = groups.first, Set(group.entries) == Set(entries) else { return nil }
        switch group.value {
        case .framesPerSecond(let fps): return "\(fps)"
        case .vertical(let vertical): return vertical ? "vertical" : "horizontal"
        case .name(let name): return name
        case .mode(.slowMotion): return OperatorWords.say("slow motion", "cámara lenta")
        case .mode(.timelapse): return "timelapse"
        case .mode(.hyperlapse): return "hyperlapse"
        case .mode(.photo): return OperatorWords.say("photo", "foto")
        case .mode, .balance, .exposure, .iso, .shutter: return nil
        }
    }
}

extension MultiviewTakeWarning {
    /// In the wrist's words, short enough for the camera's own line.
    fileprivate var wristText: String {
        switch cause {
        case .card: WatchGroupCopy.card(minutes: level ?? 0, estimated: estimated)
        case .battery: WatchGroupCopy.battery(percent: level ?? 0)
        case .noSound: WatchGroupCopy.noSound
        case .hours: WatchGroupCopy.hours
        case .quiet: WatchGroupCopy.problem(.silent)
        }
    }
}

extension PowerStatus {
    /// The charge as the wrist prints it; a gauge is shown at the percentage its bars mean.
    fileprivate var wristPercent: Int? {
        switch batteryReading {
        case .fraction(let value)?: Int((value * 100).rounded())
        case .steps(let filled, let count)? where count > 0:
            Int((Double(filled) / Double(count) * 100).rounded())
        default: nil
        }
    }
}
