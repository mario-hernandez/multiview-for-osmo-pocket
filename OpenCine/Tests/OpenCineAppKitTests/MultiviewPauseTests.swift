import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineMulticam
import Testing

/// Between takes: since when nothing records, and the notice the operator asks for. What is not
/// known is not said, and a camera that records ends it all.
@MainActor @Suite struct MultiviewPauseTests {
    /// A stage whose three cameras have rolled for `seconds` and have just been stopped.
    @available(macOS 14, *)
    private func paused(after seconds: Int, allowed: Bool? = true) async throws -> TakeStage {
        let stage = TakeStage()
        stage.host.phoneNoticesAllowed = allowed
        await stage.open()
        try await stage.second([false, false, false])
        for _ in 0..<seconds { try await stage.second([true, true, true]) }
        #expect(stage.coordinator.takePause == MultiviewPauseState(), "a take runs")
        try await stop(stage)
        return stage
    }

    /// The operator stops them. The take's report may be a second behind the cameras.
    @available(macOS 14, *)
    private func stop(_ stage: TakeStage) async throws {
        for slot in 0..<3 { stage.host.liveViewStops[slot] = stage.clock.date }
        try await rest(stage, 2)
    }

    @available(macOS 14, *)
    private func rest(_ stage: TakeStage, _ seconds: Int) async throws {
        for _ in 0..<seconds { try await stage.second([false, false, false]) }
    }

    @available(macOS 14, *)
    @Test func afterATakeItSaysSinceWhenNothingRecords() async throws {
        let stage = try await paused(after: 5)
        let c = stage.coordinator
        #expect(c.takePause == MultiviewPauseState(), "a short take offers nothing")
        try await rest(stage, 50)
        #expect(c.takePause.minutes == nil)
        try await rest(stage, 12)
        #expect(c.takePause.minutes == 1)
        try await rest(stage, 60)
        #expect(c.takePause.minutes == 2)

        // B goes quiet: it may be recording.
        for _ in 0..<7 { try await stage.second([false, nil, false]) }
        #expect(c.takePause.minutes == nil)
        try await rest(stage, 1)
        #expect(c.takePause.minutes == 2)

        try await stage.second([false, true, false])
        #expect(c.takePause == MultiviewPauseState())
        c.stop()
    }

    /// C dies in the first song and nobody takes it off the stage: the second goes on without it.
    @available(macOS 14, *)
    @Test func aCameraLostBeforeTheLastTakeIsNotWaitedFor() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        for _ in 0..<3 { try await stage.second([true, true, true]) }
        for _ in 0..<9 { try await stage.second([true, true, nil]) }
        #expect(c.recordAlerts.map(\.entry) == [stage.entry(2)])
        c.acknowledgeRecordAlert(stage.entry(2))
        func stopTwo() async throws {
            for slot in 0..<2 { stage.host.liveViewStops[slot] = stage.clock.date }
            for _ in 0..<75 { try await stage.second([false, false, nil]) }
        }
        try await stopTwo()
        #expect(c.takePause.minutes == nil, "it may be recording that song still")
        for _ in 0..<5 { try await stage.second([true, true, nil]) }
        try await stopTwo()
        #expect(c.takePause.minutes == 1)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func beforeTheFirstTakeItSaysNothing() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await rest(stage, 70)
        #expect(c.takePause == MultiviewPauseState())
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aLongTakeOffersANoticeForTenSeconds() async throws {
        let stage = try await paused(after: 303)
        let c = stage.coordinator
        #expect(c.takePause.offers)
        #expect(c.takePause.usual == nil)
        try await rest(stage, 8)
        #expect(c.takePause.offers)
        try await rest(stage, 2)
        #expect(!c.takePause.offers)
        #expect(stage.host.notices[.pause] == nil, "nothing was chosen")
        try await rest(stage, 5)
        #expect(!c.takePause.offers, "once per take")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theNoticeWaitsUntilACameraRecords() async throws {
        let stage = try await paused(after: 303)
        let c = stage.coordinator
        let column = c.noticeColumn
        c.remindAfterPause(minutes: 15)
        #expect(c.noticeColumn != column, "the notice takes the place of the choice")
        let at = stage.clock.date.addingTimeInterval(900)
        #expect(stage.host.notices[.pause] == MultiviewPhoneNoticePlan.pause(minutes: 15))
        #expect(!c.takePause.offers)
        #expect(c.takePause.noticeHour == MultiviewPhoneNoticePlan.hour(at))
        #expect(stage.host.kept[.pause] == Data("15".utf8))
        #expect(stage.host.noticeQuestions == 0, "iOS had already said yes")
        try await rest(stage, 30)
        #expect(stage.host.notices[.pause]?.count == 4)

        try await stage.second([true, false, false])
        #expect(stage.host.notices[.pause] == nil)
        #expect(c.takePause == MultiviewPauseState())
        c.remindAfterPause(minutes: 10)
        #expect(stage.host.notices[.pause] == nil, "never during a take")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theChoiceIsRememberedAndMayBeTakenBack() async throws {
        let stage = TakeStage()
        stage.host.kept[.pause] = Data("30".utf8)
        stage.host.phoneNoticesAllowed = true
        await stage.open()
        try await stage.second([false, false, false])
        for _ in 0..<303 { try await stage.second([true, true, true]) }
        try await stop(stage)
        let c = stage.coordinator
        #expect(c.takePause.offers && c.takePause.usual == 30)

        c.remindAfterPause(minutes: 10)
        c.cancelPauseNotice()
        #expect(stage.host.notices[.pause] == nil)
        #expect(c.takePause.noticeHour == nil)

        // The last notice is five minutes after its hour: then nothing waits any more.
        c.remindAfterPause(minutes: 10)
        try await rest(stage, 899)
        #expect(c.takePause.noticeHour != nil)
        try await rest(stage, 1)
        #expect(c.takePause.noticeHour == nil)
        #expect(c.takePause.minutes == 15)

        c.remindAfterPause(minutes: 10)
        c.stop()
        #expect(stage.host.notices[.pause] == nil)
        #expect(c.takePause == MultiviewPauseState())
    }

    @available(macOS 14, *)
    @Test func whereIOSShowsNoNoticesNoneIsPromised() async throws {
        let denied = try await paused(after: 303, allowed: false)
        #expect(!denied.coordinator.takePause.offers)
        denied.coordinator.stop()

        let stage = try await paused(after: 303, allowed: nil)
        let c = stage.coordinator
        #expect(c.takePause.offers)
        c.remindAfterPause(minutes: 10)
        #expect(stage.host.noticeQuestions == 1)
        try await rest(stage, 2)
        #expect(c.takePause.noticeHour != nil, "he has not answered yet")
        stage.host.phoneNoticesAllowed = false
        try await rest(stage, 1)
        #expect(c.takePause.noticeHour == nil)
        #expect(stage.host.notices[.pause] == nil)
        c.stop()
    }
}
