import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// The shoot's report: it writes the file the Mac's tool reads, with the hours of the cameras' own
/// reports, and says «not known» where nobody saw.
@Suite(.inSpanish) struct ShootLogTests {
    // MARK: The file

    /// Reads the example both sides share, writes it again and compares every field.
    @Test func theSharedExampleGoesInAndOutUnchanged() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/parte-v1.json")
        let original = try Data(contentsOf: url)
        let report = try ShootReport(json: original)
        #expect(report.takes.count == 2)
        #expect(report.takes[0].cameras[1].stretches.map(\.ending) == [.itself, .order])
        #expect(report.takes[0].cameras[1].stretches[0].seconds == 8)
        #expect(report.takes[0].marks[0].origin == .watch)
        #expect(report.takes[0].health[0].phone?.battery == 54)
        #expect(report.fileName == "2026-12-23_1840_6F1C")

        /// One line per field, in a fixed order.
        func fields(_ data: Data) throws -> [Substring] {
            let sorted = try JSONSerialization.data(
                withJSONObject: JSONSerialization.jsonObject(with: data),
                options: [.sortedKeys, .prettyPrinted])
            return String(decoding: sorted, as: UTF8.self).split(separator: "\n")
        }
        let (written, expected) = (try fields(report.json()), try fields(original))
        #expect(written.count == expected.count)
        for (mine, theirs) in zip(written, expected) { #expect(mine == theirs) }
    }

    @Test func whatIsNotKnownIsWrittenAsNullAndExtraFieldsAreIgnored() throws {
        let start = try #require(ShootMoment("2026-12-23T18:40:12.345+01:00"))
        var report = ShootReport(app: "1.1.0", created: start, zone: "Europe/Madrid")
        var take = ShootReport.Take(number: 1, start: start)
        take.cameras = [ShootReport.Camera(letter: "A", name: "Wide")]
        report.takes = [take]
        let text = String(decoding: try report.json(), as: UTF8.self)
        for field in ["fin", "ficha_inicio", "ficha_fin", "modelo"] {
            #expect(text.contains("\"\(field)\" : null"), "\(field)")
        }
        let extra = text.replacingOccurrences(
            of: "\"formato\"", with: "\"campo_nuevo\" : 3, \"formato\"")
        #expect(try ShootReport(json: Data(extra.utf8)) == report)
        let newer = text.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 2")
        #expect(throws: (any Error).self) { try ShootReport(json: Data(newer.utf8)) }
    }

    @Test func hoursKeepTheirMillisecondsAndTheirOffset() throws {
        for text in [
            "2026-12-23T18:40:12.345+01:00", "2026-07-01T00:00:00.001+02:00",
            "2026-12-31T23:59:59.999-03:30",
        ] {
            #expect(ShootMoment(text)?.description == text)
        }
        #expect(ShootMoment("2026-12-23T17:40:12Z")?.description == "2026-12-23T17:40:12.000+00:00")
        #expect(ShootMoment("yesterday") == nil)
        let madrid = try #require(TimeZone(identifier: "Europe/Madrid"))
        let here = try #require(ShootMoment("2026-12-23T18:40:12.345+01:00"))
        #expect(ShootMoment(here.date, in: madrid) == here)
    }

    // MARK: Takes

    @Test func camerasThatStartOneAfterAnotherShareATakeWithTheirOwnHours() {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(4...69)
        shoot.order(.stop, at: 70)
        shoot.second(71, [false, false, false], reported: [70.5, 70.8, 71])

        let take = shoot.takes[0]
        #expect(shoot.takes.count == 1)
        #expect(take.start == shoot.moment(1.345), "the first report that said so")
        #expect(take.end == shoot.moment(71))
        #expect(take.closed)
        #expect(take.cameras.map(\.letter) == ["A", "B", "C"])
        #expect(take.cameras.map { $0.stretches.map(\.start) } == [
            [shoot.moment(1.345)], [shoot.moment(1.71)], [shoot.moment(2.12)],
        ])
        #expect(take.cameras.compactMap { $0.stretches.last?.end } == [
            shoot.moment(70.5), shoot.moment(70.8), shoot.moment(71),
        ])
        #expect(take.cameras.allSatisfy { $0.stretches.last?.ending == .order })
        #expect(take.incidents.isEmpty)
        #expect(shoot.log.runningTake == nil)
    }

    @Test func aCameraThatStopsByItselfAndComesBackHasTwoStretches() {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(4...9)
        shoot.second(10, [true, false, true], reported: [10, 9.71, 10])
        #expect(shoot.takes[0].incidents.isEmpty, "one report is not enough")
        shoot.steady(11...20, [true, false, true])
        shoot.second(21, [true, true, true], reported: [21, 20.48, 21])

        let b = shoot.takes[0].cameras[1]
        #expect(b.stretches.count == 2)
        #expect(b.stretches[0].end == shoot.moment(9.71), "when it first said so")
        #expect(b.stretches[0].ending == .itself)
        #expect(b.stretches[1].start == shoot.moment(20.48))
        #expect(shoot.takes[0].incidents.map(\.kind) == [.stopped, .back])
        #expect(shoot.takes[0].incidents.map(\.letter) == ["B", "B"])
        #expect(shoot.takes[0].incidents[0].text == "B · Camera B se ha parado sola")
        #expect(shoot.takes.count == 1)
    }

    @Test func oneOddReportDoesNotCutTheStretch() {
        let shoot = Shoot()
        shoot.start()
        shoot.second(5, [true, false, true])
        shoot.second(5.5, [true, true, true])
        shoot.second(6.5, [true, true, true])
        #expect(shoot.takes[0].cameras[1].stretches.count == 1)
        #expect(shoot.takes[0].incidents.isEmpty)
    }

    @Test func aStopFromLiveViewIsAnOrder() {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(4...9)
        shoot.second(10, [true, false, true], stoppedElsewhere: [1])
        #expect(shoot.takes[0].cameras[1].stretches[0].ending == .order)
        #expect(shoot.takes[0].incidents.isEmpty)
    }

    @Test func aCameraThatNeverStartsIsInTheTakeWithoutStretches() {
        let shoot = Shoot()
        shoot.second(0, [false, false, false])
        shoot.order(.start, at: 1)
        shoot.steady(2...11, [true, true, false])
        let c = shoot.takes[0].cameras[2]
        #expect(c.letter == "C" && c.stretches.isEmpty)
        #expect(shoot.takes[0].incidents.map(\.kind) == [.notStarted])
        shoot.second(12, [true, true, true])
        #expect(shoot.takes[0].cameras[2].stretches.count == 1)
        #expect(shoot.takes[0].incidents.map(\.kind) == [.notStarted, .back])
    }

    @Test func anOrderThatDidNotGoOutChangesNothing() {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(4...7)
        shoot.order(.stop, at: 8)
        shoot.log.didNotSend()
        shoot.second(9, [true, true, true])
        shoot.second(10, [true, false, true])
        shoot.second(11, [true, false, true])
        #expect(shoot.takes[0].cameras[1].stretches[0].ending == .itself)
    }

    // MARK: What nobody saw

    @Test func aSilentCameraKeepsItsStretchUntilItAnswers() {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(5...14, [true, true, nil])
        #expect(shoot.takes[0].incidents.map(\.kind) == [.silent])
        #expect(shoot.takes[0].incidents[0].at == shoot.moment(3), "the last time it spoke")
        shoot.second(15, [true, true, true])
        #expect(shoot.takes[0].incidents.map(\.kind) == [.silent, .back])
        #expect(shoot.takes[0].cameras[2].stretches.count == 1, "it never stopped, as far as it says")
    }

    @Test func aSilentCameraThatComesBackIdleHasNoKnownEnd() {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(5...14, [true, true, nil])
        shoot.second(15, [true, true, false])
        let stretch = shoot.takes[0].cameras[2].stretches[0]
        #expect(stretch.end == nil && stretch.ending == .unknown && stretch.endCode == nil)
        #expect(shoot.takes[0].cameras[2].seconds == nil)
        #expect(shoot.takes[0].incidents.map(\.kind) == [.silent, .stopped])
    }

    @Test func offScreenThereIsAGapAndNoGuess() {
        let shoot = Shoot()
        shoot.start()
        shoot.second(5, [true, true, true])
        shoot.second(6, [nil, nil, nil], hearing: false)
        #expect(shoot.takes[0].incidents.map(\.kind) == [.unseen], "written before the app may die")
        shoot.second(40, [nil, nil, nil], hearing: false)
        shoot.second(43, [true, false, true])

        let take = shoot.takes[0]
        #expect(take.incidents.map(\.kind) == [.unseen, .unseen])
        #expect(take.incidents[0].letter == nil && take.incidents[0].at == shoot.moment(5))
        #expect(take.incidents[0].text.contains("no miraba de"))
        #expect(take.incidents[1].letter == "B")
        #expect(take.cameras[1].stretches[0].end == nil, "it stopped, nobody knows when")
        #expect(take.cameras[0].stretches.count == 1)
        #expect(!take.closed)
    }

    @Test func aCameraAlreadyRollingTakesItsStartFromItsOwnCount() {
        let shoot = Shoot()
        shoot.second(100, [true, false, false], clip: 40)
        let take = shoot.takes[0]
        #expect(take.start == shoot.moment(60))
        #expect(take.cameras.map(\.letter) == ["A"])
        #expect(take.cameras[0].stretches[0].startCode == nil)
        #expect(take.incidents.map(\.kind) == [.unseen])
    }

    @Test func aCountThatArrivesLateStillSaysWhenItBegan() {
        let shoot = Shoot()
        shoot.second(700, [true, false, false])
        #expect(shoot.takes[0].start == shoot.moment(700), "it has not said since when")
        shoot.second(701, [true, false, false], clip: 601)
        #expect(shoot.takes[0].cameras[0].stretches.map(\.start) == [shoot.moment(100)])
        #expect(shoot.takes[0].start == shoot.moment(100))
    }

    @Test func aCameraThatComesBackGoesOnWithItsClipUnlessItCountsAnother() {
        for (count, clips) in [(40, 1), (10, 2)] {
            let shoot = Shoot()
            shoot.start()
            shoot.steady(4...39, [true, true, nil])
            // The number that is there at first is still the one from before.
            shoot.second(40, [true, true, true], clip: 2)
            #expect(shoot.takes[0].cameras[2].stretches.count == 1)
            shoot.second(41, [true, true, true], clip: count)
            let c = shoot.takes[0].cameras[2]
            #expect(c.stretches.count == clips, "its count says \(count)")
            #expect(c.stretches[0].end == nil && c.stretches[0].ending == .unknown)
            if clips == 2 { #expect(c.stretches[1].start == shoot.moment(31)) }
            #expect(shoot.takes.count == 1)
        }
    }

    @Test func aPhoneAwayFromEveryCameraDoesNotEndTheTake() {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(4...10)
        shoot.steady(11...920, [nil, nil, nil])
        #expect(shoot.takes.count == 1 && !shoot.takes[0].closed)
        shoot.second(921, [false, nil, nil])
        shoot.second(922, [false, true, true])
        #expect(shoot.takes.count == 1 && !shoot.takes[0].closed, "one stopped, the others went on")
        #expect(shoot.takes[0].cameras.map { $0.stretches.count } == [1, 1, 1])
        #expect(shoot.log.runningTake == 1)
    }

    @Test func aLostCameraDoesNotHoldTheNextTake() {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(4...20, [true, true, nil])
        shoot.order(.stop, at: 21)
        shoot.steady(22...30, [false, false, nil])
        #expect(!shoot.takes[0].closed, "the third may still be rolling")
        shoot.order(.start, at: 31)
        shoot.second(32, [true, true, nil])
        #expect(shoot.takes.map(\.number) == [1, 2])
        #expect(shoot.takes[0].closed && shoot.takes[0].end == shoot.moment(22))
        #expect(shoot.takes[0].cameras[2].stretches[0].end == nil)
        #expect(shoot.takes[1].start == shoot.moment(32))
        #expect(shoot.takes[1].incidents.allSatisfy { $0.at >= shoot.moment(32) })
    }

    @Test func twoCamerasOfATakeNeverShareALetter() {
        let shoot = Shoot()
        shoot.second(0, [false, false, false])
        shoot.second(1, [true, true, false])
        // The operator swaps two tiles, and then the third camera starts.
        shoot.letters = ["A", "C", "B"]
        shoot.second(2, [true, true, true])
        #expect(shoot.takes[0].cameras.map(\.letter) == ["A", "B", "C"])
        #expect(shoot.takes[0].cameras.map(\.name) == ["Camera A", "Camera B", "Camera C"])
    }

    // MARK: Two takes, two shoots, a closed app

    @Test func takesAreNumberedAndFourHoursWithoutOneIsAnotherShoot() throws {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(4...69)
        shoot.order(.stop, at: 70)
        shoot.second(71, [false, false, false])
        shoot.second(100, [false, false, false])
        shoot.steady(101...109)
        #expect(shoot.takes.map(\.number) == [1, 2])
        shoot.order(.stop, at: 110)
        shoot.second(111, [false, false, false])
        let first = try #require(shoot.log.report?.id)

        let later = 111 + 4 * 3600.0
        shoot.second(later - 2, [false, false, false])
        shoot.second(later - 1, [true, false, false])
        #expect(shoot.log.report?.id == first, "within four hours it is the same shoot")
        shoot.order(.stop, at: later)
        shoot.second(later + 1, [false, false, false])

        let next = later + 5 * 3600
        shoot.second(next, [false, false, false])
        shoot.second(next + 1, [true, false, false])
        #expect(shoot.log.report?.id != first)
        #expect(shoot.takes.map(\.number) == [1])
    }

    @Test func anAppKilledMidTakeLeavesAReadableReportAndGoesOnWithIt() throws {
        let shoot = Shoot()
        shoot.start()
        shoot.steady(4...61)
        shoot.second(61.5, [true, true, true])
        let saved = try ShootReport(json: try #require(shoot.log.report).json())
        #expect(!saved.takes[0].closed && saved.takes[0].end == nil)
        #expect(saved.takes[0].cameras.allSatisfy { $0.stretches.count == 1 && $0.endSheet == nil })

        let again = Shoot()
        let goesOn = again.log.resume(saved, at: again.at(90))
        #expect(goesOn)
        #expect(again.log.runningTake == nil, "nobody is rolling yet, as far as it knows")
        again.second(100, [true, nil, nil])
        #expect(again.log.runningTake == 1)
        #expect(again.log.report?.id == saved.id)
        #expect(again.takes[0].cameras[0].stretches.count == 1, "the same clip goes on")
        #expect(again.takes[0].incidents.map(\.kind) == [.unseen])

        let other = Shoot()
        let taken = other.log.resume(saved, at: other.at(90 + 5 * 3600))
        #expect(!taken, "it is another shoot")
        #expect(other.log.report == nil)
    }

    @Test func leavingWithCamerasRollingDoesNotInventTheirEnd() {
        let shoot = Shoot()
        shoot.start()
        shoot.second(5, [true, true, true])
        shoot.log.stop(at: shoot.at(6))
        #expect(!shoot.takes[0].closed && shoot.takes[0].end == nil)
        #expect(shoot.takes[0].incidents.map(\.kind) == [.unseen])
        #expect(shoot.log.runningTake == nil)
    }

    // MARK: Marks, warnings, health

    /// Neither has a figure: each is written once for as long as it stands.
    @Test func aCameraThatMovesOrMayNotLastIsWrittenOnceWhileItStands() throws {
        let shoot = Shoot()
        shoot.start()
        let moved = ShootLog.Warning(entry: shoot.entries[1], cause: .moved)
        let hours = ShootLog.Warning(entry: shoot.entries[2], cause: .hours)
        for second in 5...7 { shoot.second(Double(second), [true, true, true], warnings: [moved, hours]) }
        shoot.second(8, [true, true, true])
        let incidents = try #require(shoot.takes.first).incidents
        #expect(incidents.map(\.kind) == [.moved, .hours])
        #expect(incidents.map(\.kind.rawValue) == ["movida", "no_llega"])
        #expect(incidents.map(\.letter) == ["B", "C"])
        let report = try #require(shoot.log.report)
        #expect(try ShootReport(json: report.json()) == report)
    }

    @Test func aMarkGoesToTheTakeThatWasRunningWhenItWasPressed() {
        let shoot = Shoot()
        #expect(shoot.mark(.phone, 0.5, now: 0.5) == nil)
        shoot.start()
        shoot.steady(4...20)
        #expect(shoot.mark(.phone, 20.2, now: 20.2)?.number == 1)
        #expect(shoot.mark(.phone, 20.4, now: 20.4)?.number == 1, "the same press twice")
        #expect(shoot.mark(.watch, 15.345, now: 21)?.number == 1, "it arrives late, in its place")
        #expect(shoot.takes[0].marks.map(\.origin) == [.watch, .phone])
        #expect(shoot.takes[0].marks[0].at == shoot.moment(15.345))
        shoot.steady(21...29)
        shoot.order(.stop, at: 30)
        shoot.second(31, [false, false, false])
        let late = shoot.mark(.watch, 25, now: 33)
        #expect(late?.take == 1 && late?.number == 3)
        #expect(late?.seconds == 23, "into the take")
        #expect(shoot.mark(.watch, 40, now: 40) == nil, "nothing was running")
    }

    @Test func aWarningIsWrittenOnceForEachStep() {
        let shoot = Shoot()
        shoot.start()
        let ten = ShootLog.Warning(entry: shoot.entries[0], cause: .card, level: 10)
        for second in 5...8 { shoot.second(Double(second), [true, true, true], warnings: [ten]) }
        shoot.second(9, [true, true, true])
        shoot.second(10, [true, true, true], warnings: [ten])
        #expect(shoot.takes[0].incidents.map(\.kind) == [.card])
        #expect(shoot.takes[0].incidents[0].text == "A · Camera A: tarjeta para 10 minutos o menos")
        let three = ShootLog.Warning(entry: shoot.entries[0], cause: .card, level: 3)
        shoot.second(11, [true, true, true], warnings: [three])
        #expect(shoot.takes[0].incidents.count == 2)
    }

    @Test func ninetyMinutesStaySmallAndKeepTheirFirstMinute() throws {
        let shoot = Shoot()
        shoot.start()
        var changes: Set<Int> = []
        for second in 4..<5_400 {
            shoot.second(Double(second), [true, true, true])
            changes.insert(shoot.log.revision)
        }
        let health = shoot.takes[0].health
        #expect(health.count == 89)
        #expect(health[0].at == shoot.moment(62))
        #expect(health[0].cameras.map(\.battery) == [80, 80, 80])
        #expect(changes.count <= 91, "it is worth saving once a minute, not once a second")
        let report = try #require(shoot.log.report)
        let size = try report.json().count
        #expect(size < 100_000)
    }
}

/// Three made-up cameras, the watch that raises the red alarm, and a report, on one manual clock.
private final class Shoot {
    let entries = [MonitorEntryID(), MonitorEntryID(), MonitorEntryID()]
    let zero = Date(timeIntervalSince1970: 1_800_000_000)
    let zone = TimeZone(identifier: "Europe/Madrid")!
    var log = ShootLog(app: "1.1.0", zone: TimeZone(identifier: "Europe/Madrid")!)
    /// The letters on the tiles now.
    var letters = ["A", "B", "C"]
    private var watch = RecordWatch()
    private var last: [(recording: Bool?, at: Date?)] = [(nil, nil), (nil, nil), (nil, nil)]

    var takes: [ShootReport.Take] { log.report?.takes ?? [] }
    func at(_ seconds: Double) -> Date { zero.addingTimeInterval(seconds) }
    func moment(_ seconds: Double) -> ShootMoment { ShootMoment(at(seconds), in: zone) }

    func order(_ direction: RecordDirection, at second: Double) {
        watch.willSend(direction, to: entries, at: at(second))
        log.willSend(direction, to: entries, at: at(second))
    }

    func mark(_ origin: ShootReport.Mark.Origin, _ second: Double, now: Double) -> ShootLog.Marked? {
        log.mark(origin, at: at(second), now: at(now))
    }

    /// Idle, the order, and the three rolling one after the other, by second 3.
    func start() {
        second(0, [false, false, false])
        order(.start, at: 1)
        second(2, [true, true, false], reported: [1.345, 1.71, 2])
        second(3, [true, true, true], reported: [3, 3, 2.12])
        second(3, [true, true, true])
    }

    /// A pulse a second, all alike.
    func steady(_ seconds: ClosedRange<Int>, _ states: [Bool?] = [true, true, true]) {
        for now in seconds { second(Double(now), states) }
    }

    /// One pulse. A nil state says nothing more than the camera last said.
    func second(
        _ now: Double, _ states: [Bool?], reported: [Double]? = nil, hearing: Bool = true,
        stoppedElsewhere: Set<Int> = [], warnings: [ShootLog.Warning] = [], clip: Int? = nil
    ) {
        for (index, state) in states.enumerated() where state != nil {
            last[index] = (state, at(reported?[index] ?? now))
        }
        let readings = entries.enumerated().map { index, entry in
            RecordWatch.Reading(
                entry: entry, recording: last[index].recording, reportedAt: last[index].at,
                stoppedElsewhere: stoppedElsewhere.contains(index))
        }
        if hearing { watch.observe(readings, at: at(now)) }
        let facts = entries.enumerated().map { index, entry in
            TakeFacts(
                entry: entry, letter: letters[index],
                name: "Camera \(["A", "B", "C"][index])", updatedAt: last[index].at, mode: .video,
                batteryPercent: 80, timecode: "10:00:00:00", recording: last[index].recording,
                hasPicture: true)
        }
        log.observe(
            ShootLog.Second(
                at: at(now), facts: facts, readings: readings, hearing: hearing,
                phone: TakePhone(heat: .warm, batteryPercent: 54), alerts: watch.alerts,
                warnings: warnings),
            clipSeconds: { _ in clip })
    }
}
