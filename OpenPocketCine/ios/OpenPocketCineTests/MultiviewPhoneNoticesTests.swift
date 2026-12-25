import OpenCineAppKit
import XCTest

@testable import OpenPocketCine

/// The notices handed to iOS and taken back, over a made-up notice center.
@MainActor final class MultiviewPhoneNoticesTests: XCTestCase {
    private final class Center: PhoneNoticeCenter {
        var answer: (@MainActor @Sendable (Bool?) -> Void)?
        private(set) var questions = 0
        /// What iOS would show, by its identifier: in how many seconds.
        private(set) var pending: [String: TimeInterval] = [:]
        private(set) var titles: [String: String] = [:]
        private(set) var cleared: Set<String> = []

        func follow(_ answer: @escaping @MainActor @Sendable (Bool?) -> Void) {
            self.answer = answer
        }
        func ask() { questions += 1 }
        func schedule(_ notice: MultiviewPhoneNotice, id: String, after seconds: TimeInterval) {
            pending[id] = seconds
            titles[id] = notice.title
        }
        func cancel(waiting: [String], shown: [String]) {
            waiting.forEach { pending[$0] = nil }
            cleared.formUnion(shown)
        }
        func forget() { pending = [:] }
    }

    func testEachKindReplacesOnlyItsOwn() {
        let center = Center()
        // A clock that stands still: with the real one the seconds left are never round.
        let notices = MultiviewPhoneNotices(center: center, now: { Date(timeIntervalSince1970: 1_000) })
        notices.replace(.away, with: [20, 120, 300].map { MultiviewPhoneNotice(after: $0, title: "x") })
        XCTAssertEqual(
            center.pending,
            ["multiview.away.0": 20, "multiview.away.1": 120, "multiview.away.2": 300]
        )
        notices.replace(.pause, with: [MultiviewPhoneNotice(after: 600, title: "y")])
        notices.replace(.away, with: [MultiviewPhoneNotice(after: 30, title: "z")])
        XCTAssertEqual(center.pending, ["multiview.away.0": 30, "multiview.pause.0": 600])
        XCTAssertEqual(center.titles["multiview.away.0"], "z")
        notices.replace(.away, with: [])
        XCTAssertEqual(center.pending, ["multiview.pause.0": 600])
        XCTAssertTrue(center.cleared.contains("multiview.away.2"), "also the ones already shown")
    }

    func testWhatWasAskedForBeforeThePermissionIsScheduledWithTheTimeLeft() {
        let center = Center()
        var now = Date(timeIntervalSince1970: 1_000)
        let notices = MultiviewPhoneNotices(center: center, now: { now })
        XCTAssertNil(notices.allowed)
        notices.ask()
        XCTAssertEqual(center.questions, 1)
        center.answer?(nil)
        XCTAssertNil(notices.allowed)
        notices.replace(
            .pause, with: [10, 600].map { MultiviewPhoneNotice(after: $0, title: "y") })
        // iOS threw them away: nobody had said yes.
        center.forget()
        now = now.addingTimeInterval(15)
        center.answer?(true)
        XCTAssertEqual(notices.allowed, true)
        XCTAssertEqual(center.pending, ["multiview.pause.1": 585], "the first one is past")
        center.answer?(false)
        XCTAssertEqual(notices.allowed, false)
    }

    func testTheDemonstrationAsksForNothing() {
        let notices = MultiviewPhoneNotices(center: nil)
        notices.ask()
        notices.replace(.away, with: [MultiviewPhoneNotice(after: 20, title: "x")])
        XCTAssertNil(notices.allowed)
    }

    func testTheSoundIsASecondOfSilence() throws {
        let sound = PhoneNoticeSilence.wav()
        XCTAssertEqual(sound.count, 44 + 88_200)
        XCTAssertEqual(String(decoding: sound.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: sound[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertTrue(sound.dropFirst(44).allSatisfy { $0 == 0 })

        let library = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: library) }
        XCTAssertTrue(PhoneNoticeSilence.prepare(in: library))
        XCTAssertTrue(PhoneNoticeSilence.prepare(in: library), "it is there already")
        let file = library.appendingPathComponent("Sounds").appendingPathComponent(
            PhoneNoticeSilence.name)
        XCTAssertEqual(try Data(contentsOf: file), sound)
        XCTAssertFalse(PhoneNoticeSilence.prepare(in: nil))
    }
}
