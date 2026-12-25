import Foundation
import OpenCineCore
import OpenCineMulticam

/// One camera that needs the operator during a take, in the operator's words.
public struct MultiviewRecordAlert: Hashable, Sendable, Identifiable {
    public let entry: MonitorEntryID
    public let problem: RecordWatch.Problem
    public let text: String
    public var id: MonitorEntryID { entry }
}

/// The open take, or the last one of this shoot, as its report has it: when it began and ended by
/// the cameras' own word, not by the press. It is a second behind the cameras.
public struct MultiviewTakeSpan: Hashable, Sendable {
    public let number: Int
    public let started: Date
    /// When its last camera stopped. Nil while the take is open, and when nobody saw it end.
    public let ended: Date?
    /// It runs now. False also for one the app left open when it last closed and has not heard of
    /// since: then `ended` is nil too, and nothing may be said of it.
    public let running: Bool

    public init(number: Int, started: Date, ended: Date? = nil, running: Bool) {
        self.number = number
        self.started = started
        self.ended = ended
        self.running = running
    }

    /// How long it lasted; nil until it is known.
    public var seconds: TimeInterval? { ended.map { $0.timeIntervalSince(started) } }
}

/// One second of the stage as the take's own tools read it: built once and read by all of them,
/// so they never disagree about what a camera said.
public struct MultiviewTakePulse: Sendable {
    public let at: Date
    /// Every camera on the stage in the operator's order: A, B, C.
    public let facts: [TakeFacts]
    /// What `RecordWatch` reads of the same cameras: also whether a command is pending and whether
    /// the operator stopped one from Live View.
    public let readings: [RecordWatch.Reading]
    /// False while the app cannot hear the cameras (off screen, or just back): their silence means
    /// nothing, and no rule may judge it.
    public let hearing: Bool
    public let phone: TakePhone?
    /// Nil until this shoot's first take.
    public let take: MultiviewTakeSpan?

    public init(
        at: Date, facts: [TakeFacts], readings: [RecordWatch.Reading] = [], hearing: Bool = true,
        phone: TakePhone? = nil, take: MultiviewTakeSpan? = nil
    ) {
        self.at = at
        self.facts = facts
        self.readings = readings
        self.hearing = hearing
        self.phone = phone
        self.take = take
    }
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// How the stage names a camera: its tile letter and its name.
    func operatorName(slot: Int) -> String {
        let letter = presentation.letter(slot)
        guard let camera = members[slot].camera else { return letter }
        return "\(letter) · \(describe(camera).name)"
    }

    /// Reads every camera's own report into the watch, once per tick, and hands the same second to
    /// the take's tools, each after the ones it reads: ready, hours, warnings, wait, moved, report,
    /// receipt, retries, pause, dark room.
    func watchRecording() {
        let now = clock.date()
        // Coming back to the app, every report is old for a moment. A system alert over the app
        // does not stop it: the cameras are still heard.
        let hearing = !inBackground && now.timeIntervalSince(foregroundAt) > 3
        let readings = memberSlots.map { slot in
            RecordWatch.Reading(
                entry: members[slot].entryID, recording: links[slot].recordReport?.recording,
                reportedAt: links[slot].recordReport?.receivedAt,
                commandPending: members[slot].recordingBusy || groupRecordingBusy,
                // The camera confirms a stop within 8 s; past that, an idle report is its own.
                stoppedElsewhere: host?.liveViewStop(slot: slot).map { now.timeIntervalSince($0) < 10 } ?? false)
        }
        if hearing {
            var next = recordWatch
            next.observe(readings, at: now)
            if next != recordWatch { recordWatch = next }
        }
        followTakeDiscovery()
        let pulse = MultiviewTakePulse(
            at: now, facts: takeFacts(), readings: readings, hearing: hearing,
            phone: host?.phoneHealth, take: takeSpan())
        lastTakePulse = pulse
        readinessTick(pulse)
        takeHoursTick(pulse)
        warningsTick(pulse)
        waitingTick(pulse)
        movedTick(pulse)
        // After the warnings: what they have just raised goes into this second of the report.
        shootLogTick(pulse)
        receiptTick(pulse)
        retryTick(pulse)
        pauseTick(pulse)
        darkRoomTick(pulse)
    }

    private func takeSpan() -> MultiviewTakeSpan? {
        guard let take = shootLogMemory.log.report?.takes.last else { return nil }
        return MultiviewTakeSpan(
            number: take.number, started: take.start.date, ended: take.end?.date,
            running: shootLogMemory.log.runningTake != nil)
    }

    /// Every camera on the stage as it describes itself now, in the operator's order.
    public func takeFacts() -> [TakeFacts] {
        presentation.order.compactMap { takeFacts(slot: $0) }
    }

    /// `slot`'s camera as the app reads it, else its name and take state alone; nil while the slot
    /// is empty.
    public func takeFacts(slot: Int) -> TakeFacts? {
        guard let camera = members[slot].camera else { return nil }
        if let facts = host?.takeFacts(slot: slot) { return facts }
        let report = links[slot].recordReport
        return TakeFacts(
            entry: members[slot].entryID, letter: presentation.letter(slot),
            name: describe(camera).name, updatedAt: report?.receivedAt,
            recording: report?.recording)
    }

    /// The stage stops: every tool drops what it is doing. It may be called more than once, and on
    /// a stage that never started.
    func takeToolsStopped() {
        readinessStopped()
        takeHoursStopped()
        warningsStopped()
        waitingStopped()
        movedStopped()
        shootLogStopped()
        receiptStopped()
        runSheetStopped()
        retryStopped()
        lastShootStopped()
        pauseStopped()
        awayStopped()
        darkRoomStopped()
        lastTakePulse = nil
    }

    /// Cameras that should be rolling and are not, or stopped answering, in slot order.
    public var recordAlerts: [MultiviewRecordAlert] {
        recordWatch.alerts.compactMap { alert in
            guard let slot = memberSlots.first(where: { members[$0].entryID == alert.entry }) else {
                return nil
            }
            let name = operatorName(slot: slot)
            let text =
                switch alert.problem {
                case .stopped: localized("\(name) has stopped recording")
                case .notStarted: localized("\(name) did not start recording")
                case .silent: localized("\(name) is not answering. It may still be recording: look at the camera")
                }
            return MultiviewRecordAlert(entry: alert.entry, problem: alert.problem, text: text)
        }
    }

    #if DEBUG
        /// Development stages only: shows the alarm without cameras.
        public func reviewRecordAlert(slot: Int, _ problem: RecordWatch.Problem) {
            let entry = members[slot].entryID
            let now = clock.date()
            var watch = RecordWatch()
            watch.observe([.init(entry: entry, recording: problem != .notStarted, reportedAt: now)], at: now)
            if problem == .notStarted { watch.willSend(.start, to: [entry], at: now) }
            for second in [1.0, 2.0] {
                let at = now.addingTimeInterval(second)
                watch.observe(
                    [.init(entry: entry, recording: false, reportedAt: problem == .silent ? .distantPast : at)],
                    at: at)
            }
            recordWatch = watch
        }
    #endif

    /// Hides one camera's alert until it rolls again.
    public func acknowledgeRecordAlert(_ entry: MonitorEntryID) {
        recordWatch.acknowledge(entry)
        recordAlarmRead()
    }

    /// Starts only the cameras that are not rolling; the ones already rolling are never commanded.
    public var recordMissingPlan: RecordPlan {
        RecordPlan.make(
            .start, policy: .eligibleSubset, entries: memberSlots.map { members[$0].entryID },
            in: multicamGroup(), at: multicamSnapshot())
    }

    /// Whether Record missing has a camera to start now.
    public var canRecordMissing: Bool {
        !busy && !closing && !groupRecordingBusy && anyRecording && recordMissingPlan.isExecutable
    }

    /// Why each blocked camera cannot take the group's record press now.
    func recordBlockers(_ plan: RecordPlan) -> [String] {
        guard plan.isRefused else { return [] }
        return plan.exclusions.compactMap { exclusion in
            guard let slot = memberSlots.first(where: { members[$0].entryID == exclusion.entry })
            else { return nil }
            return "\(operatorName(slot: slot)): \(MultiviewRecordContext.reason(exclusion.reason))"
        }
    }
}
