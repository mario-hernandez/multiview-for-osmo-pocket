import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import Testing

/// «Ready?» on the stage, and a Record press that always says what it did.
@MainActor @Suite struct MultiviewReadinessTests {
    /// What the app reads from a camera with nothing wrong, then `change`d.
    @available(macOS 14, *)
    private func tell(
        _ stage: TakeStage, _ slot: Int, _ change: (inout TakeFacts) -> Void = { _ in }
    ) {
        var facts = TakeFacts(
            entry: stage.entry(slot), letter: stage.coordinator.presentation.letter(slot),
            name: "Camera", updatedAt: stage.clock.date, mode: .video, playingBack: false,
            resolution: "4K", fps: 25, vertical: false, color: "D-Log M",
            balance: .kelvin(5_600, tint: 0), exposure: .manual, iso: 400, shutter: 50, lens: "1×",
            batteryPercent: 80, charging: false, cardSeconds: 95 * 60,
            audio: AudioLevels(left: .init(level: -20), right: .init(level: -20)),
            recording: stage.links[slot].recordReport?.recording, hasPicture: true)
        change(&facts)
        stage.host.facts[slot] = facts
    }

    @available(macOS 14, *)
    private func sent(_ stage: TakeStage, _ slot: Int) async -> Bool {
        await !stage.links[slot].fakeSession.wire.isEmpty
    }

    @available(macOS 14, *)
    private func untilSent(_ stage: TakeStage, _ slots: [Int]) async {
        for _ in 0..<20_000 {
            var missing = false
            for slot in slots where await !sent(stage, slot) { missing = true }
            if !missing { return }
            await Task.yield()
        }
        Issue.record("the orders never went out")
    }

    /// Three cameras are asked to start and C never says it did.
    @available(macOS 14, *)
    private func startWithoutC(_ stage: TakeStage) async {
        await stage.links[2].fakeSession.silenceReports(true)
        let plan = stage.coordinator.recordPlan(slot: nil)
        let recording = Task { await stage.coordinator.record(plan, together: true) }
        await untilSent(stage, [0, 1, 2])
        #expect(
            stage.coordinator.readiness.notice == nil, "nothing is claimed while the cameras answer")
        for slot in 0...1 { await stage.links[slot].fakeSession.advance(by: .seconds(1)) }
        await stage.links[2].fakeSession.advance(by: .seconds(60))
        await recording.value
        #expect(stage.coordinator.readiness.notice?.text == "2 of 3 are recording · look at C")
        #expect(stage.coordinator.readiness.notice?.complete == false)
    }

    /// A and B roll without C, which answers nothing, and are told to stop. B never says it did.
    @available(macOS 14, *)
    private func stopTheTwoThatAnswer(_ stage: TakeStage) async throws {
        let c = stage.coordinator
        stage.links[2].snapshot = CameraSnapshot(session: stage.links[2].fakeSession.id)
        for _ in 0..<8 { try await stage.second([true, true, nil]) }
        await stage.links[1].fakeSession.silenceReports(true)
        let plan = try #require(c.recordContext(slot: nil).subset)
        #expect(plan.direction == .stop && plan.targets.count == 2)
        let stopping = Task { await c.record(plan, together: true) }
        await untilSent(stage, [0, 1])
        await stage.links[0].fakeSession.advance(by: .seconds(1))
        await stage.links[1].fakeSession.advance(by: .seconds(60))
        await stopping.value
    }

    // MARK: Ready?

    @available(macOS 14, *)
    @Test func theAnswerIsOneSentenceAndTheTableHasAColumnPerCamera() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        #expect(c.readiness.report == nil, "nothing is said before the cameras are heard")
        for slot in 0..<3 { tell(stage, slot) }
        try await stage.second()
        let ready = try #require(c.readiness.report)
        #expect(ready.isReady)
        #expect(MultiviewReadinessCopy.sentence(ready) == "All 3 ready for 60 min")
        #expect(c.readiness.columns.map(\.letter) == ["A", "B", "C"])
        #expect(c.readiness.columns.allSatisfy { $0.values.count == MultiviewReadinessCopy.rows.count })
        #expect(c.readiness.columns.first?.values.contains("25p") == true)
        #expect(c.readiness.columns.first?.values.contains("95 min") == true)

        for slot in 0..<3 { tell(stage, slot) { if slot == 1 { $0.fps = 30 } } }
        try await stage.second()
        let report = try #require(c.readiness.report)
        #expect(!report.isReady)
        #expect(MultiviewReadinessCopy.sentence(report) == "B 30p, A and C 25p")
        #expect(report.severity(of: stage.entry(1), .frameRate) == .red)
        c.stop()
        #expect(c.readiness == MultiviewReadinessState())
    }

    @available(macOS 14, *)
    @Test func aDifferentISOIsSaidAndIsInTheTable() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for slot in 0..<3 { tell(stage, slot) { if slot == 1 { $0.iso = 3_200 } } }
        try await stage.second()
        let report = try #require(c.readiness.report)
        #expect(MultiviewReadinessCopy.sentence(report) == "ISO: B 3200, A and C 400")
        #expect(c.readiness.columns.map { $0.values.contains("3200") } == [false, true, false])
        #expect(c.recordContext(slot: nil).press.warnings(c.recordPlan(slot: nil)).isEmpty, "amber")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aLongerTakeIsJudgedAtOnce() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for slot in 0..<3 { tell(stage, slot) }
        try await stage.second()
        #expect(c.readiness.report?.isReady == true)
        c.planTake(minutes: 120)
        #expect(c.presentation.plannedMinutes == 120)
        let report = try #require(c.readiness.report)
        #expect(MultiviewReadinessCopy.sentence(report) == "A, B and C: card for less than 120 min")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func offScreenNothingIsReady() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for slot in 0..<3 { tell(stage, slot) }
        try await stage.second()
        #expect(c.readiness.report?.isReady == true)
        c.setInBackground(true)
        try await stage.second()
        #expect(c.readiness.report == nil, "what was true before is not known now")
        #expect(c.readiness.columns.count == 3)
        #expect(
            c.readiness.columns.flatMap(\.values).allSatisfy { $0 == MultiviewTally.unavailable },
            "nor are the values in the open sheet")
        c.stop()
    }

    @Test func whatIsNotKnownGoesInOneLinePerCamera() {
        let now = Date(timeIntervalSince1970: 1_000)
        let report = TakeReadiness(
            [
                TakeFacts(
                    entry: MonitorEntryID(), letter: "A", name: "Wide", updatedAt: now, mode: .video)
            ], at: now, plannedMinutes: 60)
        #expect(
            MultiviewReadinessCopy.lines(report).map(\.text) == [
                "A: no data on frame rate, orientation, color, card, resolution, white balance, "
                    + "exposure and battery",
                "A: not heard yet, say something",
            ])
        #expect(!report.isReady)
    }

    // MARK: The question

    @available(macOS 14, *)
    @Test func aCardThatLosesAMinuteOrACameraThatWaversNeverClosesTheQuestion() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for slot in 0..<3 { tell(stage, slot) }
        let asked = c.recordContext(slot: nil)
        #expect(asked.canConfirm)
        #expect(asked.press.warnings(asked.plan).isEmpty, "nothing red: one press starts")
        for slot in 0..<3 { tell(stage, slot) { $0.cardSeconds = 59 * 60; $0.batteryPercent = 12 } }
        let later = c.recordContext(slot: nil)
        #expect(later == asked)
        #expect(asked.press.warnings(asked.plan) == ["A, B and C: card for less than 60 min"])
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aStartNamesTheCameraAndTheReasonAndAStopAsksNothingNew() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for slot in 0..<3 { tell(stage, slot) { if slot == 1 { $0.mode = .slowMotion } } }
        let start = c.recordContext(slot: nil)
        #expect(start.canConfirm, "it warns, and never blocks")
        #expect(start.press.warnings(start.plan) == ["B: slow motion"])
        #expect(c.recordContext(slot: 1).press.warnings(c.recordPlan(slot: 1)).isEmpty)

        await stage.report([true, true, true])
        let stop = c.recordContext(slot: nil)
        #expect(stop.stopping && stop.canConfirm)
        #expect(stop.press.warnings(stop.plan).isEmpty)
        #expect(stop.press.missing() == nil, "all of them roll")
        c.stop()
    }

    /// The phone was in a pocket: every report is old for a moment, and no camera is to blame.
    @available(macOS 14, *)
    @Test func aPressJustAfterComingBackBlamesNoCamera() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for slot in 0..<3 { tell(stage, slot) }
        try await stage.second()
        c.setInBackground(true)
        for _ in 0..<8 { try await stage.second() }
        c.setInBackground(false)
        let plan = c.recordPlan(slot: nil)
        #expect(c.recordContext(slot: nil).press.warnings(plan).isEmpty)
        for _ in 0..<4 { try await stage.second() }
        #expect(
            c.recordContext(slot: nil).press.warnings(plan) == ["A, B and C: not answering"],
            "still silent once the stage hears again")
        c.stop()
    }

    // MARK: The others

    @available(macOS 14, *)
    @Test func theOthersJoinAndTheOneThatRollsHearsNothing() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([true, false, false])
        let context = c.recordContext(slot: nil)
        #expect(context.stopping, "the button still stops with the same press")
        #expect(c.readiness.offer == nil, "it does not flash by while the cameras are started")
        for _ in 0..<3 { try await stage.second([true, false, false]) }
        #expect(c.readiness.offer?.title == "Record B and C too")
        let missing = try #require(context.press.missing())
        #expect(missing.title == "Record B and C too")
        #expect(Set(missing.entries) == [stage.entry(1), stage.entry(2)])

        let joining = Task { await c.recordMissing(missing) }
        await untilSent(stage, [1, 2])
        #expect(c.readiness.offer == nil)
        for slot in 1...2 { await stage.links[slot].fakeSession.advance(by: .seconds(1)) }
        await joining.value
        #expect(await !sent(stage, 0), "nothing reaches the camera that was rolling")
        #expect(c.readiness.notice?.text == "All 3 are recording")
        #expect(c.readiness.notice?.complete == true)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func anOfferTurnedDownStaysAwayWhileTheSameCamerasAreOut() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<4 { try await stage.second([true, false, false]) }
        #expect(c.readiness.offer != nil)
        c.declineRecordOffer()
        #expect(c.readiness.offer == nil)
        for _ in 0..<5 { try await stage.second([true, false, false]) }
        #expect(c.readiness.offer == nil)
        for _ in 0..<4 { try await stage.second([true, true, false]) }
        #expect(c.readiness.offer?.title == "Record C too")
        c.stop()
    }

    /// C goes on recording after a stop, or comes back recording from having been lost: that is no
    /// reason to start again the two that have just been stopped.
    @available(macOS 14, *)
    @Test func theCamerasJustStoppedAreNotOffered() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([true, true, true])
        await stage.links[2].fakeSession.silenceReports(true)
        let plan = c.recordPlan(slot: nil)
        #expect(plan.direction == .stop)
        let stopping = Task { await c.record(plan, together: true) }
        await untilSent(stage, [0, 1, 2])
        for slot in 0...1 { await stage.links[slot].fakeSession.advance(by: .seconds(1)) }
        await stage.links[2].fakeSession.advance(by: .seconds(60))
        await stopping.value
        await stage.links[2].fakeSession.silenceReports(false)
        for _ in 0..<6 {
            try await stage.second([false, false, true])
            #expect(c.readiness.offer == nil)
        }
        for _ in 0..<8 { try await stage.second([false, false, nil]) }
        for _ in 0..<6 {
            try await stage.second([false, false, true])
            #expect(c.readiness.offer == nil, "nobody has asked for another take")
        }

        // Every camera says that the take is over. In the next one, C starts before the others.
        try await stage.second([false, false, false])
        for _ in 0..<6 { try await stage.second([false, false, true]) }
        #expect(c.readiness.offer?.title == "Record A and B too")
        c.stop()
    }

    /// C is switched off in its tile, and it had said that it was idle. The take is over all the
    /// same, and in the next one, started on A's body, B is offered again.
    @available(macOS 14, *)
    @Test func aCameraThatIsSwitchedOffDoesNotSilenceTheNextOffer() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        c.keepsTryingDuringTake = true
        await stage.open()
        try await stage.second([false, false, false])
        try await stopTheTwoThatAnswer(stage)
        await stage.links[1].fakeSession.silenceReports(false)
        for _ in 0..<2 { try await stage.second([false, false, nil]) }
        for _ in 0..<6 { try await stage.second([true, false, nil]) }
        #expect(c.readiness.offer?.title == "Record B too")
        c.stop()
    }

    // MARK: What the press did

    @available(macOS 14, *)
    @Test func aPartialResultStaysUntilItIsNoLongerTrue() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        await startWithoutC(stage)
        for _ in 0..<6 { try await stage.second([true, true, false]) }
        #expect(c.readiness.notice?.complete == false, "it waits for the operator")

        try await stage.second([true, true, true])
        #expect(c.readiness.notice?.text == "All 3 are recording")
        for _ in 0..<3 { try await stage.second([true, true, true]) }
        #expect(c.readiness.notice == nil, "good news leaves by itself")
        c.stop()
    }

    /// The red alarm and the notice would say the same about C: only the alarm is on screen, and
    /// reading it is enough.
    @available(macOS 14, *)
    @Test func theAlarmAndTheNoticeNeverSayTheSameTwice() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        await startWithoutC(stage)
        #expect(c.readiness.shownNotice != nil, "the press is answered before the alarm is sure")
        for _ in 0..<3 { try await stage.second([true, true, false]) }
        #expect(c.recordAlerts.map(\.problem) == [.notStarted])
        #expect(c.readiness.shownNotice == nil)
        c.acknowledgeRecordAlert(stage.entry(2))
        for _ in 0..<2 { try await stage.second([true, true, false]) }
        #expect(c.recordAlerts.isEmpty)
        #expect(c.readiness.shownNotice == nil, "the operator has already read it")
        c.stop()
    }

    /// The cameras change places, and then each one is stopped by hand: the count never names the
    /// wrong camera, and does not outlive its take.
    @available(macOS 14, *)
    @Test func aCountFollowsTheLettersAndEndsWithItsTake() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        await startWithoutC(stage)
        for _ in 0..<2 { try await stage.second([true, true, false]) }
        let told = try #require(c.readiness.notice)
        c.presentation.move(2, to: 0)
        try await stage.second([true, true, false])
        #expect(c.readiness.notice?.text == "2 of 3 are recording · look at A")
        #expect(c.readiness.notice?.revision == told.revision, "it is still the same notice")
        try await stage.second([true, false, false])
        #expect(c.readiness.notice?.complete == false, "one of the two it counted still rolls")
        try await stage.second([false, false, false])
        #expect(c.readiness.notice == nil, "no camera records any more")
        c.stop()
    }

    /// Cameras are switched off after a take: the ones that stopped did stop, and the one that never
    /// said so is still the one to look at.
    @available(macOS 14, *)
    @Test func aStoppedCameraThatIsSwitchedOffStillCountsAsStopped() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([true, true, true])
        await stage.links[2].fakeSession.silenceReports(true)
        let plan = c.recordPlan(slot: nil)
        #expect(plan.direction == .stop)
        let stopping = Task { await c.record(plan, together: true) }
        await untilSent(stage, [0, 1, 2])
        for slot in 0...1 { await stage.links[slot].fakeSession.advance(by: .seconds(1)) }
        await stage.links[2].fakeSession.advance(by: .seconds(60))
        await stopping.value
        #expect(c.readiness.notice?.text == "2 of 3 stopped · C may still be recording")
        for _ in 0..<2 { try await stage.second([false, false, true]) }
        for _ in 0..<10 { try await stage.second() }
        #expect(c.readiness.notice?.text == "2 of 3 stopped · C may still be recording")
        try await stage.second([nil, nil, false])
        #expect(c.readiness.notice?.text == "All 3 stopped")
        c.stop()
    }

    /// C ran out of battery between two takes. It had said that it was idle: there was nothing to
    /// stop in it, and naming it in every take would hide the one that does go on.
    @available(macOS 14, *)
    @Test func aStopDoesNotNameACameraThatWasIdleWhenItWasSwitchedOff() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        c.keepsTryingDuringTake = true
        await stage.open()
        try await stage.second([false, false, false])
        try await stopTheTwoThatAnswer(stage)
        #expect(c.readiness.notice?.text == "1 of 2 stopped · B may still be recording")
        for _ in 0..<3 { try await stage.second([false, true, nil]) }
        #expect(c.readiness.notice?.text == "1 of 2 stopped · B may still be recording")

        // C is switched on again for a moment: it counts while it answers, and B is still the one.
        for _ in 0..<2 { try await stage.second([false, true, false]) }
        #expect(c.readiness.notice?.text == "2 of 3 stopped · B may still be recording")
        for _ in 0..<8 { try await stage.second([false, true, nil]) }
        #expect(c.readiness.notice?.text == "1 of 2 stopped · B may still be recording")
        try await stage.second([false, false, nil])
        #expect(c.readiness.notice?.text == "All 2 stopped")
        #expect(c.readiness.notice?.complete == true)
        c.stop()
    }

    /// The same, but nobody has ever heard C: it may be recording.
    @available(macOS 14, *)
    @Test func aStopNamesACameraThatNeverSaidWhatItWasDoing() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        c.keepsTryingDuringTake = true
        await stage.open()
        stage.links[2].recordReport = nil
        try await stopTheTwoThatAnswer(stage)
        #expect(
            c.readiness.notice?.text
                == "1 of 3 stopped · check B and C, they may still be recording")
        c.stop()
    }

    /// "Press again" is about the red button, and only while it does what was asked.
    @available(macOS 14, *)
    @Test func pressAgainIsNotSaidOnceTheButtonMeansStop() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        let start = c.recordContext(slot: nil)
        start.press.dropped()
        #expect(c.readiness.notice?.text == "Nothing was sent · press again")
        try await stage.second([true, true, true])
        #expect(c.readiness.notice == nil, "they were started by hand: pressing again would stop them")

        // The question about that start was still open when the first camera began to record.
        start.press.dropped()
        #expect(c.readiness.notice?.text == "Nothing was sent · look at the cameras")
        for _ in 0..<3 { try await stage.second([true, true, true]) }
        #expect(c.readiness.notice != nil, "it waits for the operator")

        let stop = c.recordContext(slot: nil)
        #expect(stop.stopping)
        stop.press.dropped()
        #expect(c.readiness.notice?.text == "Nothing was sent · press again")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aPressThatSendsNothingSaysSo() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        let plan = c.recordPlan(slot: nil)
        await stage.links[1].fakeSession.cameraReportsRecording(nil)
        await stage.links[1].syncSnapshot()
        await c.record(plan, together: true)
        for slot in 0..<3 { #expect(await !sent(stage, slot)) }
        let first = try #require(c.readiness.notice)
        #expect(first.text == "Nothing was sent · press again")
        for _ in 0..<5 { try await stage.second() }
        #expect(c.readiness.notice == first, "it stays until it is touched")

        // The button gives up by itself: its question closed because a camera changed.
        c.recordContext(slot: nil).press.dropped()
        #expect(c.readiness.notice?.text == first.text)
        #expect(c.readiness.notice != first, "the same words again are a new notice")
        c.dismissRecordNotice()
        #expect(c.readiness.notice == nil)

        c.groupRecordingBusy = true
        c.recordContext(slot: nil).press.dropped()
        #expect(c.readiness.notice == nil, "the press on its way tells its own result")
        c.groupRecordingBusy = false
        c.stop()
    }

    @Test func theResultCountsTheCamerasAndNamesTheOnesToLookAt() {
        typealias Copy = MultiviewReadinessCopy
        #expect(Copy.outcome(.start, of: 3, missing: []) == "All 3 are recording")
        #expect(Copy.outcome(.start, of: 3, missing: ["C"]) == "2 of 3 are recording · look at C")
        #expect(Copy.outcome(.start, of: 3, missing: ["B", "C"]) == "1 of 3 are recording · check B and C")
        #expect(Copy.outcome(.start, of: 3, missing: ["A", "B", "C"]) == "No camera confirmed · look at them")
        #expect(Copy.outcome(.stop, of: 3, missing: []) == "All 3 stopped")
        #expect(Copy.outcome(.stop, of: 3, missing: ["B"]) == "2 of 3 stopped · B may still be recording")
        #expect(
            Copy.outcome(.stop, of: 3, missing: ["A", "B"])
                == "1 of 3 stopped · check A and B, they may still be recording")
        #expect(Copy.outcome(.start, of: 1, missing: []) == "Recording")
        #expect(Copy.outcome(.stop, of: 1, missing: ["A"]) == "The camera did not confirm · look at it")
    }
}
