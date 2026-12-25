import OpenCineMulticam
import XCTest

@testable import OpenPocketCine

/// The reports on disk, what is shared of them, and the letter of each camera in the log.
@MainActor final class ShootLogStoreTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("partes-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func report(_ created: String, closed: Bool = true) throws -> ShootReport {
        let start = try XCTUnwrap(ShootMoment(created))
        var take = ShootReport.Take(number: 1, start: start, closed: closed)
        var camera = ShootReport.Camera(letter: "A", name: "Wide", model: "Osmo Pocket 4 Pro")
        camera.stretches = [ShootReport.Stretch(start: start)]
        take.cameras = [camera]
        take.incidents = [
            ShootReport.Incident(at: start, letter: "A", kind: .stopped, text: "A · Wide se ha parado sola")
        ]
        take.marks = [ShootReport.Mark(at: start, origin: .phone)]
        return ShootReport(app: "1.1.0", created: start, zone: "Europe/Madrid", takes: [take])
    }

    func testEachShootKeepsOneFileWithItsLatestVersion() async throws {
        let files = ShootLogFiles(folder: folder)
        let old = try report("2026-12-22T10:00:00.000+01:00")
        var today = try report("2026-12-23T18:40:12.345+01:00", closed: false)
        files.save(today)
        files.save(old)
        today.takes[0].closed = true
        files.save(today)

        let kept = await files.all()
        XCTAssertEqual(kept, [today, old], "the newest first")
        let latest = await files.latest()
        XCTAssertEqual(latest, today)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    /// What another reader finds: only what is on the disk.
    private func onDisk() async -> [ShootReport] { await ShootLogFiles(folder: folder).all() }

    /// A file where the folder goes: nothing can be written there, as when the phone is full.
    private func fillUp() {
        XCTAssertTrue(FileManager.default.createFile(atPath: folder.path, contents: nil))
    }

    func testAReportThatCouldNotBeSavedIsShownAsItIsNotAsTheDiskHasIt() async throws {
        let files = ShootLogFiles(folder: folder)
        var shoot = try report("2026-12-23T18:40:12.345+01:00", closed: false)
        let halfway = shoot
        files.save(shoot)
        _ = await files.all()

        // The phone fills up, and the shoot ends: its last change does not fit.
        let aside = folder.path + "-aside"
        try FileManager.default.moveItem(atPath: folder.path, toPath: aside)
        fillUp()
        shoot.takes[0].closed = true
        files.save(shoot)
        let next = try report("2026-12-24T10:00:00.000+01:00")
        files.save(next)
        let unwritten = await files.all()
        XCTAssertEqual(unwritten, [next, shoot])
        try FileManager.default.removeItem(atPath: folder.path)
        try FileManager.default.moveItem(atPath: aside, toPath: folder.path)

        let disk = await onDisk()
        XCTAssertEqual(disk, [halfway])
        let kept = await files.all()
        XCTAssertEqual(kept, [next, shoot])
        let latest = await files.latest()
        XCTAssertEqual(latest, next)
    }

    func testAReportThatCouldNotBeSavedIsTriedAgainByItself() async throws {
        fillUp()
        let files = ShootLogFiles(folder: folder, retryAfter: 0.1)
        let shoot = try report("2026-12-23T18:40:12.345+01:00")
        files.save(shoot)
        _ = await files.all()
        let before = await onDisk()
        XCTAssertEqual(before, [])

        // Room again, and nobody changes the report any more.
        try FileManager.default.removeItem(atPath: folder.path)
        var disk: [ShootReport] = []
        for _ in 0..<100 where disk.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
            disk = await onDisk()
        }
        XCTAssertEqual(disk, [shoot])
        let kept = await files.all()
        XCTAssertEqual(kept, [shoot])
    }

    func testANameGivenHereOutlivesWhatAnOpenStageWritesNext() async throws {
        let files = ShootLogFiles(folder: folder)
        var stage = try report("2026-12-23T18:40:12.345+01:00", closed: false)
        stage.takes[0].marks[0].note = "Ana Garcia"
        files.save(stage)

        var named = stage
        named.nameMarks(named.markNames.mapValues { _ in "Ana García" })
        files.renameMarks(named)
        let first = await files.latest()
        XCTAssertEqual(first, named)

        // The stage still has the old name when its take ends.
        stage.takes[0].closed = true
        stage.takes[0].cameras[0].savedBytes = 49_210_720_256
        files.save(stage)
        _ = await files.latest()
        let disk = await onDisk()
        XCTAssertEqual(disk.first?.takes[0].marks.map(\.note), ["Ana García"])
        XCTAssertEqual(disk.first?.takes[0].closed, true)
        // And a name changed on an older copy does not take the rest back.
        files.renameMarks(named)
        let latest = await files.latest()
        XCTAssertEqual(latest?.takes[0].cameras[0].savedBytes, 49_210_720_256)
    }

    func testTheGigabytesAndTheNamesAreInTheSharedText() throws {
        var shoot = try report("2026-12-23T18:40:12.345+01:00")
        shoot.takes[0].cameras[0].savedBytes = 49_210_720_256
        shoot.takes[0].marks[0].note = "Ana García"
        XCTAssertTrue(shoot.text.contains("49 GB"))
        XCTAssertTrue(shoot.text.contains("Ana García"))
    }

    func testAFileThatIsNotAReportIsLeftOut() async throws {
        let files = ShootLogFiles(folder: folder)
        let mine = try report("2026-12-23T18:40:12.345+01:00")
        files.save(mine)
        _ = await files.latest()
        try Data("{ half a repo".utf8).write(to: folder.appendingPathComponent("2027-01-01_0000.json"))
        let latest = await files.latest()
        XCTAssertEqual(latest, mine)
        let empty = await ShootLogFiles(folder: folder.appendingPathComponent("none")).all()
        XCTAssertEqual(empty, [])
    }

    func testTheReportIsSharedAsAFileForTheMacAndATextForAPerson() async throws {
        let shoot = try report("2026-12-23T18:40:12.345+01:00")
        let items = await ShootLogFiles(folder: folder).shared(shoot, text: shoot.text)
        XCTAssertEqual(items.map(\.pathExtension), ["json", "txt"])
        XCTAssertEqual(try ShootReport(json: Data(contentsOf: items[0])), shoot)
        let text = try String(contentsOf: items[1], encoding: .utf8)
        for part in ["18:40:12", "A · Wide", "A · Wide se ha parado sola"] {
            XCTAssertTrue(text.contains(part), part)
        }
    }

    // MARK: The log

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        var all: [String] { lock.withLock { kept } }
        func add(_ line: String) { lock.withLock { kept.append(line) } }
    }

    func testEveryLineOfACameraCarriesItsLetterAlsoAfterItMoves() {
        let lines = Lines()
        let journal = MultiviewTileJournal { lines.add($0) }
        journal.line("datalink: opening")
        journal.follow("A")
        journal.line("multiview: repair action=none")
        journal.follow("A")
        journal.follow("B")
        journal.line("feed: delivery")
        XCTAssertEqual(
            lines.all,
            [
                "datalink: opening", "[A] multiview: repair action=none",
                "multiview: camera A is now B", "[B] feed: delivery",
            ])
    }

    func testTheOncePerSecondLinesDoNotFillTheLog() {
        let lines = Lines()
        let journal = MultiviewTileJournal { lines.add($0) }
        journal.follow("C")
        let start = Date()
        for second in 0..<30 {
            journal.line("flip: send udp seq=\(second)", at: start.addingTimeInterval(Double(second)))
        }
        journal.line("flip: skip udp noConn", at: start.addingTimeInterval(30))
        XCTAssertEqual(
            lines.all,
            ["[C] flip: send udp seq=0", "[C] flip: send udp seq=10", "[C] flip: send udp seq=20",
                "[C] flip: skip udp noConn"])
    }
}
