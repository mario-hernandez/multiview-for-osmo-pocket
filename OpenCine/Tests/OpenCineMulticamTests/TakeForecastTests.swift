import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// Card and battery during a take: each step speaks once, in time, and only on what is known.
@Suite struct TakeForecastTests {
    let a = MonitorEntryID(), b = MonitorEntryID(), c = MonitorEntryID()
    let start = Date(timeIntervalSince1970: 1_000)

    private func at(_ seconds: Int) -> Date { start.addingTimeInterval(TimeInterval(seconds)) }

    /// A camera's word at `second`; `heardAt` when it last spoke, that same second by default.
    private func camera(
        _ entry: MonitorEntryID, _ second: Int, recording: Bool? = true, card: Int? = nil,
        free: UInt64? = nil, battery: Int? = nil, charging: Bool? = nil, heardAt: Int? = nil
    ) -> TakeFacts {
        TakeFacts(
            entry: entry, letter: "A", name: "Wide", updatedAt: at(heardAt ?? second),
            batteryPercent: battery, charging: charging, cardSeconds: card, freeBytes: free,
            recording: recording)
    }

    /// Every warning that appears, in order: a second look at the same one does not count.
    private func warnings(
        over seconds: Range<Int>, _ facts: (Int) -> [TakeFacts]
    ) -> [TakeForecast.Warning] {
        var forecast = TakeForecast()
        var raised: [TakeForecast.Warning] = []
        var before: [TakeForecast.Warning] = []
        for second in seconds {
            forecast.observe(facts(second), at: at(second))
            raised += forecast.warnings.filter { !before.contains($0) }
            before = forecast.warnings
        }
        return raised
    }

    @Test func aNinetyMinuteTakeWarnsTwiceOfItsCardAndThreeTimesOfItsBattery() {
        let raised = warnings(over: 0..<5_400) { second in
            [
                camera(a, second, card: 5_500 - second, battery: 100 - second / 55),
                camera(b, second, card: 20_000 - second, battery: 90),
            ]
        }
        #expect(raised.filter { $0.cause == .card }.map(\.level) == [10, 3])
        #expect(raised.filter { $0.cause == .battery }.map(\.level) == [20, 10, 5])
        #expect(raised.allSatisfy { $0.entry == a && !$0.estimated }, "the other camera has plenty")
    }

    @Test func theWarningComesAtItsStepAndTheTighterOneTakesItsPlace() {
        var forecast = TakeForecast()
        func run(_ seconds: ClosedRange<Int>) {
            for second in seconds {
                forecast.observe([camera(a, second, card: 611 - second)], at: at(second))
            }
        }
        run(0...10)
        #expect(forecast.warnings.isEmpty, "601 seconds left")
        run(11...12)
        #expect(forecast.warnings == [.init(entry: a, cause: .card, level: 10)])
        run(13...432)
        #expect(forecast.warnings == [.init(entry: a, cause: .card, level: 3)])
    }

    @Test func minutesAndPercentsThatWobbleSpeakOnce() {
        let raised = warnings(over: 0..<600) { second in
            // Around ten minutes and around twenty percent, up and down in blocks of ten seconds.
            let low = (second / 10) % 2 == 1
            return [camera(a, second, card: low ? 580 : 640, battery: low ? 20 : 22)]
        }
        #expect(raised.count == 2)
        #expect(Set(raised.map(\.cause)) == [.card, .battery])
    }

    @Test func oneOddReadingRaisesNothingAndClearsNothing() {
        var forecast = TakeForecast()
        forecast.observe([camera(a, 0, card: 5_000, battery: 80)], at: at(0))
        forecast.observe([camera(a, 1, card: 20, battery: 1)], at: at(1))
        forecast.observe([camera(a, 2, card: 4_998, battery: 80)], at: at(2))
        #expect(forecast.warnings.isEmpty)
        for second in 3...5 { forecast.observe([camera(a, second, battery: 9)], at: at(second)) }
        forecast.observe([camera(a, 6, battery: 80)], at: at(6))
        forecast.observe([camera(a, 7, battery: 9)], at: at(7))
        #expect(forecast.warnings.map(\.level) == [10])
    }

    @Test func aTakeThatStartsLowGoesStraightToItsStep() {
        let raised = warnings(over: 0..<30) { second in [camera(a, second, card: 170, battery: 8)] }
        #expect(raised.map(\.level) == [3, 10], "one warning each, never the looser ones first")
    }

    @Test func aDismissedWarningIsQuietUntilItsNextStep() {
        var forecast = TakeForecast()
        for second in 0...3 { forecast.observe([camera(a, second, battery: 19)], at: at(second)) }
        #expect(forecast.warnings.map(\.level) == [20])
        forecast.acknowledge(a, .card)
        #expect(forecast.warnings.count == 1, "that is another cause")
        forecast.acknowledge(a, .battery)
        #expect(forecast.warnings.isEmpty)
        for second in 4...60 {
            let battery = second % 2 == 0 ? 21 : 18
            forecast.observe([camera(a, second, battery: battery)], at: at(second))
        }
        #expect(forecast.warnings.isEmpty)
        for second in 61...63 { forecast.observe([camera(a, second, battery: 10)], at: at(second)) }
        #expect(forecast.warnings.map(\.level) == [10])
    }

    @Test func aDismissedStepThatLoosensStaysQuiet() {
        var forecast = TakeForecast()
        func run(_ seconds: ClosedRange<Int>, card: Int) {
            for second in seconds {
                forecast.observe([camera(a, second, card: card - second)], at: at(second))
            }
        }
        run(0...3, card: 170)
        #expect(forecast.warnings.map(\.level) == [3])
        forecast.acknowledge(a, .card)
        // The camera counts again and now gives nine minutes: the operator already knew of three.
        run(4...10, card: 560)
        #expect(forecast.warnings.isEmpty)
        run(11...13, card: 170)
        #expect(forecast.warnings.map(\.level) == [3])
    }

    @Test func aCameraThatChargesIsQuietAndALooseCableDoesNotBlink() {
        var forecast = TakeForecast()
        for second in 0...20 {
            forecast.observe([camera(a, second, battery: 15, charging: true)], at: at(second))
        }
        #expect(forecast.warnings.isEmpty)
        for second in 21...29 {
            forecast.observe([camera(a, second, battery: 15, charging: false)], at: at(second))
            #expect(forecast.warnings.isEmpty, "just unplugged")
        }
        for second in 30...32 {
            forecast.observe([camera(a, second, battery: 15, charging: false)], at: at(second))
        }
        #expect(forecast.warnings.map(\.level) == [20])
        forecast.observe([camera(a, 33, battery: 15, charging: true)], at: at(33))
        #expect(forecast.warnings.isEmpty, "plugged in: nothing to say")
    }

    @Test func aBatteryThatFallsWhilePluggedInIsWarnedAboutAllTheSame() {
        // A port that gives less than the camera spends: from 25 to 4 percent, a point a minute.
        let raised = warnings(over: 0..<1_320) { second in
            [
                camera(a, second, battery: 25 - second / 60, charging: true),
                camera(b, second, battery: 15 + second / 60, charging: true),
            ]
        }
        #expect(raised.map(\.level) == [20, 10, 5])
        #expect(raised.allSatisfy { $0.entry == a }, "the other one's charger is enough")
    }

    @Test func aBetterChargerQuietsTheWarningAndAnOddReadingRaisesNone() {
        var forecast = TakeForecast()
        func run(_ seconds: ClosedRange<Int>, battery: Int) {
            for second in seconds {
                forecast.observe(
                    [camera(a, second, battery: battery, charging: true)], at: at(second))
            }
        }
        run(0...10, battery: 15)
        run(11...11, battery: 90)
        run(12...20, battery: 15)
        #expect(forecast.warnings.isEmpty)
        run(21...30, battery: 14)
        run(31...40, battery: 15)
        #expect(forecast.warnings.isEmpty, "a value that wobbles does not fall")
        run(41...50, battery: 12)
        #expect(forecast.warnings.map(\.level) == [20])
        run(51...60, battery: 13)
        #expect(forecast.warnings.map(\.level) == [20], "nor does it stop falling for one point")
        run(61...70, battery: 16)
        #expect(forecast.warnings.isEmpty, "now it climbs")
    }

    @Test func aBatteryThatChargedAndFallsAgainIsNews() {
        let raised = warnings(over: 0..<900) { second in
            switch second {
            case ..<100: [camera(a, second, battery: 18)]
            case ..<400: [camera(a, second, battery: 8 + second / 10, charging: true)]
            default: [camera(a, second, battery: max(15, 87 - second / 10), charging: false)]
            }
        }
        #expect(raised.map(\.level) == [20, 20])
    }

    @Test func aCameraThatGoesQuietKeepsWhatWasKnown() {
        var forecast = TakeForecast()
        for second in 0...3 {
            forecast.observe([camera(a, second, card: 150, battery: 4)], at: at(second))
        }
        let known = forecast.warnings
        #expect(known.count == 2)
        for second in 4...300 {
            forecast.observe([camera(a, second, card: 150, battery: 4, heardAt: 3)], at: at(second))
        }
        #expect(forecast.warnings == known)
        // Nor does its silence raise anything.
        var other = TakeForecast()
        other.observe([camera(b, 0, card: 620, battery: 21)], at: at(0))
        for second in 1...300 {
            other.observe([camera(b, second, card: 1, battery: 1, heardAt: -10)], at: at(second))
        }
        #expect(other.warnings.isEmpty)
    }

    @Test func aCameraThatIsNotRecordingIsNotWarnedAbout() {
        let raised = warnings(over: 0..<60) { second in
            [camera(a, second, recording: false, card: 60, battery: 3),
             camera(b, second, recording: nil, card: 60, battery: 3)]
        }
        #expect(raised.isEmpty, "before a take, that is for the ready check")
    }

    @Test func warningsEndWithTheTakeAndTheNextOneSaysThemAgain() {
        var forecast = TakeForecast()
        for second in 0...3 { forecast.observe([camera(a, second, battery: 15)], at: at(second)) }
        forecast.acknowledge(a, .battery)
        // One odd idle report ends nothing: the dismissed warning stays dismissed.
        forecast.observe([camera(a, 4, recording: false, battery: 15)], at: at(4))
        for second in 5...8 { forecast.observe([camera(a, second, battery: 15)], at: at(second)) }
        #expect(forecast.warnings.isEmpty)
        for second in 9...13 {
            forecast.observe([camera(a, second, recording: false, battery: 15)], at: at(second))
        }
        #expect(forecast.warnings.isEmpty)
        for second in 14...16 { forecast.observe([camera(a, second, battery: 15)], at: at(second)) }
        #expect(forecast.warnings.map(\.level) == [20])
    }

    @Test func aCameraThatStoppedByItselfKeepsItsWarningWhileItIsNews() {
        var forecast = TakeForecast()
        for second in 0...3 {
            forecast.observe([camera(a, second, card: 60), camera(b, second)], at: at(second))
        }
        for second in 4...30 {
            forecast.observe(
                [camera(a, second, recording: false), camera(b, second)],
                keeping: second < 5 ? [] : [a], at: at(second))
            #expect(forecast.warnings == [.init(entry: a, cause: .card, level: 3)])
        }
        for second in 31...34 {
            forecast.observe(
                [camera(a, second, recording: false), camera(b, second)], at: at(second))
        }
        #expect(forecast.warnings.isEmpty)
    }

    @Test func aRemovedCameraTakesItsWarningsWithIt() {
        var forecast = TakeForecast()
        for second in 0...3 {
            forecast.observe(
                [camera(a, second, battery: 3), camera(b, second, battery: 9)], at: at(second))
        }
        #expect(forecast.warnings.map(\.entry) == [a, b])
        forecast.observe([camera(b, 4, battery: 9), camera(c, 4)], at: at(4))
        #expect(forecast.warnings.map(\.entry) == [b])
    }

    // MARK: Without the camera's own count

    @Test func aCountThatStopsComingIsCarriedOnAndMarked() {
        let raised = warnings(over: 0..<200) { second in
            [camera(a, second, card: second < 60 ? 700 - second : nil)]
        }
        #expect(raised == [.init(entry: a, cause: .card, level: 10, estimated: true)])
    }

    @Test func aCountThatNeverMovesIsNotBelievedForLong() {
        let raised = warnings(over: 0..<700) { second in [camera(a, second, card: 700)] }
        #expect(raised.map(\.level) == [10, 3])
        #expect(raised.allSatisfy { $0.estimated })
    }

    @Test func freeSpaceThatFallsAtASteadyPaceGivesTheMinutes() throws {
        // 15 MB a second and ten minutes and a half of it left.
        var forecast = TakeForecast()
        var first: Int?
        for second in 0..<200 {
            let free = UInt64(15_000_000 * (690 - second))
            forecast.observe([camera(a, second, free: free)], at: at(second))
            if first == nil, !forecast.warnings.isEmpty { first = second }
        }
        #expect(forecast.warnings == [.init(entry: a, cause: .card, level: 10, estimated: true)])
        let second = try #require(first)
        #expect((85...100).contains(second), "ten minutes are left at 90")
    }

    @Test func freeSpaceThatFallsInLargeStepsGivesTheSameMinutes() throws {
        var forecast = TakeForecast()
        var first: Int?
        for second in 0..<400 {
            // The camera only reports it every forty seconds.
            let free = UInt64(15_000_000 * (900 - second / 40 * 40))
            forecast.observe([camera(a, second, free: free)], at: at(second))
            if first == nil, !forecast.warnings.isEmpty { first = second }
        }
        let second = try #require(first)
        #expect((290...345).contains(second), "ten minutes are left at 300")
    }

    @Test func freeSpaceThatStaysPutOrGrowsSaysNothing() {
        let still = warnings(over: 0..<3_600) { [camera(a, $0, free: 2_000_000_000)] }
        #expect(still.isEmpty, "it never moved")
        let stuck = warnings(over: 0..<3_600) { second in
            // It fell for a while with forty minutes left, and never again.
            [camera(a, second, free: UInt64(15_000_000 * (2_500 - min(second, 100))))]
        }
        #expect(stuck.isEmpty, "a figure that stops moving does not run out by itself")
        let swapped = warnings(over: 0..<130) { second in
            [camera(a, second, free: UInt64(15_000_000 * ((second < 80 ? 700 : 9_000) - second)))]
        }
        #expect(swapped.isEmpty, "more room than before: the pace starts again")
    }

    @Test func aCameraThatReportsNoCardSaysNothingOfIt() {
        #expect(warnings(over: 0..<600) { [camera(a, $0, battery: 90)] }.isEmpty)
    }
}
