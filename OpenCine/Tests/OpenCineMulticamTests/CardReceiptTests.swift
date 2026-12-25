import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// What each card took in a take: said once, after the stop, and never guessed.
@Suite struct CardReceiptTests {
    private static let gigabyte: UInt64 = 1_000_000_000

    @Test func theReceiptComesOnceAfterTheStopWhenTheNumberHasSettled() throws {
        let cards = Cards()
        cards.seconds(3)
        cards.take = 1
        for _ in 0..<60 {
            cards.roll([true, true, true], [100, 100, 100])
            #expect(cards.told.isEmpty, "nothing during a take")
        }
        cards.take = nil
        // The last megabytes arrive after the stop.
        cards.roll([false, false, false], [0, 0, 100])
        #expect(cards.told.isEmpty)
        cards.seconds(20)

        let receipt = try #require(cards.told.first)
        #expect(cards.told.count == 1, "once")
        #expect(receipt.take == 1 && !receipt.isShort)
        #expect(receipt.lines.map(\.letter) == ["A", "B", "C"])
        #expect(receipt.lines.map(\.bytes) == [6_000_000_000, 6_000_000_000, 6_100_000_000])
        #expect(cards.toldAt == [cards.stoppedAt + 5])
    }

    @Test func aCameraThatSavedFarLessIsShortOnlyAgainstOnesSetTheSameWay() throws {
        for (fps, short) in [(25, [false, true, false]), (50, [false, false, false])] {
            let cards = Cards()
            cards.fps[1] = fps
            cards.seconds(3)
            cards.take = 1
            for _ in 0..<60 { cards.roll([true, true, true], [100, 10, 96]) }
            cards.end()
            let receipt = try #require(cards.told.first)
            #expect(receipt.lines.map(\.short) == short, "B at \(fps) fps")
            #expect(receipt.lines[1].bytes == 600_000_000)
        }
    }

    @Test func aCameraThatRecordedLessTimeIsNotShort() throws {
        let cards = Cards()
        cards.seconds(3)
        cards.take = 1
        for _ in 0..<40 { cards.roll([true, true, true], [100, 100, 100]) }
        for _ in 0..<160 { cards.roll([true, false, true], [100, 0, 100]) }
        #expect(cards.told.isEmpty, "the take still runs")
        cards.end()
        let receipt = try #require(cards.told.first)
        #expect(receipt.lines.map(\.bytes) == [20_000_000_000, 4_000_000_000, 20_000_000_000])
        #expect(!receipt.isShort)
    }

    @Test func aNumberThatNeverMovesIsShortAmongOthersAndUnknownAlone() throws {
        let cards = Cards()
        cards.seconds(3)
        cards.take = 1
        for _ in 0..<60 { cards.roll([true, true, true], [100, 0, 100]) }
        cards.end()
        let receipt = try #require(cards.told.first)
        #expect(receipt.lines[1].bytes == 0 && receipt.lines[1].short)

        let alone = Cards(count: 1)
        alone.seconds(3)
        alone.take = 1
        for _ in 0..<60 { alone.roll([true], [0]) }
        alone.end()
        #expect(alone.told.isEmpty, "nothing is known: nothing is said")
    }

    @Test func anotherCardOrMemoryIsNotWhatTheTakeWeighed() throws {
        for jump in [-60_000, 60_000] {
            let cards = Cards()
            cards.seconds(3)
            cards.take = 1
            for second in 0..<60 {
                cards.roll([true, true, true], [100, second == 30 ? jump : 100, 100])
            }
            cards.end()
            let receipt = try #require(cards.told.first)
            #expect(receipt.lines.map { $0.bytes == nil } == [false, true, false])
            #expect(!receipt.isShort)
        }
    }

    @Test func anotherCardInTheBreakDoesNotTouchTheReceiptAlreadyGiven() {
        // One with 50 GB less room, and one with 50 GB more.
        for lost in [50_000, -50_000] {
            let cards = Cards()
            cards.seconds(3)
            cards.take = 1
            for _ in 0..<60 { cards.roll([true, true, true], [100, 100, 100]) }
            cards.end()
            #expect(cards.told.count == 1)
            cards.seconds(240)
            cards.roll([false, false, false], [lost, 0, 0])
            cards.seconds(60)
            #expect(cards.told.count == 1, "the take weighed what it weighed")
        }
    }

    @Test func aCardChangedBetweenTwoStretchesOfATakeLeavesItUnknown() throws {
        let cards = Cards()
        cards.seconds(3)
        cards.take = 1
        for _ in 0..<40 { cards.roll([true, true, true], [100, 100, 100]) }
        for _ in 0..<240 { cards.roll([true, false, true], [100, 0, 100]) }
        cards.roll([true, false, true], [100, 50_000, 100])
        for _ in 0..<5 { cards.roll([true, false, true], [100, 0, 100]) }
        for _ in 0..<40 { cards.roll([true, true, true], [100, 100, 100]) }
        cards.end()
        #expect(try #require(cards.told.first).lines.map { $0.bytes == nil } == [false, true, false])
    }

    @Test func aCameraFoundRollingHasNoStartToCountFrom() throws {
        let cards = Cards()
        cards.quiet = [2]
        cards.seconds(3)
        cards.quiet = []
        cards.take = 1
        for _ in 0..<60 { cards.roll([true, true, true], [100, 100, 100]) }
        cards.end()
        #expect(try #require(cards.told.first).lines[2].bytes == nil)
    }

    @Test func aTakeThatFollowsAtOnceLeavesBothUnknown() throws {
        let cards = Cards()
        cards.seconds(3)
        cards.take = 1
        for _ in 0..<60 { cards.roll([true, true, true], [100, 100, 100]) }
        cards.take = nil
        cards.seconds(2)
        cards.take = 2
        for _ in 0..<60 { cards.roll([true, true, true], [100, 100, 100]) }
        cards.end()
        #expect(cards.told.isEmpty, "the first had not settled, and the second began on its number")

        cards.seconds(5)
        cards.take = 3
        for _ in 0..<60 { cards.roll([true, true, true], [100, 100, 100]) }
        cards.end()
        #expect(cards.told.map(\.take) == [3])
    }

    @Test func aCameraLostWhileItRecordedIsWaitedForAndThenSaidNotToBeKnown() throws {
        let cards = Cards()
        cards.seconds(3)
        cards.take = 1
        for _ in 0..<60 { cards.roll([true, true, true], [100, 100, 100]) }
        cards.quiet = [2]
        // The take waits for it: it may still be recording.
        for _ in 0..<20 { cards.roll([false, false, true], [0, 0, 100]) }
        #expect(cards.told.isEmpty)
        for _ in 0..<20 { cards.roll([false, false, true], [0, 0, 100]) }
        #expect(cards.told.map { $0.lines.map { $0.bytes != nil } } == [[true, true, false]])

        // It comes back, still recording, and stops: now it is known.
        cards.quiet = []
        for _ in 0..<5 { cards.roll([false, false, true], [0, 0, 100]) }
        cards.end()
        #expect(cards.told.count == 2)
        #expect(cards.told.last?.lines[2].bytes == 10_500_000_000)
    }

    @Test func twoStretchesOfOneTakeAreOneFigure() throws {
        let cards = Cards()
        cards.seconds(3)
        cards.take = 1
        for _ in 0..<40 { cards.roll([true, true, true], [100, 100, 100]) }
        for _ in 0..<3 { cards.roll([true, false, true], [100, 0, 100]) }
        for _ in 0..<40 { cards.roll([true, true, true], [100, 100, 100]) }
        cards.end()
        #expect(cards.told.first?.lines[1].bytes == 8_000_000_000)
    }
}

/// Made-up cameras that lose megabytes of free space each second, on a manual clock.
private final class Cards {
    let entries: [MonitorEntryID]
    var fps: [Int]
    var take: Int?
    /// Cameras that say nothing now, although they go on.
    var quiet: Set<Int> = []
    private(set) var told: [CardReceipt] = []
    private(set) var toldAt: [Int] = []
    private(set) var stoppedAt = 0
    private var witness = CardWitness()
    private var free: [Int]
    private var spoke: [Date?]
    private var recording: [Bool]
    private var now = 0

    init(count: Int = 3) {
        entries = (0..<count).map { _ in MonitorEntryID() }
        fps = Array(repeating: 25, count: count)
        free = Array(repeating: 200_000, count: count)
        spoke = Array(repeating: nil, count: count)
        recording = Array(repeating: false, count: count)
    }

    private func at(_ second: Int) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + Double(second))
    }

    /// One second in which each camera records or not and its card loses these megabytes.
    func roll(_ states: [Bool], _ spent: [Int]) {
        now += 1
        for index in entries.indices {
            free[index] -= spent[index]
            guard !quiet.contains(index) else { continue }
            if recording[index], !states[index] { stoppedAt = now }
            recording[index] = states[index]
            spoke[index] = at(now)
        }
        let facts = entries.indices.map { index in
            TakeFacts(
                entry: entries[index], letter: ["A", "B", "C"][index],
                name: "Camera \(["A", "B", "C"][index])", model: "Osmo Pocket 4 Pro",
                updatedAt: spoke[index], mode: .video, resolution: "4K", fps: fps[index],
                color: "D-Log M", freeBytes: UInt64(free[index]) * 1_000_000,
                recording: recording[index])
        }
        if let receipt = witness.observe(facts, take: take, at: at(now)) {
            told.append(receipt)
            toldAt.append(now)
        }
    }

    /// Nobody records.
    func seconds(_ count: Int) {
        for _ in 0..<count { roll(entries.map { _ in false }, entries.map { _ in 0 }) }
    }

    /// Everybody stops, and the take closes.
    func end() {
        take = nil
        seconds(20)
    }
}
