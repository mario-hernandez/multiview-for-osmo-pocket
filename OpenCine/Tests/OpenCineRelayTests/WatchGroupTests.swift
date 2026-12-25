import Foundation
import OpenCineRelay
import Testing

@Suite(.inSpanish) struct WatchGroupTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func camera(
        _ id: String, _ recording: Bool? = false, _ problem: WatchGroup.Problem? = nil,
        block: WatchGroup.Block? = nil
    ) -> WatchGroup.Camera {
        .init(id: id, name: "Osmo \(id)", recording: recording, problem: problem, batteryPercent: 80, block: block)
    }

    private func group(
        _ cameras: [WatchGroup.Camera], press: WatchGroup.Press = .all, missing: Bool = false,
        active: Bool = true, at sent: Date? = nil
    ) -> WatchGroup {
        WatchGroup(
            cameras: cameras, press: press, stops: cameras.contains { $0.recording == true },
            ready: cameras.count, canStartMissing: missing, phoneActive: active, sentAt: sent ?? now)
    }

    @Test func oneCameraStateNeverCarriesAGroupAndAGroupSurvivesTheWire() throws {
        let single = WatchRelayState(
            isRecording: false, timecode: "", media: "", cameraBatteryPercent: 50, cameraName: "One",
            connection: .connected, feedLive: true)
        let wire = try RelayWatchEnvelope.encode(single, kind: .state)
        #expect(!String(decoding: wire, as: UTF8.self).contains("group"), "deployed one-camera wire is unchanged")
        #expect(try RelayWatchEnvelope.decode(WatchRelayState.self, from: wire).group == nil)

        let sent = WatchRelayState(group: group([camera("A", true), camera("B", nil, .silent, block: .unknown)]))
        let back = try RelayWatchEnvelope.decode(
            WatchRelayState.self, from: RelayWatchEnvelope.encode(sent, kind: .state))
        #expect(back == sent)
        #expect(back.group?.cameras[1].problem == .silent)
        #expect(back.isRecording && back.connection == .connected)
        #expect(back.replacing(isRecording: false).group == back.group, "a reply never drops the cameras")
        #expect(WatchRelayState(group: group([])).connection == .noCamera)
    }

    @Test func everyOrderSurvivesTheCodecAndStartNeverBecomesStop() throws {
        let codec = WatchRelayCodec()
        for order in WatchGroupCommand.allCases {
            let wire = try RelayWatchEnvelope.encode(codec.command(.group(order)), kind: .command)
            let back = codec.action(try RelayWatchEnvelope.decode(WatchRelayCommand.self, from: wire))
            #expect(back == .group(order))
        }
        #expect(WatchGroupCommand.allCases.filter(\.stops) == [.stopAll, .stopReady])
        let live = WatchCommandFacts(isRecording: false, isBusy: false, isLive: true, isPhotography: false)
        #expect(WatchCommandPolicy.refusal(.group(.startAll), facts: live) == WatchCommandPolicy.unavailable)
    }

    @Test func anUnchangedGroupIsRepeatedOnlyAsAHeartbeat() {
        let first = group([camera("A", true)])
        let codec = WatchRelayCodec()
        func same(_ other: WatchGroup) -> Bool {
            codec.stateMatches(WatchRelayState(group: other), WatchRelayState(group: first))
        }
        #expect(same(group([camera("A", true)], at: now.addingTimeInterval(1))))
        #expect(!same(group([camera("A", true)], at: now.addingTimeInterval(WatchGroup.heartbeat))))
        #expect(!same(group([camera("A", false)])))
        #expect(!first.isStale(at: now.addingTimeInterval(8)), "one lost heartbeat is not silence")
        #expect(first.isStale(at: now.addingTimeInterval(10)))
    }

    @Test func theTakeCounterStaysPutWhileSecondsTick() {
        #expect(WatchGroup.rollingSince(seconds: [], previous: now, now: now) == nil)
        let start = WatchGroup.rollingSince(seconds: [0, 0], previous: nil, now: now)
        #expect(start == now, "no camera reports its length yet: the take starts now")
        for second in 1...30 {
            let at = now.addingTimeInterval(Double(second))
            #expect(WatchGroup.rollingSince(seconds: [second - 1, second], previous: start, now: at) == now)
            #expect(WatchGroup.rollingSince(seconds: [0], previous: start, now: at) == now)
        }
        let joined = WatchGroup.rollingSince(seconds: [90], previous: start, now: now)
        #expect(joined == now.addingTimeInterval(-90), "a take already running counts from its start")
    }

    @Test func eachEventIsFeltOnce() {
        var monitor = WatchGroupMonitor()
        func at(_ second: Double) -> Date { now.addingTimeInterval(second) }
        func see(_ cameras: [WatchGroup.Camera], _ second: Double, press: WatchGroup.Press = .all) -> [WatchGroupMonitor.Cue] {
            monitor.observe(group(cameras, press: press, at: at(second)), at: at(second))
        }
        #expect(see([camera("A"), camera("B")], 0).isEmpty)
        #expect(see([camera("A", true), camera("B")], 1, press: .waiting) == [.started])
        #expect(see([camera("A", true), camera("B", true)], 2).isEmpty)
        #expect(see([camera("A", true), camera("B", false, .stopped)], 3) == [.alarm("B se ha parado")])
        #expect(see([camera("A", true), camera("B", false, .stopped)], 4).isEmpty, "the same trouble rings once")
        #expect(see([camera("A", nil, .silent), camera("B", false, .stopped)], 5) == [.alarm("A no contesta")])
        #expect(see([camera("A", true), camera("B", true)], 6) == [.started], "A was only silent; B is what started")
        #expect(see([camera("A"), camera("B")], 7) == [.stopped])
    }

    @Test func openingTheWatchDuringATakeAnnouncesOnlyTrouble() {
        var monitor = WatchGroupMonitor()
        #expect(monitor.observe(group([camera("A", true), camera("B", false, .stopped)]), at: now) == [.alarm("B se ha parado")])
        var quiet = WatchGroupMonitor()
        #expect(quiet.observe(group([camera("A", true)]), at: now).isEmpty)
    }

    @Test func aStopThatLeavesACameraRollingIsSaid() {
        var monitor = WatchGroupMonitor()
        _ = monitor.observe(group([camera("A", true), camera("B", true)]), at: now)
        monitor.noteOrder(stops: true, at: now)
        #expect(monitor.observe(group([camera("A", true), camera("B", true)]), at: now).isEmpty, "the order is not under way yet")
        #expect(monitor.observe(group([camera("A"), camera("B", true)], press: .waiting), at: now).isEmpty)
        #expect(monitor.observe(group([camera("A"), camera("B", true)]), at: now) == [.stillRolling("B sigue grabando")])
        #expect(monitor.observe(group([camera("A"), camera("B", true)]), at: now).isEmpty)
        #expect(monitor.isWatching)
    }

    @Test func aCameraThatFallsSilentDuringTheStopMayStillRoll() {
        var monitor = WatchGroupMonitor()
        _ = monitor.observe(group([camera("A", true), camera("B", true), camera("C", true)]), at: now)
        monitor.noteOrder(stops: true, at: now)
        _ = monitor.observe(group([camera("A", true), camera("B", true), camera("C", nil)], press: .waiting), at: now)
        #expect(
            monitor.observe(group([camera("A"), camera("B"), camera("C", nil)]), at: now)
                == [.stillRolling("C no contesta: puede seguir grabando")])
        #expect(monitor.isWatching, "nobody has seen it stop")
        #expect(monitor.observe(group([camera("A"), camera("B"), camera("C")]), at: now).isEmpty)
        #expect(!monitor.isWatching)
    }

    @Test func aDeadCameraDoesNotMuteTheOthers() {
        var monitor = WatchGroupMonitor()
        _ = monitor.observe(group([camera("A", true), camera("B", true), camera("C", true)]), at: now)
        #expect(
            monitor.observe(group([camera("A", true), camera("B", true), camera("C", nil, .silent)]), at: now)
                == [.alarm("C no contesta")])
        #expect(monitor.observe(group([camera("A"), camera("B"), camera("C", nil, .silent)]), at: now) == [.stopped])
        #expect(monitor.observe(group([camera("A", true), camera("B", true), camera("C", nil, .silent)]), at: now) == [.started])
        #expect(
            monitor.observe(group([camera("A", true), camera("B", true), camera("C", true)]), at: now).isEmpty,
            "its return is not a new take")
    }

    @Test func aStartThatStartsNothingIsSaid() {
        var monitor = WatchGroupMonitor()
        func at(_ second: Double) -> Date { now.addingTimeInterval(second) }
        func see(_ press: WatchGroup.Press, _ second: Double, _ problem: WatchGroup.Problem? = nil) -> [WatchGroupMonitor.Cue] {
            monitor.observe(group([camera("A", false, problem)], press: press, at: at(second)), at: at(second))
        }
        _ = see(.all, 0)
        monitor.noteOrder(stops: false, at: at(0))
        #expect(see(.waiting, 1).isEmpty)
        #expect(see(.all, 9).isEmpty, "the cameras may still say it themselves")
        #expect(see(.all, 12) == [.notStarted])
        #expect(see(.all, 13).isEmpty)

        monitor.noteOrder(stops: false, at: at(20))
        _ = see(.waiting, 21)
        _ = see(.all, 29)
        #expect(see(.all, 30, .notStarted) == [.alarm("A no ha empezado")])
        #expect(see(.all, 34, .notStarted).isEmpty, "said once, by name")

        monitor.noteOrder(stops: true, at: at(40))
        monitor.forgetOrder()
        #expect(see(.waiting, 41).isEmpty)
        #expect(see(.all, 50).isEmpty, "a refused order leaves nothing behind")
    }

    @Test func aSilentPhoneRingsOnlyDuringATake() {
        func at(_ second: Double) -> Date { now.addingTimeInterval(second) }
        var idle = WatchGroupMonitor()
        for second in [0.0, 20, 40] { #expect(idle.observe(group([camera("A")]), at: at(second)).isEmpty) }

        var rolling = WatchGroupMonitor()
        _ = rolling.observe(group([camera("A", true)]), at: at(0))
        #expect(rolling.observe(group([camera("A", true)]), at: at(30)).isEmpty, "a watch that wakes up reads its old state first")
        #expect(rolling.observe(group([camera("A", true)], at: at(31)), at: at(31)).isEmpty)
        #expect(rolling.observe(group([camera("A", true)], at: at(31)), at: at(41)).isEmpty)
        #expect(rolling.observe(group([camera("A", true)], at: at(31)), at: at(46)) == [.lost])
        #expect(rolling.isLost)
        #expect(rolling.observe(group([camera("A", true)], at: at(31)), at: at(47)).isEmpty)
        #expect(rolling.observe(group([camera("A", true)], at: at(48)), at: at(48)).isEmpty)
        #expect(!rolling.isLost)
        #expect(
            rolling.observe(group([camera("A", true)], active: false, at: at(49)), at: at(49)) == [.lost],
            "the app left the screen: no need to wait")

        var asked = WatchGroupMonitor()
        _ = asked.observe(group([camera("A")]), at: at(0))
        asked.noteOrder(stops: false, at: at(1))
        _ = asked.observe(group([camera("A")]), at: at(10))
        #expect(asked.observe(group([camera("A")]), at: at(16)) == [.lost], "the start may have reached the cameras")
    }

    @Test func closingTheStageDuringATakeIsSaid() {
        var rolling = WatchGroupMonitor()
        _ = rolling.observe(group([camera("A", true)]), at: now)
        #expect(rolling.observe(nil, at: now) == [.closed])
        #expect(rolling.observe(nil, at: now).isEmpty)
        var idle = WatchGroupMonitor()
        _ = idle.observe(group([camera("A")]), at: now)
        #expect(idle.observe(nil, at: now).isEmpty)
    }

    @Test func aCameraWithoutDataIsNotAStoppedOne() {
        var monitor = WatchGroupMonitor()
        _ = monitor.observe(group([camera("A", true)]), at: now)
        #expect(monitor.observe(group([camera("A", nil)]), at: now).isEmpty)
        #expect(monitor.observe(group([camera("A", true)]), at: now).isEmpty)
    }
}

@MainActor @Suite(.inSpanish) struct WatchGroupOrderTests {
    private final class Timer: RelayWatchScheduled { func cancel() {} }
    private final class Clock: RelayWatchScheduler {
        var actions: [@MainActor () -> Void] = []
        func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any RelayWatchScheduled {
            actions.append(action)
            return Timer()
        }
    }

    @Test func anOrderWithoutAnswerIsSaidOnlyWithSeveralCameras() throws {
        let clock = Clock()
        let wrist = RelayWatchReceiverOwner(codec: WatchRelayCodec(), scheduler: clock, send: { _, _, _ in })
        wrist.activate(reachable: true)
        func receive(_ state: WatchRelayState) throws {
            wrist.receive(try RelayWatchEnvelope.encode(state, kind: .state), source: wrist.source)
        }
        try receive(
            WatchRelayState(
                isRecording: true, timecode: "", media: "", cameraBatteryPercent: 50, cameraName: "One",
                connection: .connected, feedLive: true))
        wrist.send(.toggleRecord)
        clock.actions[0]()
        #expect(wrist.commandMessage == nil, "one camera keeps its behavior")

        try receive(WatchRelayState(group: WatchGroup(
            cameras: [.init(id: "A", name: "A", recording: true)], press: .all, stops: true, ready: 1, sentAt: Date())))
        wrist.send(.group(.stopAll))
        clock.actions[1]()
        #expect(wrist.commandMessage == WatchGroupCopy.noAnswer)
        wrist.send(.group(.stopAll))
        #expect(wrist.commandMessage == nil)
        wrist.acceptReachability(false, source: wrist.source)
        #expect(wrist.commandMessage == WatchGroupCopy.noAnswer, "the link fell with the order on its way")
    }

    @Test func aLateStateNeverCoversANewerOne() throws {
        let wrist = RelayWatchReceiverOwner(codec: WatchRelayCodec(), scheduler: Clock(), send: { _, _, _ in })
        wrist.activate(reachable: true)
        func deliver(_ recording: Bool, sent: Date) throws {
            let group = WatchGroup(
                cameras: [.init(id: "A", name: "A", recording: recording)], press: .all, stops: recording, ready: 1,
                sentAt: sent)
            wrist.receive(
                try RelayWatchEnvelope.encode(WatchRelayState(group: group), kind: .state), source: wrist.source)
        }
        let now = Date()
        try deliver(true, sent: now)
        try deliver(false, sent: now.addingTimeInterval(-1))
        #expect(wrist.state?.group?.anyRecording == true, "the background path delivers late")
        try deliver(false, sent: now.addingTimeInterval(1))
        #expect(wrist.state?.group?.anyRecording == false)
    }

    @Test func anOrderThatArrivedStandsAfterTheLinkChanged() throws {
        let phone = RelayWatchPhoneOwner<WatchRelayCodec, Data>(
            codec: WatchRelayCodec(),
            policy: .init(
                pacing: .init(
                    profiles: [.init(maximumWidth: 416, qualityPercent: 42)], roundTripThresholds: [],
                    initialIndex: 0, initialRoundTripHint: 0.1, maximumSampleSeconds: 5),
                stateDelivery: .contextAndMessage, releasesOutstandingOnRetirement: false),
            now: { 0 }, send: { _, _, _ in }, encode: { _, _ in nil })
        var orders: [RelayWatchAction] = []
        phone.onCommand = { action in
            orders.append(action)
            return WatchCommandResult(accepted: true, isRecording: false, error: nil)
        }
        phone.acceptLink(activated: true, reachable: true)
        let old = phone.source
        phone.acceptLink(activated: true, reachable: false)
        func accepted(_ command: WatchRelayCommand) throws -> Bool {
            let reply = phone.receiveCommand(try RelayWatchEnvelope.encode(command, kind: .command), source: old)
            return try RelayWatchEnvelope.decode(WatchCommandResult.self, from: reply).accepted
        }
        #expect(try accepted(.stopAll))
        #expect(try !accepted(.toggleRecord), "one camera's toggle still needs the window it was shown in")
        #expect(orders == [.group(.stopAll)])
        phone.close()
        #expect(try !accepted(.stopAll))
    }
}
