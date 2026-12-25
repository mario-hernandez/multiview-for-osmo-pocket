import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import OpenCineRelay
import Testing

/// An app in the middle of copying one camera's settings to the others.
@MainActor
private final class CopyingHost: MultiviewHost {
    let app: TakeHost
    let copiesSettings = true

    init(_ app: TakeHost) { self.app = app }
    func takeFacts(slot: Int) -> TakeFacts? { app.takeFacts(slot: slot) }
}

/// What the wrist does and hears of the running take beyond start and stop: its marks, the amber
/// warnings, and what was not right when it asked for the take.
@MainActor @Suite(.inSpanish) struct MultiviewWristTakeTests {
    /// One second in which the three cameras speak.
    @available(macOS 14, *)
    private func second(
        _ stage: TakeStage, rolling: Bool, fps: [Int] = [25, 25, 25],
        battery: [Int] = [90, 90, 90], card: [Int] = [9_000, 9_000, 9_000]
    ) async throws {
        for slot in 0..<3 {
            stage.host.facts[slot] = TakeFacts(
                entry: stage.entry(slot), letter: stage.coordinator.presentation.letter(slot),
                name: "Camera", updatedAt: stage.clock.date, mode: .video, fps: fps[slot],
                batteryPercent: battery[slot], cardSeconds: card[slot], recording: rolling)
        }
        try await stage.second([rolling, rolling, rolling])
    }

    @available(macOS 14, *)
    private func nothingWasSent(_ stage: TakeStage) async -> Bool {
        for link in stage.links where await !link.fakeSession.wire.isEmpty { return false }
        return !stage.coordinator.groupRecordingBusy
    }

    @available(macOS 14, *)
    @Test func aMarkIsTheMomentOfTheTapOnceAndNeverAnOrder() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        #expect(c.wristCommand(.mark(WatchMark(elapsed: 0))).error == WatchGroupCopy.openPhone)
        await stage.open()
        try await second(stage, rolling: false)
        #expect(c.wristGroup().marks == nil, "without a take there is no button")
        let early = c.wristCommand(.mark(WatchMark(elapsed: 0)))
        #expect(!early.accepted && early.error == WatchGroupCopy.nothingToMark)

        for _ in 0..<6 { try await second(stage, rolling: true) }
        var shown = c.wristGroup()
        #expect(shown.marks == 0)
        let mark = WatchMark(elapsed: 2.5)
        let tapped = stage.clock.date.addingTimeInterval(-2.5)
        let first = c.wristCommand(.mark(mark), shown: shown)
        #expect(first.accepted && first.mark == 1)
        shown = c.wristGroup(previous: shown.after(.mark(mark), first))
        #expect(shown.lastMark == .init(id: mark.id, number: 1) && shown.marks == 1)

        // The answer got lost and the wrist asks again, three seconds later.
        for _ in 0..<3 { try await second(stage, rolling: true) }
        let again = WatchMark(id: mark.id, elapsed: 5.5)
        let repeated = c.wristCommand(.mark(again), shown: shown)
        #expect(repeated.accepted && repeated.mark == 1)
        #expect(shown.after(.mark(again), repeated) == shown)

        // One made on the phone counts in the same take.
        #expect(c.mark(from: .phone, at: stage.clock.date))
        try await second(stage, rolling: true)
        let last = WatchMark(elapsed: 0)
        #expect(c.wristCommand(.mark(last), shown: shown).mark == 3)

        let marks = try #require(c.shootReport?.takes.last?.marks)
        #expect(marks.map(\.origin) == [.watch, .phone, .watch])
        #expect(marks.first?.at.milliseconds == ShootMoment(tapped).milliseconds)
        #expect(await nothingWasSent(stage), "it reaches the report and no camera")
        #expect(c.wristGroup().stops && c.wristGroup().press == .all, "stop is where it was")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theWarningsReachTheLineOfTheirCamera() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<3 {
            try await second(stage, rolling: true, battery: [90, 90, 18], card: [500, 9_000, 9_000])
        }
        let group = c.wristGroup()
        #expect(group.cameras.map(\.warnings) == [["tarjeta <10 min"], nil, ["batería baja"]])
        #expect(group.alerts.isEmpty && !group.canStartMissing, "a warning is not a problem")

        // A drag trades places: the third camera is A now, and the first one is C.
        c.presentation.move(2, to: 0)
        try await second(stage, rolling: true, battery: [90, 90, 18], card: [500, 9_000, 9_000])
        #expect(c.wristGroup().cameras.map(\.id) == ["A", "B", "C"])
        #expect(c.wristGroup().cameras.map(\.warnings) == [["batería baja"], nil, ["tarjeta <10 min"]])
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aTakeWithSomethingWrongStartsAllTheSameAndTheWristSaysIt() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<2 { try await second(stage, rolling: false, fps: [25, 25, 30]) }
        let shown = c.wristGroup()
        #expect(shown.advice == nil, "nothing is said until the take is asked for")
        let started = c.wristCommand(.startAll, shown: shown)
        #expect(started.accepted && started.error == nil)
        #expect(started.note == "Grabando, pero C va a 30 fps")
        await stage.until { c.groupRecordingBusy }

        // It stays through the start and the take, and goes with it.
        var state = c.wristGroup(previous: shown.after(.startAll, started))
        #expect(state.advice == started.note)
        try await second(stage, rolling: true, fps: [25, 25, 30])
        state = c.wristGroup(previous: state)
        #expect(state.advice == started.note && state.rollingSince != nil)
        try await second(stage, rolling: false, fps: [25, 25, 30])
        #expect(c.wristGroup(previous: state).advice == nil)
        c.stop()
    }

    /// The copy ends as the take starts, and only the phone shows it. What is red is said first, and
    /// a stop has nothing to say.
    @available(macOS 14, *)
    @Test func aTakeThatCutsTheCopyOfSettingsSaysSo() async throws {
        let words: [(fps: [Int], note: String)] = [
            ([25, 25, 25], WatchGroupCopy.matchCut), ([25, 25, 30], "Grabando, pero C va a 30 fps"),
        ]
        for (fps, note) in words {
            let stage = TakeStage()
            let c = stage.coordinator
            let host = CopyingHost(stage.host)
            c.host = host
            await stage.open()
            for _ in 0..<2 { try await second(stage, rolling: false, fps: fps) }
            let started = c.wristCommand(.startAll)
            #expect(started.accepted, "the take is never held back")
            #expect(started.note == note)
            await stage.until { c.groupRecordingBusy }
            c.stop()
            #expect(host.copiesSettings)
        }

        let stage = TakeStage()
        let c = stage.coordinator
        let host = CopyingHost(stage.host)
        c.host = host
        await stage.open()
        for _ in 0..<2 { try await second(stage, rolling: true) }
        let stopped = c.wristCommand(.stopAll)
        #expect(stopped.accepted && stopped.note == nil)
        await stage.until { c.groupRecordingBusy }
        c.stop()
        #expect(host.copiesSettings)
    }

    /// The phone was off screen: for three seconds every report is old, and that is no camera's
    /// fault. The phone's own press knows it; the wrist says the same.
    @available(macOS 14, *)
    @Test func aStartJustAfterComingBackAccusesNoCamera() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<2 { try await second(stage, rolling: false) }
        c.setInBackground(true)
        for _ in 0..<8 { try await stage.second() }
        c.setInBackground(false)
        let started = c.wristCommand(.startAll, shown: c.wristGroup())
        #expect(started.accepted && started.note == nil)
        await stage.until { c.groupRecordingBusy }
        c.stop()
    }

    /// Put right on the phone and started there, the next take must not carry these words.
    @available(macOS 14, *)
    @Test func aStartThatCameToNothingTakesItsWordsWithIt() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<2 { try await second(stage, rolling: false, fps: [25, 25, 30]) }
        for link in stage.links { await link.fakeSession.silenceReports(true) }
        let shown = c.wristGroup()
        let started = c.wristCommand(.startAll, shown: shown)
        #expect(started.note != nil)
        await stage.until { c.groupRecordingBusy }
        let asked = c.wristGroup(previous: shown.after(.startAll, started))
        #expect(asked.press == .waiting && asked.advice == started.note)

        for link in stage.links.prefix(3) {
            for _ in 0..<20_000 {
                let sent = await !link.fakeSession.wire.isEmpty
                if sent { break }
                await Task.yield()
            }
            await link.fakeSession.advance(by: .seconds(60))
        }
        await stage.until { !c.groupRecordingBusy }
        #expect(!c.anyRecording)
        let ended = c.wristGroup(previous: asked)
        #expect(ended.press != .waiting && ended.advice == nil)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraLeftOutOnPurposeIsNotCompared() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<2 { try await second(stage, rolling: false, fps: [25, 30, 30]) }
        await stage.links[1].fakeSession.cameraReportsRecording(nil)
        await stage.links[1].syncSnapshot()
        #expect(c.wristGroup().press == .some)
        let started = c.wristCommand(.startReady)
        #expect(started.note == "Grabando, pero A y C no van a los mismos fps", "B does not record")
        await stage.until { c.groupRecordingBusy }
        c.stop()
    }

    @available(macOS 14, *)
    @Test func withNothingWrongTheWristHasNothingToSay() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        // Color, size and the rest are not known here: that is not something wrong.
        for _ in 0..<2 { try await second(stage, rolling: false) }
        let started = c.wristCommand(.startAll)
        #expect(started == WatchCommandResult(accepted: true, isRecording: false, error: nil))
        c.stop()
    }
}
