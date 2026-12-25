import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// The waits between looks for a lost camera, on a clock the test moves.
@Suite struct PatientRetryTests {
    private func at(_ seconds: Int) -> MonotonicInstant { MonotonicInstant(.seconds(seconds)) }

    @Test func theWaitsGrowToAMinuteAndStayThere() {
        var retry = PatientRetry(lostAt: at(0))
        var looks: [Int] = []
        for second in 0...320 where retry.isDue(at: at(second)) {
            looks.append(second)
            retry.missed(at: at(second))
        }
        #expect(looks == [10, 30, 70, 130, 190, 250, 310], "10, 20, 40, then every 60 s")
        #expect(retry.misses == looks.count)
    }

    @Test func aLookCountsFromItsEnd() {
        var retry = PatientRetry(lostAt: at(0))
        #expect(!retry.isDue(at: at(9)))
        #expect(retry.wait(at: at(4)) == .seconds(6))
        #expect(retry.isDue(at: at(10)))
        retry.missed(at: at(25))  // the look itself took 15 s
        #expect(retry.wait(at: at(25)) == .seconds(20))
        #expect(retry.wait(at: at(60)) == .zero)
    }

    @Test func theNetworksReturnLooksAtOnceAndStartsTheWaitsOver() {
        var retry = PatientRetry(lostAt: at(0))
        for second in [10, 30, 70, 130] { retry.missed(at: at(second)) }
        #expect(!retry.isDue(at: at(140)))
        retry.networkReturned(at: at(140))
        #expect(retry.isDue(at: at(140)))
        retry.missed(at: at(141))
        #expect(retry.wait(at: at(141)) == .seconds(10), "the camera comes back a little later")
        retry.missed(at: at(151))
        #expect(retry.wait(at: at(151)) == .seconds(20))
    }

    @Test func oneLookInThreeSearchesTheWholeNetwork() {
        var retry = PatientRetry(lostAt: at(0))
        var searches: [Bool] = []
        for look in 1...6 {
            searches.append(retry.searchesNetwork)
            retry.missed(at: at(look * 100))
        }
        #expect(searches == [false, false, true, false, false, true])
    }
}

/// The retries' own memory of the take: what a dismissed alert must not erase.
@Suite struct TakeRecallTests {
    let a = MonitorEntryID(), b = MonitorEntryID(), c = MonitorEntryID()
    let start = Date(timeIntervalSince1970: 1_000)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
    private func reading(_ entry: MonitorEntryID, _ recording: Bool?, _ seconds: TimeInterval)
        -> RecordWatch.Reading
    {
        .init(entry: entry, recording: recording, reportedAt: at(seconds))
    }

    @Test func aStageThatNeverRecordedMattersNot() {
        var take = TakeRecall()
        take.observe([reading(a, false, 0), reading(b, nil, 0)], at: at(0))
        #expect(!take.isRunning)
        #expect(!take.matters(at: at(0)))
        take.observe([reading(a, false, 0), reading(b, nil, 0)], at: at(60))
        #expect(!take.matters(at: at(60)), "silence without a take is only silence")
    }

    @Test func theTakeGoesOnWhileEveryCameraIsSilent() {
        var take = TakeRecall()
        take.observe([reading(a, true, 0), reading(b, true, 0)], at: at(0))
        for second in stride(from: 1.0, through: 3_600, by: 60) {
            take.observe([reading(a, true, 0), reading(b, true, 0)], at: at(second))
        }
        #expect(take.isRunning, "nobody said that it ended")
        #expect(take.mayBeRecording(a, at: at(3_600)))
    }

    @Test func aCameraLostDuringTheTakeMattersTenMinutesAfterTheOthersStop() {
        var take = TakeRecall()
        take.observe([reading(a, true, 0), reading(c, true, 0)], at: at(0))
        take.observe([reading(a, true, 100), reading(c, true, 0)], at: at(100))
        #expect(take.isRunning)
        take.observe([reading(a, false, 101), reading(c, true, 0)], at: at(101))
        #expect(!take.isRunning, "the cameras that answer have stopped")
        #expect(take.matters(at: at(101)))
        #expect(take.mayBeRecording(c, at: at(699)))
        #expect(!take.mayBeRecording(a, at: at(101)), "it said that it stopped")
        #expect(!take.matters(at: at(701)))
        #expect(!take.mayBeRecording(c, at: at(701)))
        #expect(take.lastHeardRecording(c), "nobody has heard that it stopped")
        #expect(!take.lastHeardRecording(a))
    }

    @Test func aStartNobodyConfirmedStillCounts() {
        var take = TakeRecall()
        take.observe([reading(a, false, 0), reading(b, false, 0)], at: at(0))
        // Ordered to start and silent since: its last word is that it was idle.
        take.observe([reading(a, false, 9), reading(b, false, 0)], unanswered: [b], at: at(9))
        #expect(take.isRunning)
        #expect(take.mayBeRecording(b, at: at(9)))
        // The operator dismisses its alert.
        take.observe([reading(a, false, 10), reading(b, false, 0)], at: at(10))
        #expect(take.mayBeRecording(b, at: at(10)), "a press on the phone stops no camera")
    }

    @Test func aCameraThatSaidItWasIdleIsNotOneThatNeverSpoke() {
        var take = TakeRecall()
        take.observe([reading(a, false, 0), reading(b, nil, 0), reading(c, true, 0)], at: at(0))
        #expect(take.lastHeardIdle(a))
        #expect(!take.lastHeardIdle(b), "nobody knows about it")
        #expect(!take.lastHeardIdle(c))
        take.observe([reading(a, false, 0), reading(b, nil, 0), reading(c, true, 60)], at: at(60))
        #expect(take.lastHeardIdle(a), "switched off, its last word stands")
        // Asked to start and silent since, it may be recording.
        take.observe(
            [reading(a, false, 0), reading(b, nil, 0), reading(c, false, 70)], unanswered: [a],
            at: at(70))
        #expect(!take.lastHeardIdle(a))
        #expect(take.lastHeardIdle(c))
        take.forget(c)
        #expect(!take.lastHeardIdle(c), "whoever takes its place starts clean")
    }

    @Test func aRemovedCameraIsForgotten() {
        var take = TakeRecall()
        take.observe([reading(a, false, 0), reading(b, true, 0)], at: at(0))
        take.forget(b)
        #expect(!take.mayBeRecording(b, at: at(0)))
        take.observe([reading(a, false, 1), reading(b, true, 1)], at: at(1))
        take.observe([reading(a, false, 2)], at: at(2))
        #expect(!take.isRunning)
        #expect(!take.mayBeRecording(b, at: at(2)), "it is not on the stage any more")
    }
}
