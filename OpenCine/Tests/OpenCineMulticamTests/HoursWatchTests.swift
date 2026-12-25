import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// The hour, during a take: said once per camera, late enough to matter, and never by an estimate
/// that comes and goes.
@Suite struct HoursWatchTests {
    let a = MonitorEntryID(), b = MonitorEntryID()
    let start = Date(timeIntervalSince1970: 1_200_000)

    private func at(_ second: Int) -> Date { start.addingTimeInterval(TimeInterval(second)) }

    private func camera(_ entry: MonitorEntryID, _ second: Int, heardAt: Int? = nil) -> TakeFacts {
        TakeFacts(
            entry: entry, letter: "A", name: "Wide", updatedAt: at(heardAt ?? second),
            recording: true)
    }

    private func short(
        _ entry: MonitorEntryID, _ limit: HoursWatch.Limit = .card, until second: Int = 3_000
    ) -> HoursWatch.Short { .init(entry: entry, limit: limit, until: at(second)) }

    /// Runs these seconds of a take that began at zero.
    private func run(
        _ watch: inout HoursWatch, _ seconds: Range<Int>, _ short: (Int) -> [HoursWatch.Short],
        forecast: [TakeForecast.Warning] = [], heardAt: Int? = nil
    ) {
        for second in seconds {
            watch.observe(
                short(second), facts: [camera(a, second, heardAt: heardAt), camera(b, second)],
                taken: TimeInterval(second), forecast: forecast, at: at(second))
        }
    }

    @Test func aSongEndsBeforeItIsSaidAndALongTakeHearsItOnce() {
        var watch = HoursWatch()
        run(&watch, 0..<300) { _ in [short(a)] }
        #expect(watch.warnings.isEmpty, "the question before the take has just said it")
        run(&watch, 300..<301) { _ in [short(a)] }
        #expect(watch.warnings == [short(a)])
        watch.acknowledge(a)
        #expect(watch.warnings.isEmpty, "at the tap, not at the next second")
        run(&watch, 301..<900) { _ in [short(a)] }
        #expect(watch.warnings.isEmpty)
        run(&watch, 900..<920) { _ in [short(a), short(b, .battery)] }
        #expect(watch.warnings.map(\.entry) == [b], "the other camera has its own")
    }

    @Test func anEstimateThatComesAndGoesIsNotSaid() {
        var watch = HoursWatch()
        for second in 300..<900 {
            run(&watch, second..<second + 1) { $0 % 10 < 8 ? [short(a)] : [] }
            #expect(watch.warnings.isEmpty)
        }
    }

    @Test func theHourOnlyGetsEarlierAndGoesInStepsOfFiveMinutes() {
        var watch = HoursWatch()
        run(&watch, 300..<320) { _ in [short(a, until: 3_299)] }
        #expect(watch.warnings.map(\.until) == [at(3_000)])
        run(&watch, 320..<340) { _ in [short(a, until: 3_900)] }
        #expect(watch.warnings.map(\.until) == [at(3_000)])
        run(&watch, 340..<341) { _ in [short(a, until: 2_990)] }
        #expect(watch.warnings.map(\.until) == [at(2_700)])
        run(&watch, 341..<342) { _ in [short(a, .battery, until: 2_990)] }
        #expect(watch.warnings.map(\.limit) == [.battery])
    }

    @Test func aCableEndsItAndItDoesNotComeBack() {
        var watch = HoursWatch()
        run(&watch, 300..<320) { _ in [short(a, .battery)] }
        #expect(watch.warnings.count == 1)
        run(&watch, 320..<345) { _ in [] }
        #expect(watch.warnings.count == 1, "it may be the estimate breathing")
        run(&watch, 345..<352) { _ in [] }
        #expect(watch.warnings.isEmpty)
        run(&watch, 352..<600) { _ in [short(a, .battery)] }
        #expect(watch.warnings.isEmpty, "once for each camera and take")
    }

    @Test func aCameraThatGoesQuietKeepsWhatWasSaidOfIt() {
        var watch = HoursWatch()
        run(&watch, 300..<320) { _ in [short(a)] }
        run(&watch, 330..<600, { _ in [] }, heardAt: 319)
        #expect(watch.warnings.map(\.entry) == [a])
    }

    @Test func theMinutesLeftSayMoreThanTheHour() {
        let ten = TakeForecast.Warning(entry: a, cause: .card, level: 10)
        var watch = HoursWatch()
        run(&watch, 300..<320) { _ in [short(a)] }
        run(&watch, 320..<321, { _ in [short(a)] }, forecast: [ten])
        #expect(watch.warnings.isEmpty)
        run(&watch, 321..<600) { _ in [short(a)] }
        #expect(watch.warnings.isEmpty, "also once that one has been dismissed")
        // Another thing that runs out is another matter.
        var other = HoursWatch()
        run(&other, 300..<320, { _ in [short(a, .battery)] }, forecast: [ten])
        #expect(other.warnings.map(\.limit) == [.battery])
    }
}
