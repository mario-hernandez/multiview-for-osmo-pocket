import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// Until what hour the cameras and the phone last: an hour is worked out from what was measured, or
/// there is none.
@Suite struct TakeHoursTests {
    typealias Pace = TakeHours.BatteryPace
    typealias Left = TakeHours.BatteryPace.Left
    let start = Date(timeIntervalSinceReferenceDate: 0)
    let a = MonitorEntryID(), b = MonitorEntryID()

    private func at(_ seconds: Int) -> Date { start.addingTimeInterval(TimeInterval(seconds)) }

    private func device(
        _ percent: Int?, id: String = "A", format: String? = "4K 25p", charging: Bool? = false,
        recording: Bool? = true
    ) -> Pace.Device {
        Pace.Device(
            id: id, format: format, percent: percent, charging: charging, recording: recording)
    }

    /// A battery that falls a point every two minutes, from 90, recorded for these seconds.
    private func falling(_ seconds: Int, change: (Int, Int) -> Int = { _, percent in percent }) -> Pace {
        var pace = Pace()
        for second in 0...seconds {
            pace.observe(device(change(second, 90 - second / 120)), at: at(second))
        }
        return pace
    }

    private func seconds(_ left: Left) -> Int? {
        if case .seconds(let seconds) = left { Int(seconds.rounded()) } else { nil }
    }

    // MARK: Battery

    @Test func aBatteryHasNoHourUntilTenMinutesHaveBeenRecorded() throws {
        #expect(falling(599).left(device(86), at: at(599)) == .learning)
        let left = try #require(seconds(falling(600).left(device(86), at: at(600))))
        // It reaches the five percent of reserve at the second 10 200.
        #expect((9_590...9_610).contains(left), "\(left)")
        #expect(Pace().left(device(3), at: start) == .seconds(0), "that one needs no measuring")
        #expect(Pace().left(device(nil), at: start) == .unsaid)
    }

    @Test func whatIsLearnedIsOfThatCameraInThatFormatAndOutlivesTheApp() throws {
        let data = try #require(falling(700).data)
        let again = Pace(data: data)
        let resting = device(80, recording: false)
        #expect(seconds(again.left(resting, at: at(90_000))) == 75 * 120)
        #expect(again.left(device(80, format: "4K 60p"), at: at(90_000)) == .learning)
        #expect(again.left(device(80, format: nil), at: at(90_000)) == .learning)
        #expect(again.left(device(80, id: "B"), at: at(90_000)) == .learning)
        #expect(Pace(data: Data("nonsense".utf8)).left(resting, at: start) == .learning)
    }

    @Test func oneThatChargesHasNoHourAndTeachesNothing() {
        var pace = falling(700)
        #expect(pace.left(device(80, charging: true), at: at(701)) == .charging)
        pace.observe(device(85, charging: true), at: at(701))
        #expect(pace.left(device(85), at: at(705)) == .charging, "a loose cable")
        #expect(pace.left(device(85), at: at(711)) != .charging)
        #expect(!pace.measuring)

        var plugged = Pace()
        for second in 0...2_000 {
            plugged.observe(device(90 - second / 120, charging: true), at: at(second))
        }
        #expect(plugged.revision == 0)
    }

    /// The camera takes its power from the cable and does not say so.
    @Test func oneThatDoesNotFallLastsLongerThanWasLearned() throws {
        var pace = Pace(data: try #require(falling(700).data))
        for second in 1_000...8_200 {
            pace.observe(device(50, charging: nil), at: at(second))
            if second == 1_060 {
                #expect(seconds(pace.left(device(50, charging: nil), at: at(second))) == 45 * 120 - 60)
            }
        }
        let left = try #require(seconds(pace.left(device(50, charging: nil), at: at(8_200))))
        #expect(left > 6 * 3_600)
    }

    @Test func aGaugeThatFallsFiveByFiveIsMeasuredFromDropToDrop() throws {
        var pace = Pace()
        func percent(_ second: Int) -> Int { 100 - second / 600 * 5 }
        for second in 0...1_201 {
            pace.observe(device(percent(second)), at: at(second))
            if second == 1_100 {
                #expect(pace.left(device(percent(second)), at: at(second)) == .learning)
            }
        }
        #expect(seconds(pace.left(device(90), at: at(1_201))) == 85 * 120)
    }

    @Test func oneOddReadingChangesNothing() {
        let odd = falling(700) { second, percent in second == 300 ? 3 : percent }
        #expect(odd.left(device(85), at: at(700)) == falling(700).left(device(85), at: at(700)))
        var idle = falling(500)
        idle.observe(device(86, recording: false), at: at(501))
        idle.observe(device(86), at: at(502))
        #expect(idle.measuring, "nor does one report that says it is idle")
        for second in 503...506 { idle.observe(device(86, recording: false), at: at(second)) }
        #expect(!idle.measuring)
    }

    // MARK: Card

    private func camera(
        _ entry: MonitorEntryID, _ second: Int, recording: Bool = false, card: Int? = nil,
        free: UInt64? = nil, battery: Int? = nil
    ) -> TakeFacts {
        TakeFacts(
            entry: entry, letter: entry == a ? "A" : "B", name: "Wide", updatedAt: at(second),
            resolution: "4K", fps: 25, batteryPercent: battery, charging: false, cardSeconds: card,
            freeBytes: free, recording: recording)
    }

    private func card(_ hours: TakeHours, _ facts: TakeFacts, at now: Date) -> TakeHours.Until? {
        hours.readings([facts], keys: [:], phone: nil, at: now).first { $0.limit == .card }?.until
    }

    @Test func aCardThatStopsCountingDoesNotPutItsHourOff() {
        var hours = TakeHours()
        #expect(card(hours, camera(a, 50, card: 3_600), at: at(50)) == .hour(at(3_650)))
        for second in 100...200 {
            let facts = camera(a, second, recording: true, card: 3_600)
            hours.observe([facts], keys: [:], phone: nil, at: at(second))
            #expect(card(hours, facts, at: at(second)) == .hour(at(3_700)))
        }
    }

    @Test func aCardWithoutMinutesIsNotGuessed() {
        #expect(card(TakeHours(), camera(a, 0, free: 9_000_000_000), at: start) == .learning)
        #expect(card(TakeHours(), camera(a, 0), at: start) == .unsaid)
        #expect(card(TakeHours(), camera(a, 0, card: 3_600), at: at(6)) == .unsaid, "it is old")
    }

    // MARK: All of them

    @Test func eachCameraIsLearnedByItsOwnNameAndThePhoneWhileTheyRecord() throws {
        var hours = TakeHours()
        let keys = [a: "one", b: "two"]
        func facts(_ second: Int, recording: Bool = true) -> [TakeFacts] {
            [
                camera(a, second, recording: recording, card: 9_000, battery: 90 - second / 120),
                camera(b, second, recording: recording, card: 9_000, battery: 90 - second / 60),
            ]
        }
        func phone(_ second: Int) -> TakePhone {
            TakePhone(batteryPercent: 90 - second / 100, charging: false)
        }
        for second in 0...700 {
            hours.observe(facts(second), keys: keys, phone: phone(second), at: at(second))
        }
        // The next day the cameras come in the other way round, with other entries.
        var next = TakeHours(battery: Pace(data: try #require(hours.battery.data)))
        let c = MonitorEntryID(), d = MonitorEntryID()
        let resting = [camera(c, 0, battery: 80), camera(d, 0, battery: 80)]
        let names = [c: "two", d: "one"]
        next.observe(resting, keys: names, phone: nil, at: start)
        let left = next.batterySeconds(resting, keys: names, at: start)
        #expect(left[c].map { Int($0.rounded()) } == 75 * 60)
        #expect(left[d].map { Int($0.rounded()) } == 75 * 120)
        let readings = next.readings(
            resting, keys: names, phone: TakePhone(batteryPercent: 55, charging: false), at: start)
        #expect(
            readings.map(\.owner) == [.camera(c), .camera(c), .camera(d), .camera(d), .phone])
        guard case .hour(let last)? = readings.last?.until else {
            Issue.record("the phone was learned too")
            return
        }
        #expect(abs(last.timeIntervalSince(at(50 * 100))) < 1)
    }

    @Test func thePrintedHourIsRoundedDownAndStandsStill() {
        #expect(TakeHours.settled(at(3_899), shown: nil) == at(3_600))
        #expect(TakeHours.settled(at(4_199), shown: at(3_600)) == at(3_600))
        #expect(TakeHours.settled(at(4_200), shown: at(3_600)) == at(4_200), "ten minutes later")
        #expect(TakeHours.settled(at(3_599), shown: at(3_600)) == at(3_300), "it never says more")
    }
}
