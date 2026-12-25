import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// The take's watch: it speaks when a camera that should be rolling is not, and stays quiet for
/// every stop the operator asked for.
@Suite struct RecordWatchTests {
    let a = MonitorEntryID(), b = MonitorEntryID(), c = MonitorEntryID()
    let start = Date(timeIntervalSince1970: 1_000)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
    private func reading(
        _ entry: MonitorEntryID, _ recording: Bool?, _ seconds: TimeInterval, pending: Bool = false,
        stoppedElsewhere: Bool = false
    ) -> RecordWatch.Reading {
        .init(
            entry: entry, recording: recording, reportedAt: at(seconds), commandPending: pending,
            stoppedElsewhere: stoppedElsewhere)
    }

    @Test func aCameraThatStopsByItselfRaisesItsAlertOnly() {
        var watch = RecordWatch()
        watch.observe([reading(a, true, 0), reading(b, true, 0), reading(c, true, 0)], at: at(0))
        #expect(watch.alerts.isEmpty)
        watch.observe([reading(a, true, 1), reading(b, false, 1), reading(c, true, 1)], at: at(1))
        #expect(watch.alerts.isEmpty, "one report is not enough")
        watch.observe([reading(a, true, 2), reading(b, false, 2), reading(c, true, 2)], at: at(2))
        #expect(watch.alerts == [.init(entry: b, problem: .stopped)])
        watch.observe([reading(a, true, 3), reading(b, true, 3), reading(c, true, 3)], at: at(3))
        #expect(watch.alerts.isEmpty, "rolling again clears it")
    }

    @Test func aSingleOddReportIsNotAStop() {
        var watch = RecordWatch()
        watch.observe([reading(a, true, 0)], at: at(0))
        watch.observe([reading(a, false, 1)], at: at(1))
        watch.observe([reading(a, true, 2)], at: at(2))
        watch.observe([reading(a, false, 3)], at: at(3))
        #expect(watch.alerts.isEmpty)
    }

    @Test func theOperatorsStopIsNeverAnAlert() {
        var watch = RecordWatch()
        watch.observe([reading(a, true, 0)], at: at(0))
        watch.willSend(.stop, to: [a], at: at(1))
        // The camera still reports the take until it has stopped.
        watch.observe([reading(a, true, 1, pending: true)], at: at(1))
        for second in 2...6 { watch.observe([reading(a, false, Double(second))], at: at(Double(second))) }
        #expect(watch.alerts.isEmpty)
        #expect(!watch.isWatching)
    }

    @Test func aStopTheCameraIgnoredIsATakeAgain() {
        var watch = RecordWatch()
        watch.observe([reading(a, true, 0)], at: at(0))
        watch.willSend(.stop, to: [a], at: at(1))
        watch.observe([reading(a, true, 5, pending: true)], at: at(5))
        #expect(!watch.isWatching)
        watch.observe([reading(a, true, 12)], at: at(12))
        #expect(watch.isWatching, "it kept rolling, so it is watched")
    }

    @Test func aStartThatNeverRollsIsReportedAfterItsCommandEnds() {
        var watch = RecordWatch()
        watch.willSend(.start, to: [a, b], at: at(0))
        for second in 1...8 {
            watch.observe(
                [reading(a, true, Double(second)), reading(b, false, Double(second), pending: true)],
                at: at(Double(second)))
        }
        #expect(watch.alerts.isEmpty, "the command is still waiting")
        watch.observe([reading(a, true, 9), reading(b, false, 9)], at: at(9))
        watch.observe([reading(a, true, 10), reading(b, false, 10)], at: at(10))
        #expect(watch.alerts == [.init(entry: b, problem: .notStarted)])
    }

    @Test func silenceIsNotAStop() {
        var watch = RecordWatch()
        watch.observe([reading(a, true, 0)], at: at(0))
        watch.observe([reading(a, true, 0)], at: at(5))
        #expect(watch.alerts.isEmpty)
        watch.observe([reading(a, true, 0)], at: at(7))
        #expect(watch.alerts == [.init(entry: a, problem: .silent)], "it may still be recording")
        watch.observe([reading(a, true, 8)], at: at(8))
        #expect(watch.alerts.isEmpty)
    }

    @Test func aCameraNobodyStartedIsNotWatched() {
        var watch = RecordWatch()
        for second in 0...10 { watch.observe([reading(a, false, Double(second))], at: at(Double(second))) }
        watch.observe([reading(a, false, 0)], at: at(60))
        #expect(watch.alerts.isEmpty)
    }

    @Test func dismissedAlertsReturnOnlyAfterItRollsAgain() {
        var watch = RecordWatch()
        watch.observe([reading(a, true, 0)], at: at(0))
        for second in 1...3 { watch.observe([reading(a, false, Double(second))], at: at(Double(second))) }
        #expect(watch.alerts.count == 1)
        watch.acknowledge(a)
        for second in 4...8 { watch.observe([reading(a, false, Double(second))], at: at(Double(second))) }
        #expect(watch.alerts.isEmpty)
        watch.observe([reading(a, true, 9)], at: at(9))
        for second in 10...12 { watch.observe([reading(a, false, Double(second))], at: at(Double(second))) }
        #expect(watch.alerts == [.init(entry: a, problem: .stopped)])
    }

    @Test func liveViewStopsAndRemovedCamerasAreQuiet() {
        var watch = RecordWatch()
        watch.observe([reading(a, true, 0), reading(b, true, 0)], at: at(0))
        for second in 1...3 {
            watch.observe([reading(a, false, Double(second), stoppedElsewhere: true)], at: at(Double(second)))
        }
        #expect(watch.alerts.isEmpty)
        #expect(!watch.isWatching)
        // A start that never takes is news on any screen.
        watch.willSend(.start, to: [a], at: at(4))
        for second in 5...7 {
            watch.observe([reading(a, false, Double(second), stoppedElsewhere: true)], at: at(Double(second)))
        }
        #expect(watch.alerts == [.init(entry: a, problem: .notStarted)])
    }
}
