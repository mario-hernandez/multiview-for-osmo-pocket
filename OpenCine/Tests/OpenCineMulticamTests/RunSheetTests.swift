import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// The names of the marks: read from what was pasted, taken in order, and put right in the report.
@Suite struct RunSheetTests {
    @Test func aPastedListLosesItsNumbersAndNothingElse() {
        let pasted = """
            1. Bienvenida
            2) Ana García
             3 - Segundo tema\u{20}

            4.- 7 rings
            - Bis
            • Despedida
            99 Luftballons
            18:30 Clausura
            10.000 maniacs
            12.
            5º Quinta
            """
        #expect(
            RunSheet.names(pasted) == [
                "Bienvenida", "Ana García", "Segundo tema", "7 rings", "Bis", "Despedida",
                "99 Luftballons", "18:30 Clausura", "10.000 maniacs", "Quinta",
            ])
        #expect(RunSheet.names("\r\n  \n").isEmpty)
        #expect(RunSheet.names("uno\r\ndos") == ["uno", "dos"])
        #expect(RunSheet.clean("  dos\nlíneas ") == "dos líneas")
    }

    @Test func aCorrectedSheetGoesOnWhereItWas() {
        let old = ["a", "b", "c", "d"]
        #expect(RunSheet.place(of: 2, in: old, now: ["a", "b", "x", "c", "d"]) == 2, "one more now")
        #expect(RunSheet.place(of: 2, in: old, now: ["a!", "b", "c", "d"]) == 2, "one spelt right")
        #expect(RunSheet.place(of: 2, in: old, now: ["a", "c", "d"]) == 1, "one taken away")
        #expect(RunSheet.place(of: 4, in: old, now: old + ["e"]) == 4, "it had ended")
        #expect(RunSheet.place(of: 2, in: old, now: ["other", "list"]) == 0)
        #expect(RunSheet.place(of: 2, in: old, now: []) == 0)
        #expect(RunSheet.place(of: 0, in: [], now: old) == 0)
    }

    @Test func aSheetPastedDaysBeforeIsKeptAndAFinishedOneIsNot() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let before = RunSheet.Kept(names: ["a", "b"], next: 0, at: at)
        #expect(before.isCurrent(at: at.addingTimeInterval(3 * 24 * 3600)))
        let used = RunSheet.Kept(names: ["a", "b"], next: 1, at: at)
        #expect(used.isCurrent(at: at.addingTimeInterval(3 * 3600)))
        #expect(!used.isCurrent(at: at.addingTimeInterval(14 * 3600)))
    }

    // MARK: In the report

    private static let zone = TimeZone(identifier: "Europe/Madrid")!
    private static func at(_ second: Double) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + second)
    }

    /// A report with one camera rolling since second 1.
    private func rolling() -> (ShootLog, (Bool, Double) -> ShootLog.Second) {
        let entry = MonitorEntryID()
        let second = { (recording: Bool, now: Double) -> ShootLog.Second in
            ShootLog.Second(
                at: Self.at(now),
                facts: [
                    TakeFacts(
                        entry: entry, letter: "A", name: "Wide", updatedAt: Self.at(now),
                        recording: recording)
                ],
                readings: [
                    RecordWatch.Reading(
                        entry: entry, recording: recording, reportedAt: Self.at(now),
                        stoppedElsewhere: !recording)
                ])
        }
        var log = ShootLog(app: "1.1.0", zone: Self.zone)
        log.observe(second(false, 0))
        for now in 1...30 { log.observe(second(true, Double(now))) }
        return (log, second)
    }

    @Test func aMarkFromTheWatchThatArrivesLateTakesTheNameOfItsHour() throws {
        var (log, _) = rolling()
        // Marked outside the macro: it cannot call what changes the log.
        let one = log.mark(.phone, at: Self.at(10), name: "one", now: Self.at(10))
        let first = try #require(one)
        #expect(first.isNew && first.name == "one")
        let same = log.mark(.phone, at: Self.at(10.2), name: "two", now: Self.at(10.2))
        let again = try #require(same)
        #expect(!again.isNew && again.name == "one", "one press, one name")
        _ = log.mark(.phone, at: Self.at(20), name: "two", now: Self.at(20))
        let watch = log.mark(.watch, at: Self.at(15), name: "three", now: Self.at(25))
        let late = try #require(watch)
        #expect(late.number == 2 && late.name == "two")
        #expect(log.report?.takes.first?.marks.map(\.note) == ["one", "two", "three"])
    }

    @Test func theFigureOfACardIsWrittenAfterTheTakeHasClosed() throws {
        var (log, second) = rolling()
        log.observe(second(false, 31))
        #expect(log.report?.takes.first?.closed == true)
        let before = log.revision
        log.saved(49_000_000_000, letter: "B", name: "Wide", take: 1)
        #expect(log.report?.takes.first?.cameras.first?.savedBytes == 49_000_000_000)
        #expect(log.revision == before + 1)
        log.saved(49_000_000_000, letter: "A", name: "Wide", take: 1)
        log.saved(1, letter: "A", name: "Another", take: 1)
        log.saved(1, letter: "A", name: "Wide", take: 2)
        #expect(log.revision == before + 1, "nothing else to write")
        let report = try #require(log.report)
        #expect(try ShootReport(json: report.json()) == report)
    }

    /// Three marks in one take and two in the next.
    private func report() throws -> ShootReport {
        let start = try #require(ShootMoment("2026-12-23T18:40:12.345+01:00"))
        func take(_ number: Int, _ names: [String]) -> ShootReport.Take {
            var take = ShootReport.Take(number: number, start: start, end: start, closed: true)
            take.marks = names.enumerated().map { index, name in
                ShootReport.Mark(
                    at: ShootMoment(
                        start.date.addingTimeInterval(Double(number * 100 + index)), in: Self.zone),
                    origin: .phone, note: name)
            }
            return take
        }
        return ShootReport(
            app: "1.1.0", created: start, zone: "Europe/Madrid",
            takes: [take(1, ["a", "b", "c"]), take(2, ["d", "e"])])
    }

    private func names(_ report: ShootReport) -> [[String]] { report.takes.map { $0.marks.map(\.note) } }
    private func mark(_ take: Int, _ index: Int, _ report: ShootReport) -> ShootReport.MarkID {
        let mark = report.takes[take - 1].marks[index]
        return ShootReport.MarkID(take: take, at: mark.at, origin: mark.origin)
    }

    @Test func aListThatSlippedIsPutRightAcrossTheTakes() throws {
        var shoot = try report()
        let second = mark(1, 1, shoot)
        shoot.pushMarkNames(from: second)
        #expect(names(shoot) == [["a", "", "b"], ["c", "d"]])
        shoot = try report()
        shoot.pullMarkNames(from: second)
        #expect(names(shoot) == [["a", "c", "d"], ["e", ""]])
        shoot.nameMarks([mark(2, 1, shoot): "f"])
        #expect(names(shoot) == [["a", "c", "d"], ["e", "f"]])

        // The stage goes on writing with the old names: the new ones are put over them.
        var stale = try report()
        stale.nameMarks(shoot.markNames)
        // Each report is born with its own identifier: what counts is what the takes say.
        #expect(stale.takes == shoot.takes)
    }

    @Test func theSharedExampleKeepsTheFiguresOfItsCards() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/parte-v1.json")
        let report = try ShootReport(json: Data(contentsOf: url))
        #expect(
            report.takes[0].cameras.map(\.savedBytes) == [49_210_720_256, 48_956_964_864, nil])
        #expect(report.takes[1].cameras.allSatisfy { $0.savedBytes == nil }, "as an older app wrote it")
    }

    @Test func sizesReadAsTheOnesOfACard() {
        #expect(ShootReport.size(49_210_720_256) == "49 GB")
        #expect(ShootReport.size(380_400_000) == "380 MB")
        #expect(ShootReport.size(0) == "0 MB")
        #expect(ShootReport.size(6_200_000_000).hasPrefix("6"))
    }
}
