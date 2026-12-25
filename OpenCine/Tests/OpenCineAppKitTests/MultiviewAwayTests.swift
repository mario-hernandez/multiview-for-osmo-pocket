import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineMulticam
import Testing

/// Leaving the app with cameras recording: the notices are there at that moment, and gone when they
/// would no longer be true.
@MainActor @Suite struct MultiviewAwayTests {
    /// An open stage whose three cameras roll.
    @available(macOS 14, *)
    private func rolling() async throws -> TakeStage {
        let stage = TakeStage()
        await stage.open()
        try await stage.second([false, false, false])
        for _ in 0..<3 { try await stage.second([true, true, true]) }
        return stage
    }

    @available(macOS 14, *)
    @Test func leavingATakeLeavesThreeNoticesAndComingBackTakesThemAway() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        #expect(stage.host.notices[.away] == nil)
        let left = stage.clock.date
        c.setInBackground(true)
        #expect(stage.host.notices[.away] == MultiviewPhoneNoticePlan.away(since: left))
        // Awake for a moment, off screen: nobody has stopped, so they stay.
        for _ in 0..<15 { try await stage.second([true, true, true]) }
        #expect(stage.host.notices[.away]?.count == 3)

        c.setInBackground(false)
        #expect(stage.host.notices[.away] == nil)
        #expect(c.away.seconds == 15)
        for _ in 0..<19 { try await stage.second([true, true, true]) }
        #expect(c.away.seconds == 15)
        try await stage.second([true, true, true])
        #expect(c.away == MultiviewAwayState(), "it leaves by itself")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aShortAbsenceIsNotTold() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        c.setInBackground(true)
        for _ in 0..<4 { try await stage.second([true, true, true]) }
        c.setInBackground(false)
        #expect(stage.host.notices[.away] == nil)
        #expect(c.away.seconds == nil)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func withNothingRecordingNobodyIsTold() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        c.setInBackground(true)
        #expect(stage.host.notices[.away] == nil)
        for _ in 0..<15 { try await stage.second([false, false, false]) }
        c.setInBackground(false)
        #expect(c.away.seconds == nil)
        c.stop()
    }

    #if DEBUG
        @available(macOS 14, *)
        @Test func aStopConfirmedAfterLeavingTakesTheNoticesAway() async throws {
            let stage = try await rolling()
            let c = stage.coordinator
            c.reviewOrder(.stop)
            c.setInBackground(true)
            #expect(stage.host.notices[.away]?.count == 3, "no camera has confirmed it")
            try await stage.second([false, false, true])
            #expect(stage.host.notices[.away]?.count == 3)
            try await stage.second([false, false, false])
            #expect(stage.host.notices[.away] == nil)
            for _ in 0..<15 { try await stage.second([false, false, false]) }
            c.setInBackground(false)
            #expect(c.away.seconds == nil, "there was nothing to watch")
            c.stop()
        }
    #endif

    @available(macOS 14, *)
    @Test func camerasThatStopByThemselvesOffScreenKeepTheNotices() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        c.setInBackground(true)
        for _ in 0..<5 { try await stage.second([false, false, false]) }
        #expect(stage.host.notices[.away]?.count == 3, "nobody asked for it: he does not know")
        c.stop()
        #expect(stage.host.notices[.away] == nil)
        #expect(c.away == MultiviewAwayState())
    }

    /// iOS closed the app while it was away: the next one does not know that it had left.
    @available(macOS 14, *)
    @Test func whatAClosedAppLeftWaitingIsTakenBackOnOpeningTheStage() async throws {
        let stage = TakeStage()
        stage.host.replacePhoneNotices(
            .away, with: MultiviewPhoneNoticePlan.away(since: stage.clock.date))
        await stage.open()
        try await stage.second([true, true, true])
        #expect(stage.host.notices[.away] == nil)
        stage.coordinator.setInBackground(true)
        #expect(stage.host.notices[.away]?.count == 3)
        stage.coordinator.stop()
    }

    @available(macOS 14, *)
    @Test func iOSIsAskedFromTheReadySheetAndNeverDuringATake() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        #expect(stage.host.noticeQuestions == 0)
        c.readinessOpened()
        #expect(stage.host.noticeQuestions == 1)
        try await stage.second([true, true, true])
        c.readinessOpened()
        #expect(stage.host.noticeQuestions == 1)
        c.stop()
    }
}
