import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import Testing

/// What a take left on the cards, and the names its marks take, on a running stage.
@MainActor @Suite struct MultiviewReceiptTests {
    /// Free megabytes of each card.
    @MainActor private final class Cards { var free = [200_000, 200_000, 200_000] }

    /// One second in which the cameras record or not and their cards lose these megabytes.
    @available(macOS 14, *)
    private func second(
        _ stage: TakeStage, _ cards: Cards, _ recording: Bool, _ spent: [Int] = [0, 0, 0]
    ) async throws {
        for slot in 0..<3 {
            cards.free[slot] -= spent[slot]
            stage.host.facts[slot] = TakeFacts(
                entry: stage.entry(slot), letter: ["A", "B", "C"][slot],
                name: "Camera \(["A", "B", "C"][slot])", model: "Osmo Pocket 4 Pro",
                updatedAt: stage.clock.date, mode: .video, resolution: "4K", fps: 25,
                color: "D-Log M", freeBytes: UInt64(cards.free[slot]) * 1_000_000,
                recording: recording)
            if !recording { stage.host.liveViewStops[slot] = stage.clock.date }
        }
        try await stage.second([recording, recording, recording])
    }

    /// A take of 35 seconds, and the seconds that its cards need to settle.
    @available(macOS 14, *)
    private func take(_ stage: TakeStage, _ cards: Cards, _ spent: [Int]) async throws {
        for _ in 0..<35 { try await second(stage, cards, true, spent) }
        #expect(stage.coordinator.receipt.saved == nil, "nothing during a take")
        for _ in 0..<7 { try await second(stage, cards, false) }
    }

    @available(macOS 14, *)
    @Test func aGoodReceiptIsWrittenDownAndLeavesByItself() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        let cards = Cards()
        await stage.open()
        for _ in 0..<3 { try await second(stage, cards, false) }
        try await take(stage, cards, [2_000, 2_000, 1_800])
        #expect(c.receipt.saved?.text == "Saved: A 70 GB · B 70 GB · C 63 GB")
        #expect(c.receipt.short == nil)
        let written = try #require(c.shootReport?.takes.first)
        #expect(written.closed)
        #expect(written.cameras.map(\.savedBytes) == [70_000_000_000, 70_000_000_000, 63_000_000_000])
        let changes = stage.host.logChanges
        for _ in 0..<9 { try await second(stage, cards, false) }
        #expect(c.receipt.saved == nil)
        #expect(stage.host.logChanges == changes, "it is written once")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraThatSavedFarLessStaysUntilItIsTouched() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        let cards = Cards()
        await stage.open()
        for _ in 0..<3 { try await second(stage, cards, false) }
        try await take(stage, cards, [2_000, 2_000, 400])
        #expect(
            c.receipt.short?.text
                == "Take 1: far less saved on C (A 70 GB · B 70 GB · C 14 GB). Look at it before you pack up")
        #expect(c.receipt.saved == nil)
        for _ in 0..<30 { try await second(stage, cards, false) }
        #expect(c.receipt.short != nil)

        // Another take, and a good one: the first is still to be read.
        try await take(stage, cards, [300, 300, 300])
        #expect(c.receipt.short?.take == 1 && c.receipt.saved?.take == 2)
        c.dismissReceipt()
        #expect(c.receipt.short == nil && c.receipt.saved != nil)
        c.stop()
        #expect(c.receipt == MultiviewReceiptState())
    }

    @available(macOS 14, *)
    @Test func camerasThatDoNotSayTheirSpaceHaveNoReceipt() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<3 { try await stage.second([false, false, false]) }
        for _ in 0..<35 { try await stage.second([true, true, true]) }
        for _ in 0..<20 { try await stage.second([false, false, false]) }
        #expect(c.receipt == MultiviewReceiptState())
        #expect(c.shootReport?.takes.first?.cameras.allSatisfy { $0.savedBytes == nil } == true)
        c.stop()
    }

    // MARK: The run sheet

    @available(macOS 14, *)
    @Test func eachMarkTakesTheNextNameAlsoFromTheWrist() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        c.setRunSheet("1. Ana\n2. Luis\n3. Bis\n4. Fin")
        #expect(c.runSheet.names == ["Ana", "Luis", "Bis", "Fin"] && c.runSheet.nextName == "Ana")
        #expect(!c.mark(from: .phone, at: stage.clock.date), "no take to mark")
        #expect(c.runSheet.nextName == "Ana", "and no name spent")

        try await stage.second([true, true, true])
        #expect(c.mark(from: .phone, at: stage.clock.date))
        #expect(c.mark(from: .phone, at: stage.clock.date), "the same press twice")
        #expect(c.shootLog.lastMark?.name == "Ana" && c.runSheet.nextName == "Luis")
        try await stage.second([true, true, true])
        #expect(c.mark(from: .wrist, at: stage.clock.date))
        #expect(c.shootLog.lastMark?.name == "Luis")

        // Skipped, and one too many taken back.
        c.moveRunSheet(by: 1)
        #expect(c.runSheet.nextName == "Fin")
        c.moveRunSheet(by: 5)
        #expect(c.runSheet.next == 4 && c.runSheet.nextName == nil)
        c.moveRunSheet(by: -1)
        try await stage.second([true, true, true])
        #expect(c.mark(from: .phone, at: stage.clock.date))
        try await stage.second([true, true, true])
        #expect(c.mark(from: .phone, at: stage.clock.date), "past the last name marks go on")
        #expect(c.shootReport?.takes.first?.marks.map(\.note) == ["Ana", "Luis", "Fin", ""])
        #expect(c.shootLog.lastMark?.number == 4)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theSheetIsThereWhenTheAppOpensAgain() async throws {
        let stage = TakeStage()
        await stage.open()
        try await stage.second([true, true, true])
        stage.coordinator.setRunSheet("Ana\nLuis\nBis")
        #expect(stage.coordinator.mark(from: .phone, at: stage.clock.date))
        stage.coordinator.stop()

        let next = TakeStage()
        next.host.kept = stage.host.kept
        await next.open()
        try await next.second([false, false, false])
        #expect(next.coordinator.runSheet.names == ["Ana", "Luis", "Bis"])
        #expect(next.coordinator.runSheet.nextName == "Luis")
        next.coordinator.setRunSheet("")
        #expect(next.coordinator.runSheet == MultiviewRunSheetState())
        #expect(next.host.kept[.runSheet] == nil)
        next.coordinator.stop()
    }
}
