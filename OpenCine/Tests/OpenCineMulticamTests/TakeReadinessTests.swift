import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// One rule, one test. A value nobody has reported never makes the cameras ready.
@Suite struct TakeReadinessTests {
    typealias Finding = TakeReadiness.Finding
    typealias Group = TakeReadiness.Group
    let now = Date(timeIntervalSince1970: 1_000)
    let a = MonitorEntryID(), b = MonitorEntryID(), c = MonitorEntryID()

    /// A camera with everything known and good, then `change`d.
    private func camera(_ letter: String, _ change: (inout TakeFacts) -> Void = { _ in }) -> TakeFacts {
        var facts = TakeFacts(
            entry: letter == "A" ? a : letter == "B" ? b : c, letter: letter, name: "Camera \(letter)",
            updatedAt: now, mode: .video, playingBack: false, resolution: "4K", fps: 25,
            vertical: false, color: "D-Log M", balance: .kelvin(5_600, tint: 0), exposure: .manual,
            iso: 400, shutter: 50, lens: "1×", batteryPercent: 80, charging: false,
            cardSeconds: 90 * 60, audio: sound(-20), recording: false, hasPicture: true)
        change(&facts)
        return facts
    }
    private func sound(_ level: Double) -> AudioLevels {
        AudioLevels(left: .init(level: level), right: .init(level: level))
    }
    /// Every camera is heard first, unless a test is about sound.
    private func judge(_ facts: [TakeFacts], minutes: Int = 60) -> TakeReadiness {
        var listening = TakeReadiness.Listening()
        listening.observe(facts.map { camera($0.letter) }, at: now)
        return TakeReadiness(facts, at: now, plannedMinutes: minutes, listening: listening)
    }
    /// A, B changed by the test, C.
    private func judge(minutes: Int = 60, _ change: (inout TakeFacts) -> Void) -> TakeReadiness {
        judge([camera("A"), camera("B", change), camera("C")], minutes: minutes)
    }

    @Test func threeAlikeCamerasAreReady() {
        let report = judge { _ in }
        #expect(report.isReady && report.findings.isEmpty)
        #expect(report.cameras.map(\.letter) == ["A", "B", "C"])
        #expect(!judge([]).isReady, "no cameras are never ready")
    }

    @Test func aCameraThatDoesNotAnswerIsRedAndNothingElseIsSaidOfIt() {
        let quiet = judge { $0.updatedAt = now.addingTimeInterval(-6); $0.fps = 30; $0.batteryPercent = 3 }
        #expect(quiet.findings == [Finding(cause: .answer, severity: .red, entries: [b])])
        #expect(judge { $0.updatedAt = nil }.findings.map(\.cause) == [.answer])
    }

    @Test func aCameraShowingItsClipsIsRed() {
        #expect(
            judge { $0.playingBack = true }.findings
                == [Finding(cause: .playback, severity: .red, entries: [b])])
    }

    @Test func aCameraOutOfNormalVideoIsRedAndItsFormatIsNotSaidTwice() {
        for mode in TakeFacts.Mode.allCases where mode != .video {
            let report = judge { $0.mode = mode; $0.fps = 100; $0.color = "Normal"; $0.resolution = "1080p" }
            #expect(
                report.findings
                    == [Finding(
                        cause: .mode, severity: .red, entries: [b],
                        groups: [Group(entries: [b], value: .mode(mode))])], "\(mode)")
        }
    }

    @Test func aDifferentFrameRateIsRedAndNamesTheOddOne() {
        #expect(
            judge { $0.fps = 30 }.findings
                == [Finding(
                    cause: .frameRate, severity: .red, entries: [b],
                    groups: [
                        Group(entries: [b], value: .framesPerSecond(30)),
                        Group(entries: [a, c], value: .framesPerSecond(25)),
                    ])])
    }

    @Test func withoutAMajorityNobodyIsTheOddOne() {
        let three = judge([camera("A"), camera("B") { $0.fps = 30 }, camera("C") { $0.fps = 50 }])
        #expect(three.findings.map(\.entries) == [[a, b, c]])
        #expect(three.findings.first?.groups.count == 3)
        let two = judge([camera("A"), camera("B") { $0.fps = 30 }])
        #expect(two.findings.map(\.entries) == [[a, b]])
    }

    @Test func aCameraOnItsSideIsRed() {
        let report = judge { $0.vertical = true }
        #expect(report.findings.map(\.cause) == [.orientation])
        #expect(report.findings.map(\.severity) == [.red])
        #expect(report.findings.map(\.entries) == [[b]])
    }

    @Test func aDifferentColorIsRed() {
        let report = judge { $0.color = "D-Log2" }
        #expect(report.findings.map(\.cause) == [.color])
        #expect(report.findings.map(\.severity) == [.red])
    }

    @Test func aCardShorterThanTheTakeIsRed() {
        #expect(judge { $0.cardSeconds = 60 * 60 }.isReady, "just enough")
        #expect(
            judge { $0.cardSeconds = 60 * 60 - 1 }.findings
                == [Finding(cause: .card, severity: .red, entries: [b])])
        #expect(judge(minutes: 120) { _ in }.findings.map(\.entries) == [[a, b, c]])
    }

    @Test func aDifferentResolutionIsAmber() {
        let report = judge { $0.resolution = "1080p" }
        #expect(report.findings.map(\.cause) == [.resolution])
        #expect(report.findings.map(\.severity) == [.amber])
    }

    @Test func anAutomaticOrDifferentWhiteBalanceIsAmber() {
        let different = judge { $0.balance = .kelvin(3_200, tint: 0) }
        #expect(different.findings.map(\.cause) == [.balance])
        #expect(different.findings.map(\.entries) == [[b]])
        let all = judge(["A", "B", "C"].map { camera($0) { $0.balance = .auto } })
        #expect(
            all.findings
                == [Finding(
                    cause: .balance, severity: .amber, entries: [a, b, c],
                    groups: [Group(entries: [a, b, c], value: .balance(.auto))])],
            "each one drifts by itself, even when they are alike")
        let most = judge([
            camera("A") { $0.balance = .auto }, camera("B") { $0.balance = .auto }, camera("C"),
        ])
        #expect(most.findings.map(\.entries) == [[a, b]], "the fixed one is not the odd one")
    }

    @Test func anAutomaticExposureIsAmberAndItsShutterIsNotCompared() {
        let report = judge { $0.exposure = .auto; $0.shutter = 400 }
        #expect(report.findings.map(\.cause) == [.exposure])
        #expect(report.findings.map(\.severity) == [.amber])
        #expect(report.findings.map(\.entries) == [[b]])
    }

    @Test func aDifferentISOIsAmber() {
        let report = judge { $0.iso = 3_200 }
        #expect(!report.isReady)
        #expect(
            report.findings
                == [Finding(
                    cause: .iso, severity: .amber, entries: [b],
                    groups: [
                        Group(entries: [b], value: .iso(3_200)),
                        Group(entries: [a, c], value: .iso(400)),
                    ])])
        #expect(
            judge { $0.exposure = .auto; $0.iso = 800 }.findings.map(\.cause) == [.exposure],
            "on automatic the meter moves it")
    }

    @Test func aDifferentShutterIsAmber() {
        let report = judge { $0.shutter = 100 }
        #expect(report.findings.map(\.cause) == [.shutter])
        #expect(report.findings.map(\.severity) == [.amber])
    }

    @Test func aLowBatteryIsAmberUnlessItCharges() {
        #expect(judge { $0.batteryPercent = 30 }.isReady)
        #expect(
            judge { $0.batteryPercent = 29 }.findings
                == [Finding(cause: .battery, severity: .amber, entries: [b])])
        #expect(judge { $0.batteryPercent = 29; $0.charging = true }.isReady)
        #expect(!judge { $0.batteryPercent = 29; $0.charging = nil }.isReady, "not known to charge")
    }

    @Test func aDifferentLensIsSaidAndHoldsNothingBack() {
        let report = judge { $0.lens = "2×" }
        #expect(report.isReady)
        #expect(report.findings.map(\.cause) == [.lens])
        #expect(report.findings.map(\.severity) == [.info])
        #expect(judge { $0.lens = nil }.findings.isEmpty)
    }

    @Test func anUnknownValueIsNeverReady() {
        let missing: [(TakeReadiness.Cause, (inout TakeFacts) -> Void)] = [
            (.mode, { $0.mode = nil }), (.frameRate, { $0.fps = nil }),
            (.orientation, { $0.vertical = nil }), (.color, { $0.color = nil }),
            (.card, { $0.cardSeconds = nil }), (.resolution, { $0.resolution = nil }),
            (.balance, { $0.balance = nil }), (.exposure, { $0.exposure = nil }),
            (.iso, { $0.iso = nil }), (.shutter, { $0.shutter = nil }),
            (.battery, { $0.batteryPercent = nil }),
        ]
        for (cause, change) in missing {
            let report = judge(change)
            #expect(!report.isReady, "\(cause)")
            #expect(
                report.findings == [Finding(cause: cause, severity: .unknown, entries: [b])], "\(cause)")
        }
        let unheard = TakeReadiness([camera("A")], at: now, plannedMinutes: 60)
        #expect(unheard.findings == [Finding(cause: .sound, severity: .unknown, entries: [a])])
    }

    @Test func theWorstComesFirst() {
        let report = judge { $0.lens = "2×"; $0.batteryPercent = nil; $0.shutter = 100; $0.vertical = true }
        #expect(report.findings.map(\.severity) == [.red, .amber, .unknown, .info])
        #expect(report.severity(of: b, .shutter) == .amber)
        #expect(report.severity(of: a, .shutter) == nil)
    }

    // MARK: Sound

    @Test func aCameraIsSilentOnlyWhenItWasHeardAndMissesTenSecondsOfVoice() {
        func room(_ levels: [Double]) -> [TakeFacts] {
            zip(["A", "B", "C"], levels).map { letter, level in
                camera(letter) { $0.audio = sound(level) }
            }
        }
        var listening = TakeReadiness.Listening()
        for _ in 0..<20 { listening.observe(room([-20, -20, -60]), at: now) }
        #expect(listening.state(c) == .unknown, "flat from the start proves nothing")
        #expect(listening.state(a) == .heard)
        listening.observe(room([-60, -60, -30]), at: now)
        for _ in 0..<30 { listening.observe(room([-60, -60, -60]), at: now) }
        #expect(listening.state(c) == .heard, "an empty room is silent on all of them")
        for _ in 0..<9 { listening.observe(room([-20, -20, -60]), at: now) }
        #expect(listening.state(c) == .heard)
        listening.observe(room([-20, -20, -60]), at: now)
        #expect(listening.state(c) == .silent)
        let report = TakeReadiness(
            room([-20, -20, -60]), at: now, plannedMinutes: 60, listening: listening)
        #expect(report.findings == [Finding(cause: .sound, severity: .amber, entries: [c])])
        listening.observe(room([-60, -60, -50]), at: now)
        #expect(listening.state(c) == .heard)
    }

    /// A camera that dropped may come back without its sound report: heard before is not heard now.
    @Test func aCameraThatGivesNoLevelsAnyMoreIsNotKnownToHear() {
        var listening = TakeReadiness.Listening()
        listening.observe([camera("A")], at: now)
        for _ in 0..<5 { listening.observe([camera("A") { $0.audio = nil }], at: now) }
        #expect(listening.state(a) == .heard, "one report late is not a camera gone deaf")
        listening.observe([camera("A") { $0.audio = nil }], at: now)
        #expect(listening.state(a) == .unknown)
        let report = TakeReadiness(
            [camera("A") { $0.audio = nil }], at: now, plannedMinutes: 60, listening: listening)
        #expect(!report.isReady)
        listening.observe([camera("A")], at: now)
        #expect(listening.state(a) == .heard)
    }

    // MARK: Card

    @Test func aCardWithoutMinutesIsWorkedOutFromTheLastTakeInTheSameFormat() {
        let gigabyte: UInt64 = 1_000_000_000
        func at(_ second: Int, free: UInt64, recording: Bool, fps: Int = 25) -> TakeFacts {
            camera("A") {
                $0.updatedAt = now.addingTimeInterval(Double(second))
                $0.cardSeconds = nil
                $0.freeBytes = free
                $0.recording = recording
                $0.fps = fps
            }
        }
        var pace = TakeReadiness.CardPace()
        #expect(pace.seconds(for: at(0, free: 100 * gigabyte, recording: false)) == nil)
        // 10 MB a second for a minute and forty; the last ones are counted after the stop.
        for second in 0...100 {
            pace.observe(
                [at(second, free: 100 * gigabyte - UInt64(second) * 10_000_000, recording: true)],
                at: now.addingTimeInterval(Double(second)))
        }
        let resting = at(102, free: 99 * gigabyte, recording: false)
        pace.observe([at(101, free: 99 * gigabyte, recording: false)], at: now.addingTimeInterval(101))
        pace.observe([resting], at: now.addingTimeInterval(102))
        let seconds = pace.seconds(for: resting) ?? 0
        #expect((8_800...9_300).contains(seconds), "99 GB at 10 MB a second, less a margin")
        #expect(
            pace.seconds(for: at(102, free: 99 * gigabyte, recording: false, fps: 50)) == nil,
            "another format fills it at another pace")
        let report = TakeReadiness(
            [resting], at: now.addingTimeInterval(102), plannedMinutes: 240, pace: pace)
        #expect(report.findings.contains(Finding(cause: .card, severity: .red, entries: [a])))
    }
}
