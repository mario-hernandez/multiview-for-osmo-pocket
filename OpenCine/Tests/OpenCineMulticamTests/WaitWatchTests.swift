import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// The guard between takes: a camera that was ready and is lost, or runs low, once each.
@Suite struct WaitWatchTests {
    /// Cameras A and B, one second at a time.
    private struct Stage {
        let a = MonitorEntryID(), b = MonitorEntryID()
        var watch = WaitWatch()
        var now = Date(timeIntervalSince1970: 1_000)
        var spoke: [MonitorEntryID: Date] = [:]

        /// - Parameter answers: whether B answers.
        mutating func run(
            _ seconds: Int, waiting: Bool = true, answers: Bool = true, battery: Int? = 80,
            charging: Bool? = false
        ) {
            for _ in 0..<seconds {
                now += 1
                spoke[a] = now
                if answers { spoke[b] = now }
                let facts = [a, b].map { entry in
                    TakeFacts(
                        entry: entry, letter: "A", name: "Wide", updatedAt: spoke[entry],
                        batteryPercent: entry == b ? battery : 90, charging: charging,
                        recording: !waiting)
                }
                watch.observe(facts, waiting: waiting, at: now)
            }
        }

        var causes: [WaitWatch.Cause] { watch.warnings.map(\.cause) }
    }

    @Test func aReadyCameraThatStopsAnsweringIsSaidOnceInAWait() {
        var stage = Stage()
        stage.run(70)
        let last = stage.now
        stage.run(25, answers: false)
        #expect(stage.causes.isEmpty, "links repair themselves")
        stage.run(8, answers: false)
        #expect(stage.watch.warnings == [.init(entry: stage.b, cause: .quiet, since: last)])
        stage.run(2)
        stage.run(20, answers: false)
        #expect(stage.causes == [.quiet], "one report is not a camera that is back")
        #expect(stage.watch.warnings.first?.since == last)
        stage.run(12)
        #expect(stage.causes.isEmpty, "it is back: the line leaves by itself")
        stage.run(200)
        stage.run(60, answers: false)
        #expect(stage.causes.isEmpty, "once for each camera and wait")

        stage.run(100, waiting: false)
        stage.run(5)
        stage.run(40, answers: false)
        #expect(stage.causes == [.quiet], "another wait")
        stage.watch.acknowledge(stage.b, .quiet)
        #expect(stage.causes.isEmpty)
        stage.run(60, answers: false)
        #expect(stage.causes.isEmpty)
    }

    @Test func aCameraThatWasNeverReadyOrWasLostInTheTakeIsNotSaid() {
        var stage = Stage()
        stage.run(20)
        stage.run(60, answers: false)
        #expect(stage.causes.isEmpty, "it was still being set up")

        var lost = Stage()
        lost.run(100, waiting: false)
        lost.run(20, waiting: false, answers: false)
        lost.run(60, answers: false)
        #expect(lost.causes.isEmpty, "the red alarm has already said it")
    }

    @Test func theTakeEndsTheGuard() {
        var stage = Stage()
        stage.run(70, battery: 25)
        stage.run(40, answers: false, battery: 25)
        #expect(stage.causes == [.quiet, .battery])
        stage.run(1, waiting: false, answers: false, battery: 25)
        #expect(stage.causes.isEmpty, "the take has its own warnings")
    }

    @Test func aCameraTakenOffTheStageIsNotMissed() {
        var stage = Stage()
        stage.run(70)
        stage.run(40, answers: false)
        #expect(stage.causes == [.quiet])
        stage.now += 1
        stage.watch.observe(
            [
                TakeFacts(
                    entry: stage.a, letter: "A", name: "Wide", updatedAt: stage.now,
                    recording: false)
            ], waiting: true, at: stage.now)
        #expect(stage.causes.isEmpty)
    }

    @Test func aPauseOfTheAppIsNotSilence() {
        var stage = Stage()
        stage.run(70)
        stage.now += 600
        stage.run(20, answers: false)
        #expect(stage.causes.isEmpty)
    }

    @Test func aLowBatteryIsSaidOnceUntilItIsCharged() {
        var stage = Stage()
        stage.run(70, battery: 31)
        stage.run(8, battery: 29)
        stage.run(2, battery: 30)
        #expect(stage.causes.isEmpty, "one odd reading")
        stage.run(12, battery: 29)
        #expect(stage.causes == [.battery])
        stage.watch.acknowledge(stage.b, .battery)
        stage.run(60, battery: 27)
        #expect(stage.causes.isEmpty)
        // Ten songs are not ten warnings.
        stage.run(60, waiting: false, battery: 26)
        stage.run(120, battery: 26)
        #expect(stage.causes.isEmpty)
        stage.run(20, battery: 60, charging: true)
        stage.run(20, battery: 29)
        #expect(stage.causes == [.battery])
        stage.run(1, battery: 29, charging: true)
        #expect(stage.causes.isEmpty, "a cable ends it without a tap")
    }

    @Test func chargingOrUnknownOrAlreadyToldInTheTakeItSaysNothing() {
        var charging = Stage()
        charging.run(120, battery: 12, charging: true)
        #expect(charging.causes.isEmpty)
        var unknown = Stage()
        unknown.run(120, battery: nil)
        #expect(unknown.causes.isEmpty)
        var told = Stage()
        told.run(120, waiting: false, battery: 18)
        told.run(120, battery: 17)
        #expect(told.causes.isEmpty, "the take warned at twenty")
        var after = Stage()
        after.run(120, waiting: false, battery: 25)
        after.run(2, battery: 25)
        #expect(after.causes == [.battery], "the take had not said it")
    }
}
