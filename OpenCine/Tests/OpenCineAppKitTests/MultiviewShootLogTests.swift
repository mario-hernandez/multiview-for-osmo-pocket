import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import Testing

/// The report on the stage: it opens and closes with the cameras, tells the app when there is
/// something to keep, and a mark never becomes an order.
@MainActor @Suite(.inSpanish) struct MultiviewShootLogTests {
    @available(macOS 14, *)
    @Test func aTakeOpensAndClosesWithTheCamerasOwnReports() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        #expect(c.shootReport == nil, "nothing was filmed")
        #expect(!c.canMark)

        try await stage.second([true, false, false])
        #expect(c.canMark && c.shootLog.take == 1)
        try await stage.second([true, true, true])
        let running = try #require(c.shootReport?.takes.first)
        #expect(running.cameras.map(\.letter) == ["A", "B", "C"])
        #expect(running.cameras.map(\.name) == ["Camera A", "Camera B", "Camera C"])
        #expect(!running.closed)

        for slot in 0..<3 { stage.host.liveViewStops[slot] = stage.clock.date }
        try await stage.second([false, false, false])
        let take = try #require(c.shootReport?.takes.first)
        #expect(take.closed && take.end != nil)
        #expect(take.cameras.allSatisfy { $0.stretches.map(\.ending) == [.order] })
        #expect(take.incidents.isEmpty)
        #expect(!c.canMark && c.shootLog.take == nil)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theAppIsToldOnlyWhenSomethingHappened() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        #expect(stage.host.logChanges == 1, "the stage opened: an earlier report may go on")
        try await stage.second([true, true, true])
        let started = stage.host.logChanges
        #expect(started > 1)
        for _ in 0..<20 { try await stage.second([true, true, true]) }
        #expect(stage.host.logChanges == started, "twenty quiet seconds are not worth a write")
        #expect(c.mark(from: .phone, at: stage.clock.date))
        #expect(stage.host.logChanges == started + 1)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aMarkIsNotedAndOrdersNothing() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        #expect(!c.mark(from: .phone, at: stage.clock.date), "no take to mark")
        try await stage.second([true, true, true])
        try await stage.second([true, true, true])
        let before = c.recordWatch

        c.presentation.layout = .centerStage
        c.presentation.selected = 1
        #expect(c.mark(from: .phone, at: stage.clock.date))
        try await stage.second([true, true, true])
        #expect(c.mark(from: .wrist, at: stage.clock.date.addingTimeInterval(-0.3)))
        let marks = try #require(c.shootReport?.takes.first?.marks)
        #expect(marks.map(\.origin) == [.phone, .watch])
        #expect(marks[0].largeCamera == "B")
        #expect(c.shootLog.lastMark?.number == 2)
        #expect(c.shootLog.lastMark?.origin == .wrist)

        #expect(c.recordWatch == before, "nobody was told to start or stop")
        #expect(!c.groupRecordingBusy && c.groupRecordingNote == nil)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraThatStopsByItselfIsInTheReport() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        // Seen idle first: a camera already rolling at the first look has a start nobody saw.
        try await stage.second([false, false, false])
        try await stage.second([true, true, true])
        for _ in 0..<3 { try await stage.second([true, false, true]) }
        #expect(c.recordAlerts.map(\.problem) == [.stopped])
        let incidents = try #require(c.shootReport?.takes.first?.incidents)
        #expect(incidents.map(\.kind) == [.stopped])
        #expect(incidents.map(\.letter) == ["B"])
        c.stop()
    }

    @available(macOS 14, *)
    @Test func leavingMidTakeKeepsWhatIsKnownAndTheNextStageGoesOn() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([true, true, true])
        try await stage.second([true, true, true])
        c.stop()
        let saved = try #require(c.shootReport)
        #expect(saved.takes.count == 1 && !saved.takes[0].closed)
        c.stop()
        #expect(c.shootReport == saved, "stopping twice adds nothing")

        // The same cameras, on another stage a moment later.
        let next = TakeStage()
        await next.open()
        for _ in 0..<5 { try await next.second() }
        next.coordinator.resumeShootReport(saved)
        #expect(next.coordinator.shootLog.take == nil, "nobody is known to roll yet")
        try await next.second([true, true, true])
        #expect(next.coordinator.shootReport?.id == saved.id)
        #expect(next.coordinator.shootReport?.takes.count == 1)
        #expect(next.coordinator.shootLog.take == 1)
        next.coordinator.stop()
    }

    @Test func theMarksTimeReadsAsAClock() {
        #expect(ShootReport.length(5) == "0:05")
        #expect(ShootReport.length(761.9) == "12:41")
        #expect(ShootReport.length(4_361) == "1:12:41")
    }
}
