import Foundation
import OpenCineRelay
import Testing

/// The wrist's marks: when each was, that none is repeated or lost, and that the versions already
/// installed go on understanding the rest.
@Suite(.inSpanish) struct WatchMarkTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let zero = ContinuousClock.now
    private func at(_ second: Double) -> ContinuousClock.Instant { zero + .seconds(second) }

    private func camera(
        _ id: String, _ recording: Bool? = true, _ problem: WatchGroup.Problem? = nil,
        warnings: [String] = []
    ) -> WatchGroup.Camera {
        .init(
            id: id, name: "Camera \(id)", recording: recording, problem: problem,
            batteryPercent: 80, warnings: warnings)
    }

    private func group(
        _ cameras: [WatchGroup.Camera]? = nil, marks: Int? = 0, last: WatchGroup.Mark? = nil,
        advice: String? = nil, at sent: Date? = nil
    ) -> WatchGroup {
        let cameras = cameras ?? [camera("A"), camera("B"), camera("C")]
        return WatchGroup(
            cameras: cameras, press: .all, stops: cameras.contains { $0.recording == true },
            ready: cameras.count, marks: marks, lastMark: last, advice: advice, sentAt: sent ?? now)
    }

    private func result(_ accepted: Bool = true, note: String? = nil, mark: Int? = nil) -> WatchCommandResult {
        .init(accepted: accepted, isRecording: true, error: accepted ? nil : "no", note: note, mark: mark)
    }

    // MARK: The tap and its moment

    @Test func aMarkSaysHowLongAgoItWasHoweverLateItGoesOut() throws {
        var queue = WatchMarkQueue()
        let id = UUID()
        #expect(queue.next(at: at(0)) == nil)
        _ = queue.tap(at: at(0), id: id)
        #expect(queue.isWaiting)
        // The phone was out of reach for a while: nobody asked for the mark until now.
        #expect(queue.next(at: at(7.5)) == WatchMark(id: id, elapsed: 7.5))
    }

    @Test func aTapWithoutAnswerGoesOutAgainAsTheSameMark() throws {
        var queue = WatchMarkQueue()
        _ = queue.tap(at: at(0))
        let sent = queue.next(at: at(0.5))
        let first = try #require(sent)
        #expect(queue.next(at: at(2)) == nil, "it is still on its way")
        #expect(queue.read(group(), at: at(2)) == nil)
        let resent = queue.next(at: at(4))
        let again = try #require(resent)
        #expect(again.id == first.id)
        #expect(first.elapsed == 0.5 && again.elapsed == 4, "both mean the same moment")

        let answered = group().after(.mark(first), result())
        #expect(queue.read(answered, at: at(4.2)) == .noted(1))
        #expect(!queue.isWaiting)
        #expect(queue.read(answered, at: at(5)) == nil, "said once")
        #expect(queue.next(at: at(20)) == nil)
    }

    @Test func marksGoOutOneByOneInTheOrderTheyWereMade() throws {
        var queue = WatchMarkQueue()
        let taps = [queue.tap(at: at(0)), queue.tap(at: at(0.3)), queue.tap(at: at(10))]
        #expect(taps == [true, false, true], "a finger that bounces is one tap")
        var state = group()
        let oldest = queue.next(at: at(11))
        let first = try #require(oldest)
        #expect(first.elapsed == 11)
        state = state.after(.mark(first), result())
        #expect(queue.read(state, at: at(11.2)) == .noted(1))
        let newest = queue.next(at: at(11.2))
        let second = try #require(newest, "the next one does not wait")
        #expect(abs(second.elapsed - 1.2) < 0.001)
        state = state.after(.mark(second), result())
        #expect(queue.read(state, at: at(11.4)) == .noted(2))
    }

    @Test func aMarkNobodyCouldTakeIsSaidOnce() throws {
        var refused = WatchMarkQueue()
        _ = refused.tap(at: at(0))
        let sent = refused.next(at: at(0))
        let mark = try #require(sent)
        #expect(refused.read(group(marks: nil).after(.mark(mark), result(false)), at: at(1)) == .refused)
        #expect(!refused.isWaiting)

        var closed = WatchMarkQueue()
        _ = closed.tap(at: at(0))
        #expect(closed.read(nil, at: at(1)) == .lost, "the phone closed its Multiview")
        #expect(closed.read(nil, at: at(2)) == nil)

        var gone = WatchMarkQueue()
        _ = gone.tap(at: at(0))
        _ = gone.tap(at: at(500))
        #expect(gone.read(group(), at: at(14_399)) == nil, "it is kept while the phone may come back")
        #expect(gone.read(group(), at: at(14_401)) == .lost)
        #expect(gone.read(group(), at: at(14_401)) == nil && gone.isWaiting, "the later one still may")
    }

    @Test func aMarkMadeFarFromThePhoneArrivesWhenTheWristIsBack() throws {
        var queue = WatchMarkQueue()
        _ = queue.tap(at: at(0))
        _ = queue.tap(at: at(180))
        // A quarter of an hour at the back of the room: the wrist only has the last state it got.
        for second in 1...900 { #expect(queue.read(group(), at: at(Double(second))) == nil) }
        let sent = queue.next(at: at(900))
        let mark = try #require(sent)
        #expect(mark.elapsed == 900)
        #expect(queue.read(group().after(.mark(mark), result()), at: at(901)) == .noted(1))
        #expect(queue.isWaiting, "the second one goes next")
    }

    // MARK: The phone's answer

    @Test func aRepeatedMarkChangesNothingAndTheAnswerTravelsInEveryState() throws {
        let mark = WatchMark(elapsed: 1)
        let once = group(marks: 2).after(.mark(mark), result())
        #expect(once.lastMark == .init(id: mark.id, number: 3) && once.marks == 3)
        #expect(once.after(.mark(mark), result()) == once)
        #expect(once.after(.mark(mark), result(false)) == once)
        #expect(!group(marks: 2).matches(once), "news is sent at once, not at the next heartbeat")

        // The report counts the phone's own marks too.
        let counted = group(marks: 0).after(.mark(mark), result(mark: 5))
        #expect(counted.lastMark?.number == 5 && counted.marks == 5)

        let nothing = group(marks: nil).after(.mark(mark), result(false))
        #expect(nothing.lastMark == .init(id: mark.id, number: nil) && nothing.marks == nil)
    }

    // MARK: The wire

    /// The messages as the version before the marks wrote and read them.
    private enum Deployed {
        struct Camera: Codable, Equatable {
            var id: String, name: String
            var recording: Bool?
            var problem: String?
            var batteryPercent: Int?
            var block: String?
        }
        struct Group: Codable, Equatable {
            var cameras: [Camera]
            var press: String
            var stops: Bool
            var ready: Int
            var canStartMissing: Bool
            var rollingSince: Date?
            var phoneActive: Bool
            var sentAt: Date
        }
        struct State: Codable, Equatable {
            var isRecording = true
            var timecode = "", media = ""
            var cameraBatteryPercent = -1
            var cameraName = "", connection = "connected"
            var feedLive = true
            var group: Group?
        }
        enum Command: String, Codable, CaseIterable {
            case toggleRecord, resume, capture
            case startAll, stopAll, startReady, stopReady, startMissing, dismissAlerts
        }
        struct Result: Codable, Equatable {
            var accepted: Bool, isRecording: Bool
            var error: String?
        }
    }

    @Test func anOlderWatchReadsTheNewStatesAndAnOlderPhonesStatesAreRead() throws {
        let new = group(
            [camera("A", warnings: ["tarjeta <10 min"]), camera("B", false, .stopped)], marks: 2,
            last: .init(id: UUID(), number: 2), advice: "Grabando, pero B no contesta")
        let old = try RelayWatchEnvelope.decode(
            Deployed.State.self, from: RelayWatchEnvelope.encode(WatchRelayState(group: new), kind: .state))
        #expect(old.group?.cameras.map(\.id) == ["A", "B"])
        #expect(old.group?.cameras.map(\.problem) == [nil, "stopped"])
        #expect(old.group?.sentAt == new.sentAt)

        let sent = Deployed.State(
            group: .init(
                cameras: [.init(id: "A", name: "Camera A", recording: true, batteryPercent: 80)],
                press: "all", stops: true, ready: 1, canStartMissing: false, phoneActive: true,
                sentAt: now))
        let read = try RelayWatchEnvelope.decode(
            WatchRelayState.self, from: RelayWatchEnvelope.encode(sent, kind: .state))
        let older = try #require(read.group)
        #expect(older.cameras == [camera("A")])
        #expect(older.marks == nil, "a phone that takes no marks is never offered one")
        #expect(older.lastMark == nil && older.advice == nil && older.cameras[0].warnings == nil)

        let back = try RelayWatchEnvelope.decode(
            WatchRelayState.self, from: RelayWatchEnvelope.encode(WatchRelayState(group: new), kind: .state))
        #expect(back.group == new)
    }

    @Test func aQuietStateWeighsWhatItDid() throws {
        let quiet = group(marks: nil)
        let wire = String(
            decoding: try RelayWatchEnvelope.encode(WatchRelayState(group: quiet), kind: .state), as: UTF8.self)
        for field in ["warnings", "marks", "lastMark", "advice"] { #expect(!wire.contains(field)) }
        let reply = String(decoding: try RelayWatchEnvelope.encode(result(), kind: .result), as: UTF8.self)
        #expect(!reply.contains("note") && !reply.contains("mark"))
    }

    @Test func everyOrderOfTheDeployedVersionsKeepsItsBytes() throws {
        for old in Deployed.Command.allCases {
            let wire = try RelayWatchEnvelope.encode(old, kind: .command)
            let command = try RelayWatchEnvelope.decode(WatchRelayCommand.self, from: wire)
            #expect(try RelayWatchEnvelope.encode(command, kind: .command) == wire)
            #expect(String(decoding: wire.dropFirst(), as: UTF8.self) == "\"\(old.rawValue)\"")
        }
        let mark = try RelayWatchEnvelope.encode(WatchRelayCommand.mark(WatchMark(elapsed: 2)), kind: .command)
        #expect(throws: (any Error).self, "an older phone refuses it: it cannot take it for another order") {
            try RelayWatchEnvelope.decode(Deployed.Command.self, from: mark)
        }
        #expect(throws: (any Error).self) {
            try RelayWatchEnvelope.decode(
                WatchRelayCommand.self, from: RelayWatchEnvelope.encode("startNothing", kind: .command))
        }
    }

    @Test func anOlderWatchReadsTheNewReplies() throws {
        let wire = try RelayWatchEnvelope.encode(result(note: "Grabando, pero B no contesta", mark: 2), kind: .result)
        #expect(
            try RelayWatchEnvelope.decode(Deployed.Result.self, from: wire)
                == .init(accepted: true, isRecording: true, error: nil))
        let old = try RelayWatchEnvelope.encode(
            Deployed.Result(accepted: false, isRecording: true, error: "B: ocupada"), kind: .result)
        #expect(
            try RelayWatchEnvelope.decode(WatchCommandResult.self, from: old)
                == .init(accepted: false, isRecording: true, error: "B: ocupada"))
    }

    // MARK: What the wrist feels

    @Test func aWarningIsFeltOnceAndEachStepIsANewOne() {
        var monitor = WatchGroupMonitor()
        func see(_ second: Double, _ warnings: [String]) -> [WatchGroupMonitor.Cue] {
            let at = now.addingTimeInterval(second)
            return monitor.observe(
                group([camera("A"), camera("B", warnings: warnings)], at: at), at: at)
        }
        #expect(see(0, []).isEmpty)
        #expect(see(1, ["tarjeta <10 min"]) == [.warning("B: tarjeta <10 min")])
        for second in 2...20 { #expect(see(Double(second), ["tarjeta <10 min"]).isEmpty) }
        #expect(
            see(21, ["tarjeta <10 min", "sin sonido"]) == [.warning("B: sin sonido")],
            "only what is new")
        #expect(see(22, ["tarjeta <3 min", "sin sonido"]) == [.warning("B: tarjeta <3 min")])
        #expect(see(23, []).isEmpty, "a warning that goes away is not news")
        #expect(monitor.isWatching)
    }

    @Test func aLetterThatChangesIsNotNews() {
        var monitor = WatchGroupMonitor()
        func named(_ id: String, _ name: String, _ warnings: [String]) -> WatchGroup.Camera {
            .init(id: id, name: name, recording: true, warnings: warnings)
        }
        _ = monitor.observe(group([named("A", "One", []), named("B", "Two", ["sin sonido"])]), at: now)
        #expect(
            monitor.observe(group([named("A", "Two", ["sin sonido"]), named("B", "One", [])]), at: now).isEmpty)
        #expect(
            monitor.observe(group([named("A", "Two", ["sin sonido"]), named("B", "One", ["sin sonido"])]), at: now)
                == [.warning("B: sin sonido")])
    }

    @Test func theRedAlarmGoesFirstAndTheWarningWaitsForIt() {
        var monitor = WatchGroupMonitor()
        func see(
            _ second: Double, _ problem: WatchGroup.Problem?, _ warnings: [String],
            ringing: Bool = false
        ) -> [WatchGroupMonitor.Cue] {
            let at = now.addingTimeInterval(second)
            return monitor.observe(
                group([camera("A", warnings: warnings), camera("B", problem == nil, problem)], at: at),
                at: at, ringing: ringing)
        }
        _ = see(0, nil, [])
        #expect(see(1, .stopped, ["sin sonido"]) == [.alarm("B se ha parado")])
        for second in 2...33 {
            #expect(
                see(Double(second), .stopped, ["sin sonido"], ringing: true).isEmpty,
                "the alarm is still ringing")
        }
        // Nobody saw to it, and the warning still holds: however long the ring was, it is felt.
        #expect(see(34, .stopped, ["sin sonido"]) == [.warning("A: sin sonido")])
        #expect(see(35, .stopped, ["sin sonido"]).isEmpty)

        #expect(see(40, .silent, ["sin sonido", "batería muy baja"]) == [.alarm("B no contesta")])
        // Seen on the wrist two seconds later: the warning comes at once.
        #expect(see(41, .silent, ["sin sonido", "batería muy baja"], ringing: true).isEmpty)
        #expect(see(42, .silent, ["sin sonido", "batería muy baja"]) == [.warning("A: batería muy baja")])
    }

    @Test func aStopThatLeavesACameraRollingIsToldBeforeItsWarning() {
        var monitor = WatchGroupMonitor()
        _ = monitor.observe(group([camera("A"), camera("B")]), at: now)
        monitor.noteOrder(stops: true, at: now.addingTimeInterval(-6))
        let left = group([camera("A", false), camera("B", warnings: ["tarjeta <3 min"])])
        #expect(monitor.observe(left, at: now) == [.stillRolling("B sigue grabando")])
        #expect(monitor.observe(left, at: now, ringing: true).isEmpty)
        #expect(monitor.observe(left, at: now) == [.warning("B: tarjeta <3 min")])
    }

    @Test func aLineHasRoomForOneThing() {
        #expect(camera("A").fitsItsLine)
        #expect(camera("A", warnings: ["sin sonido"]).fitsItsLine)
        #expect(!camera("A", warnings: ["sin sonido", "batería baja"]).fitsItsLine)
        #expect(!camera("A", false, .stopped, warnings: ["tarjeta <3 min"]).fitsItsLine)
        #expect(camera("A", false, .stopped).fitsItsLine)
    }

    @Test func whatWasNotRightAtTheStartIsSaidOnce() {
        var monitor = WatchGroupMonitor()
        func see(_ second: Double, _ recording: Bool, _ advice: String?) -> [WatchGroupMonitor.Cue] {
            let at = now.addingTimeInterval(second)
            return monitor.observe(group([camera("A", recording)], advice: advice, at: at), at: at)
        }
        _ = see(0, false, nil)
        let words = "Grabando, pero C va a 30 fps"
        #expect(see(1, false, words).isEmpty, "it says that it rolls: not before it does")
        #expect(see(2, true, words) == [.started, .advice(words)])
        #expect(see(3, true, words).isEmpty)
        #expect(see(4, false, nil) == [.stopped])
        #expect(see(5, true, words) == [.started, .advice(words)], "the next take says it again")

        let started = group([camera("A", false)]).after(.startAll, result(note: words))
        #expect(started.advice == words)
        #expect(started.after(.startAll, result()).advice == nil)
        #expect(started.after(.startAll, result(false)).advice == words, "a refused start changes nothing")
        #expect(started.after(.dismissAlerts, result()) == started)
    }

    /// It says that the take rolls and what is wrong with it: said of another take, it would lie.
    @Test func whatWasNotRightGoesWithItsTake() {
        func state(_ press: WatchGroup.Press, rolling: Bool = false, _ advice: String? = "C") -> WatchGroup {
            WatchGroup(
                cameras: [camera("A", rolling)], press: press, stops: rolling, ready: 1,
                rollingSince: rolling ? now : nil, advice: advice, sentAt: now)
        }
        func kept(_ previous: WatchGroup?, _ press: WatchGroup.Press, _ rolling: Bool) -> Bool {
            WatchGroup.advice(previous: previous, press: press, rolling: rolling) != nil
        }
        #expect(kept(state(.all), .all, false), "asked for, and not under way yet")
        #expect(kept(state(.all), .waiting, false))
        #expect(kept(state(.waiting), .waiting, false))
        #expect(kept(state(.waiting), .all, true) && kept(state(.all, rolling: true), .all, true))
        #expect(!kept(state(.all, rolling: true), .waiting, false), "that take is over")
        #expect(!kept(state(.waiting), .all, false), "the order ended and nothing rolls")
        #expect(!kept(state(.all, nil), .all, true) && !kept(nil, .all, true))
    }

    @Test func theWordsNameTheCamerasAndNeverRunOn() {
        #expect(WatchGroupCopy.marked(3) == "Marca 3")
        #expect(WatchGroupCopy.card(minutes: 10, estimated: false) == "tarjeta <10 min")
        #expect(WatchGroupCopy.card(minutes: 3, estimated: true) == "¿tarjeta <3 min?")
        #expect(
            Set([20, 10, 5].map(WatchGroupCopy.battery)).count == 3, "each step is a new word to feel")
        #expect(WatchGroupCopy.doubt(.speed, ["C"], value: "30") == "C va a 30 fps")
        #expect(WatchGroupCopy.doubt(.speed, ["A", "B"]) == "A y B no van a los mismos fps")
        #expect(WatchGroupCopy.doubt(.mode, ["B"], value: "cámara lenta") == "B está en cámara lenta")
        #expect(WatchGroupCopy.doubt(.card, ["B"], value: "60 min") == "B no tiene tarjeta para 60 min")
        #expect(WatchGroupCopy.doubt(.color, ["A", "B", "C"]) == "A, B y C no graban con el mismo color")
        #expect(WatchGroupCopy.startedAnyway([]) == nil)
        #expect(WatchGroupCopy.startedAnyway(["B no contesta"]) == "Grabando, pero B no contesta")
        #expect(
            WatchGroupCopy.startedAnyway(["B no contesta", "C no está en vídeo"])
                == "Grabando, pero B no contesta. Hay más en el iPhone")
        for doubt in WatchGroupCopy.Doubt.allCases {
            let words = WatchGroupCopy.startedAnyway([WatchGroupCopy.doubt(doubt, ["A", "B", "C"]), "x"])
            #expect((words?.count ?? 0) <= 90, "it has to be read at a glance")
        }
    }
}

/// A mark on the link: it never takes the place of an order.
@MainActor @Suite(.inSpanish) struct WatchMarkLinkTests {
    private final class Timer: RelayWatchScheduled { func cancel() {} }
    private final class Clock: RelayWatchScheduler {
        func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any RelayWatchScheduled {
            Timer()
        }
    }

    @Test func aMarkOnItsWayNeverHoldsStopBackNorTheOtherWayAround() throws {
        var sent: [WatchRelayCommand] = []
        let wrist = RelayWatchReceiverOwner(
            codec: WatchRelayCodec(), scheduler: Clock(),
            send: { data, _, _ in
                if let command = try? RelayWatchEnvelope.decode(WatchRelayCommand.self, from: data) {
                    sent.append(command)
                }
            })
        let mark = WatchMark(elapsed: 1)
        wrist.send(.group(.mark(mark)))
        #expect(sent.isEmpty, "the phone is out of reach")
        wrist.activate(reachable: true)
        wrist.send(.group(.mark(mark)))
        #expect(!wrist.isSendingCommand)
        wrist.send(.group(.stopAll))
        #expect(sent == [.mark(mark), .stopAll])
        #expect(wrist.isSendingCommand)
        wrist.send(.group(.mark(mark)))
        wrist.send(.group(.startAll))
        #expect(sent == [.mark(mark), .stopAll, .mark(mark)], "one order at a time, as always")
        #expect(wrist.commandMessage == nil)
    }
}
