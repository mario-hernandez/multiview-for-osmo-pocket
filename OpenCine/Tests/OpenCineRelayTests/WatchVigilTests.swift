import Foundation
import OpenCineRelay
import Testing

/// What the wrist feels at a start, what it says between takes, and the two checks that let it be
/// trusted in the dark: that it makes no sound and that its hour does not end in silence.
@Suite(.inSpanish) struct WatchVigilTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ second: Double) -> Date { now.addingTimeInterval(second) }

    private func camera(
        _ id: String, _ recording: Bool? = false, _ problem: WatchGroup.Problem? = nil,
        warnings: [String] = []
    ) -> WatchGroup.Camera {
        .init(id: id, name: "Camera \(id)", recording: recording, problem: problem, warnings: warnings)
    }

    /// Three cameras, by what each says about its take.
    private func takes(
        _ recording: [Bool?], press: WatchGroup.Press = .all, active: Bool = true,
        sounds: Bool = false, at second: Double
    ) -> WatchGroup {
        let cameras = zip(["A", "B", "C"], recording).map { camera($0, $1) }
        return group(cameras, press: press, active: active, sounds: sounds, at: second)
    }

    private func group(
        _ cameras: [WatchGroup.Camera], press: WatchGroup.Press = .all, active: Bool = true,
        sounds: Bool = false, at second: Double
    ) -> WatchGroup {
        WatchGroup(
            cameras: cameras, press: press, stops: cameras.contains { $0.recording == true },
            ready: cameras.count, phoneActive: active, soundsUnrecorded: sounds, sentAt: at(second))
    }

    // MARK: As many touches as cameras

    @Test func aStartIsAsManyTouchesAsCamerasOnceTheNumberStandsStill() {
        var monitor = WatchGroupMonitor()
        func see(_ recording: [Bool?], _ second: Double, press: WatchGroup.Press = .all) -> [WatchGroupMonitor.Cue] {
            monitor.observe(takes(recording, press: press, at: second), at: at(second))
        }
        _ = see([false, false, false], 0)
        #expect(see([true, false, false], 1, press: .waiting) == [.started])
        #expect(see([true, true, false], 2, press: .waiting).isEmpty)
        #expect(see([true, true, true], 3).isEmpty)
        #expect(see([true, true, true], 5).isEmpty, "two seconds still")
        #expect(monitor.isCounting)
        #expect(see([true, true, true], 6) == [.rolling(3)])
        #expect(!monitor.isCounting)
        for second in 7...700 { #expect(see([true, true, true], Double(second)).isEmpty, "said once") }
        #expect(see([false, false, false], 701) == [.stopped])
        _ = see([true, true, false], 702)
        #expect(see([true, true, false], 706) == [.rolling(2)], "the next take is counted again")
    }

    @Test func theCountWaitsForTheOrderToEnd() {
        var monitor = WatchGroupMonitor()
        _ = monitor.observe(takes([false, false, false], at: 0), at: at(0))
        for second in 1...9 {
            let cues = monitor.observe(
                takes([true, true, false], press: .waiting, at: Double(second)), at: at(Double(second)))
            let expected: [WatchGroupMonitor.Cue] = second == 1 ? [.started] : []
            #expect(cues == expected, "the third one may still come")
        }
        #expect(monitor.observe(takes([true, true, false], at: 11), at: at(11)).isEmpty)
        #expect(monitor.observe(takes([true, true, false], at: 12), at: at(12)) == [.rolling(2)])
    }

    @Test func aCameraWithoutDataIsNeverCounted() {
        var monitor = WatchGroupMonitor()
        _ = monitor.observe(takes([false, false, false], at: 0), at: at(0))
        _ = monitor.observe(takes([true, true, true], at: 1), at: at(1))
        #expect(monitor.observe(takes([true, true, nil], at: 3), at: at(3)).isEmpty)
        #expect(monitor.observe(takes([true, true, nil], at: 6), at: at(6)) == [.rolling(2)])
        #expect(monitor.observe(takes([true, true, true], at: 7), at: at(7)).isEmpty)
        #expect(monitor.observe(takes([true, true, true], at: 11), at: at(11)).isEmpty, "its return is not a start")
    }

    @Test func theCameraStartedLaterIsCountedWithTheOthers() {
        var monitor = WatchGroupMonitor()
        func see(_ recording: [Bool?], _ second: Double) -> [WatchGroupMonitor.Cue] {
            monitor.observe(takes(recording, at: second), at: at(second))
        }
        _ = see([false, false, false], 0)
        _ = see([true, false, true], 1)
        #expect(see([true, false, true], 4) == [.rolling(2)])
        #expect(see([true, true, true], 60).isEmpty)
        #expect(see([true, true, true], 63) == [.rolling(3)])
        #expect(see([true, true, false], 80).isEmpty, "one less is the alarm's to say")
        #expect(see([true, true, false], 90).isEmpty)
    }

    @Test func aTakeFoundRunningAndTilesThatTradePlacesAreNotStarts() {
        var found = WatchGroupMonitor()
        for second in 0...10 {
            #expect(found.observe(takes([true, true, true], at: Double(second)), at: at(Double(second))).isEmpty)
        }
        var dragged = WatchGroupMonitor()
        for second in 0...10 {
            // C is idle, and from the fifth second its tile is the first one: the letters change.
            let recording: [Bool?] = second < 5 ? [true, true, false] : [false, true, true]
            #expect(dragged.observe(takes(recording, at: Double(second)), at: at(Double(second))).isEmpty)
        }
    }

    @Test func theCountNeverGoesOverAnAlarmAndAnOldOneIsNotTold() {
        var monitor = WatchGroupMonitor()
        func see(
            _ second: Double, _ problem: WatchGroup.Problem?, ringing: Bool = false
        ) -> [WatchGroupMonitor.Cue] {
            monitor.observe(
                group([camera("A", true), camera("B", true), camera("C", false, problem)], at: second),
                at: at(second), ringing: ringing)
        }
        _ = monitor.observe(takes([false, false, false], at: 0), at: at(0))
        _ = see(1, nil)
        #expect(see(4, .notStarted) == [.alarm("C no ha empezado")], "the alarm alone")
        #expect(see(6, .notStarted, ringing: true).isEmpty)
        #expect(see(8, .notStarted) == [.rolling(2)], "seen to: then the count")

        monitor = WatchGroupMonitor()
        _ = monitor.observe(takes([false, false, false], at: 0), at: at(0))
        _ = see(1, nil)
        _ = see(4, .notStarted)
        for second in 5...30 { #expect(see(Double(second), .notStarted, ringing: true).isEmpty) }
        #expect(see(31, .notStarted).isEmpty, "half a minute later it would only puzzle")
    }

    @Test func aTakeThatEndsOrAPhoneThatGoesTakesTheCountWithIt() {
        var short = WatchGroupMonitor()
        _ = short.observe(takes([false, false, false], at: 0), at: at(0))
        _ = short.observe(takes([true, true, true], at: 1), at: at(1))
        #expect(short.observe(takes([false, false, false], at: 2), at: at(2)) == [.stopped])
        #expect(short.observe(takes([false, false, false], at: 9), at: at(9)).isEmpty)

        var gone = WatchGroupMonitor()
        _ = gone.observe(takes([false, false, false], at: 0), at: at(0))
        _ = gone.observe(takes([true, true, true], at: 1), at: at(1))
        #expect(gone.observe(takes([true, true, true], active: false, at: 2), at: at(2)) == [.lost])
        #expect(gone.observe(takes([true, true, true], at: 6), at: at(6)).isEmpty)
        #expect(gone.observe(takes([true, true, true], at: 12), at: at(12)).isEmpty)
    }

    /// One touch among those of the count would be one camera more.
    @Test func aWarningWaitsForTheCount() {
        var monitor = WatchGroupMonitor()
        func see(_ recording: Bool, _ second: Double) -> [WatchGroupMonitor.Cue] {
            monitor.observe(
                group([camera("A", recording, warnings: recording ? ["sin sonido"] : [])], at: second), at: at(second))
        }
        _ = see(false, 0)
        #expect(see(true, 1) == [.started])
        #expect(see(true, 4) == [.rolling(1)])
        #expect(see(true, 5) == [.warning("A: sin sonido")])
        #expect(!WatchGroupMonitor.Cue.rolling(3).rings)
    }

    // MARK: Between takes

    @Test func theGuardOfTheWaitReachesTheWristOnce() {
        var monitor = WatchGroupMonitor()
        func see(_ warnings: [String], sounds: Bool = false, _ second: Double) -> [WatchGroupMonitor.Cue] {
            monitor.observe(
                group([camera("A"), camera("B", nil, warnings: warnings)], sounds: sounds, at: second),
                at: at(second))
        }
        #expect(see([], 0).isEmpty)
        #expect(see(["no contesta"], 1) == [.warning("B: no contesta")])
        #expect(see(["no contesta"], 2).isEmpty)
        #expect(see([], sounds: true, 60) == [.warning("Suena y no graba ninguna")])
        #expect(see([], sounds: true, 61).isEmpty)
        #expect(see([], 62).isEmpty)
        #expect(
            see(["batería baja"], sounds: true, 90)
                == [.warning("Suena y no graba ninguna · B: batería baja")], "one touch for both")
    }

    @Test func theSoundTravelsOnlyWhenThereIsSomethingToSay() throws {
        let quiet = takes([false, false, false], at: 0)
        let sounds = takes([false, false, false], sounds: true, at: 0)
        #expect(!quiet.matches(sounds), "it goes out at once, not with the next heartbeat")
        func wire(_ group: WatchGroup) throws -> Data {
            try RelayWatchEnvelope.encode(WatchRelayState(group: group), kind: .state)
        }
        let silent = try wire(quiet)
        #expect(!String(decoding: silent, as: UTF8.self).contains("soundsUnrecorded"))
        let back = try RelayWatchEnvelope.decode(WatchRelayState.self, from: silent)
        #expect(back.group?.soundsUnrecorded == nil)
        let heard = try RelayWatchEnvelope.decode(WatchRelayState.self, from: wire(sounds))
        #expect(heard.group == sounds)
    }

    @Test func aStopThatCutTheSettingsSaysItWhileTheCamerasStillRoll() {
        let words = WatchGroupCopy.allCut(stopping: true)
        let rolling = takes([true, true, true], at: 0)
        func reply(_ accepted: Bool, _ note: String?) -> WatchCommandResult {
            .init(accepted: accepted, isRecording: true, error: accepted ? nil : "no", note: note)
        }
        #expect(rolling.after(.stopAll, reply(true, nil)) == rolling, "a stop has nothing to say as a rule")
        #expect(rolling.after(.stopAll, reply(false, words)) == rolling)
        var monitor = WatchGroupMonitor()
        _ = monitor.observe(rolling, at: at(0))
        #expect(monitor.observe(rolling.after(.stopReady, reply(true, words)), at: at(0)) == [.advice(words)])
        for stopping in [true, false] {
            #expect(WatchGroupCopy.allCut(stopping: stopping).count <= 90, "it has to be read at a glance")
        }
    }

    // MARK: Does it sound?

    @Test func itAsksOnceADayBeforeTheFirstTake() {
        var check = WatchSilenceCheck()
        func see(_ second: Double, _ recording: [Bool?] = [false, false, false], looking: Bool = true) -> Bool {
            check.observe(takes(recording, at: second), looking: looking, at: at(second))
        }
        #expect(!see(0) && !see(2), "it has only just seen them")
        #expect(!see(3, looking: false), "nobody could answer")
        #expect(see(4))
        #expect(check.step == .asking)
        #expect(!see(5), "one touch")
        check.answer(sounded: false, at: at(6))
        #expect(check.step == nil)
        for hour in 1...11 {
            let second = Double(hour) * 3600
            #expect(!see(second) && !see(second + 4), "midnight in the middle of a job is not a new day")
        }
        #expect(see(13 * 3600), "the next day")
    }

    @Test func itNeverSoundsNearATake() {
        let quiet: [(String, WatchGroup?)] = [
            ("a camera rolls", takes([true, false, false], at: 0)),
            ("a camera does not say", takes([false, false, nil], at: 0)),
            ("an order is on its way", takes([false, false, false], press: .waiting, at: 0)),
            ("no cameras", group([], at: 0)),
            ("the phone hears nothing", takes([false, false, false], active: false, at: 0)),
            ("an old state", takes([false, false, false], at: -20)),
            ("an alarm", group([camera("A", false, .stopped)], at: 0)),
            ("no Multiview", nil),
        ]
        for (why, state) in quiet {
            var check = WatchSilenceCheck()
            for second in 0...8 {
                let asks = check.observe(state, looking: true, at: at(Double(second)))
                #expect(!asks, "\(why)")
            }
        }
        var check = WatchSilenceCheck()
        func see(_ recording: [Bool?], _ second: Double) -> Bool {
            check.observe(takes(recording, at: second), looking: true, at: at(second))
        }
        _ = see([false, false, false], 0)
        _ = see([true, false, false], 2)
        #expect(!see([false, false, false], 3), "they have only just stopped")
        #expect(see([false, false, false], 6))
        #expect(!see([true, false, false], 7))
        #expect(check.step == nil, "a take takes the question away")
    }

    @Test func aWatchThatSoundedIsExplainedAndTriedAgain() {
        var check = WatchSilenceCheck()
        func see(_ second: Double) -> Bool {
            check.observe(takes([false, false, false], at: second), looking: true, at: at(second))
        }
        _ = see(0)
        #expect(see(3))
        check.answer(sounded: true, at: at(5))
        #expect(check.step == .explaining)
        #expect(!see(90) && check.step == .explaining, "finding the bell takes a while")
        check.askAgain(at: at(95))
        #expect(check.step == .asking)
        check.answer(sounded: false, at: at(97))
        #expect(!see(1000) && !see(1010))
    }

    @Test func withoutAnAnswerItInsistsALittleAndThenLetsGo() throws {
        var check = WatchSilenceCheck()
        var touches: [Int] = []
        for second in 0..<7200 {
            let seen = check.observe(
                takes([false, false, false], at: Double(second)), looking: true, at: at(Double(second)))
            if seen { touches.append(second) }
            // The app is closed and opened in between: what it asked is remembered.
            if second % 600 == 599 {
                check = try JSONDecoder().decode(WatchSilenceCheck.self, from: JSONEncoder().encode(check))
                #expect(check.step == nil)
            }
        }
        #expect(touches.count == WatchSilenceCheck.times)
        let gaps = zip(touches, touches.dropFirst()).map { Double($1 - $0) }
        #expect(gaps.min() ?? 0 >= WatchSilenceCheck.again)
    }

    @Test func theQuestionLeavesTheRecordButtonWhereItWas() {
        let watches: [(Double, Double)] = [(172, 215), (183, 223), (194, 242), (204, 248), (207, 257)]
        for (width, height) in watches {
            for cameras in 1...4 {
                let layout = WatchGroupLayout(
                    width: width, height: height - 60.5, cameras: cameras, marks: false, notice: 0)
                #expect(WatchGroupLayout.question(lines: 2) <= layout.room, "\(width), \(cameras) cameras")
                #expect(WatchGroupLayout.question(lines: 1) + 12 <= layout.room)
            }
        }
    }

    // MARK: The hour of alerts

    @Test func theHourThatEndsIsAlsoSaidBetweenTakes() {
        func told(inTake: Bool, waiting: Bool) -> [Int] {
            var reminder = WatchHourReminder()
            return (0..<3600).filter {
                reminder.isDue(
                    left: Double(3600 - $0), inTake: inTake, waiting: waiting, at: at(Double($0)))
            }
        }
        #expect(told(inTake: false, waiting: true) == [3001, 3421], "ten minutes and three")
        #expect(told(inTake: false, waiting: false).isEmpty, "nothing to guard: the watch may sleep")
        #expect(told(inTake: true, waiting: false) == [3001, 3122, 3243, 3364, 3485])
    }

    @Test func aRenewedHourIsAnotherHour() {
        var reminder = WatchHourReminder()
        func due(_ left: TimeInterval?, _ second: Double, inTake: Bool = false) -> Bool {
            reminder.isDue(left: left, inTake: inTake, waiting: true, at: at(second))
        }
        #expect(due(599, 0))
        #expect(!due(590, 9))
        #expect(!due(nil, 12))
        #expect(!due(3600, 13))
        #expect(due(599, 3014))
        // The take began in between: from here on it is told as in a take.
        #expect(due(400, 3213, inTake: true))
    }
}
