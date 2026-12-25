import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import Testing

/// A camera lost during a take comes back by itself: over the shared network, one at a time, as
/// itself, and never through Bluetooth, which would select a shooting mode on a rolling camera.
@MainActor @Suite struct MultiviewRetryTests {
    /// Three cameras that record, on a stage that keeps trying.
    @available(macOS 14, *)
    private func rolling(_ names: [String] = ["Camera A", "Camera B", "Camera C"]) async throws
        -> TakeStage
    {
        let stage = TakeStage()
        stage.coordinator.keepsTryingDuringTake = true
        await stage.open(names)
        try await stage.second(names.map { _ in true })
        #expect(stage.coordinator.recordWatch.isWatching)
        return stage
    }

    /// `count` seconds in which the cameras say this, each with the stage at rest before the next.
    @available(macOS 14, *)
    private func seconds(_ count: Int, on stage: TakeStage, _ recording: [Bool?] = []) async throws {
        for _ in 0..<count {
            await settle()
            try await stage.second(recording)
        }
        await settle()
    }

    /// Lets whatever was started run until it waits for the clock.
    private func settle() async { for _ in 0..<60 { await Task.yield() } }

    /// The stage gives up on `slot`'s camera, which has left the network.
    @available(macOS 14, *)
    private func lose(_ slot: Int, _ stage: TakeStage) {
        stage.links[slot].answering = [:]
        stage.links[slot].repairStep = { _ in .waitForOperator("Lost") }
    }

    /// `slot`'s camera is where it was again.
    @available(macOS 14, *)
    private func bringBack(_ slot: Int, at address: String? = nil, _ stage: TakeStage) {
        guard let camera = stage.coordinator.members[slot].camera else { return }
        stage.links[slot].repairStep = { _ in .healthy }
        stage.links[slot].place(camera, at: address ?? "192.168.1.1\(slot + 1)")
    }

    @available(macOS 14, *)
    private func isBack(_ slot: Int, _ stage: TakeStage) -> Bool {
        let member = stage.coordinator.members[slot]
        return member.publishing && member.failureMessage == nil && !member.budget.exhausted
    }

    @available(macOS 14, *)
    private func tileText(_ slot: Int, _ stage: TakeStage) -> String? {
        stage.coordinator.tile(slot, MultiviewTileReadings(name: "Camera", hasPicture: false))?
            .status?.text
    }

    @available(macOS 14, *)
    @Test func theNetworkGoesForTwoMinutesAndEveryCameraComesBackUntouched() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        let paired = stage.commissioner.connects.count
        stage.path.addresses[false] = nil
        try await seconds(120, on: stage)
        for slot in 0..<3 {
            #expect(c.members[slot].failureMessage == MultiviewCopy.sharedNetworkLost)
            #expect(stage.links[slot].opens.count == 1, "nothing is opened without a network")
            #expect(tileText(slot, stage) == MultiviewRetryCopy.noNetwork)
        }

        stage.path.addresses[false] = "192.168.1.10"
        try await seconds(4, on: stage)
        for slot in 0..<3 {
            #expect(isBack(slot, stage))
            #expect(stage.links[slot].opens.count == 2)
            #expect(stage.links[slot].opens.last?.address == "192.168.1.1\(slot + 1)")
            #expect(
                stage.links[slot].opens.last?.expecting == c.members[slot].identity,
                "only the same camera opens in its tile")
        }
        #expect(c.retry.searches.isEmpty)
        #expect(stage.commissioner.connects.count == paired, "nothing went over Bluetooth")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraAwayForFiveMinutesComesBackWithinAMinute() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        let paired = stage.commissioner.connects.count
        let probed = stage.links[2].probes.count
        lose(2, stage)
        try await seconds(300, on: stage, [true, true, nil])
        #expect(!isBack(2, stage))
        #expect(stage.links[2].opens.count == 1, "a camera that is not there opens no session")
        let asked = stage.links[2].probes.dropFirst(probed)
        #expect(asked.filter { $0 == "192.168.1.13" }.count <= 9, "a short question now and then")
        #expect(asked.contains("192.168.1.14"), "one look in three searches the whole network")
        #expect(!asked.contains("192.168.1.11"), "never where another camera is")
        #expect(tileText(2, stage)?.contains("next try in") == true)
        for slot in 0..<2 { #expect(stage.links[slot].opens.count == 1, "the others are not touched") }

        bringBack(2, stage)
        try await seconds(61, on: stage, [true, true, nil])
        #expect(isBack(2, stage))
        #expect(stage.commissioner.connects.count == paired)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraWithANewAddressIsFoundByTheSearch() async throws {
        let stage = try await rolling()
        lose(2, stage)
        try await seconds(8, on: stage, [true, true, nil])
        bringBack(2, at: "192.168.1.14", stage)
        try await seconds(75, on: stage, [true, true, nil])
        #expect(isBack(2, stage))
        #expect(stage.coordinator.members[2].controlHost == "192.168.1.14")
        stage.coordinator.stop()
    }

    @available(macOS 14, *)
    @Test func anotherCameraIsNeverTakenForTheLostOne() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(2, stage)
        try await seconds(8, on: stage, [true, true, nil])
        stage.links[2].place(FakeStationCamera(name: "Camera Z"), at: "192.168.1.14")
        try await seconds(82, on: stage, [true, true, nil])
        #expect(!isBack(2, stage))
        #expect(stage.links[2].opens.count > 1, "the search did meet the other one")
        #expect(stage.links[2].opens.allSatisfy { $0.expecting == c.members[2].identity })
        #expect(c.members[2].address == "192.168.1.13", "its own address is kept")
        bringBack(2, stage)
        try await seconds(61, on: stage, [true, true, nil])
        #expect(isBack(2, stage))
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aPhoneThatComesBackFromAnotherNetworkLooksAtOnce() async throws {
        let stage = try await rolling()
        lose(2, stage)
        // Past its fourth look: the next one is a minute away.
        try await seconds(140, on: stage, [true, true, nil])
        bringBack(2, stage)
        // It went from one known network to another, so it never read as being off them.
        stage.path.addresses[false] = "192.168.1.9"
        try await seconds(3, on: stage, [true, true, nil])
        #expect(isBack(2, stage))
        stage.coordinator.stop()
    }

    @available(macOS 14, *)
    @Test func twoLostCamerasGoOneAtATime() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(1, stage)
        lose(2, stage)
        try await seconds(8, on: stage, [true, nil, nil])
        #expect(c.members[1].failureMessage != nil && c.members[2].failureMessage != nil)
        bringBack(1, stage)
        bringBack(2, stage)
        let gate = FakeGate()
        stage.links[1].openGate = gate
        let probed = stage.links[2].probes.count
        try await seconds(20, on: stage, [true, nil, nil])
        #expect(gate.waiting == 1, "B is being opened")
        #expect(c.retry.searches[stage.entry(1)] == .now)
        #expect(stage.links[2].probes.count == probed, "C waits for its turn")
        gate.open()
        try await seconds(3, on: stage, [true, nil, nil])
        #expect(isBack(1, stage) && isBack(2, stage))
        c.stop()
    }

    /// It comes back over the network: nearby discovery has nothing to do, and rests in a take.
    @available(macOS 14, *)
    @Test func openingALostCameraDoesNotWakeDiscovery() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(1, stage)
        try await seconds(8, on: stage, [true, nil, true])
        #expect(c.members[1].failureMessage != nil)
        await stage.until { !stage.scanner.scanning }
        bringBack(1, stage)
        let gate = FakeGate()
        stage.links[1].openGate = gate
        try await seconds(20, on: stage, [true, nil, true])
        #expect(gate.waiting == 1, "B is being opened")
        #expect(!stage.scanner.scanning)
        gate.open()
        try await seconds(3, on: stage, [true, nil, true])
        #expect(isBack(1, stage))
        c.stop()
    }

    @available(macOS 14, *)
    @Test func outsideATakeALostCameraWaitsForTheOperatorAsBefore() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        c.keepsTryingDuringTake = true
        await stage.open()
        lose(2, stage)
        let probed = stage.links[2].probes.count
        try await seconds(120, on: stage, [false, false, nil])
        #expect(stage.links[2].probes.count == probed)
        #expect(tileText(2, stage) == "Connection failed · Options")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func dismissingTheAlarmDoesNotEndTheSearch() async throws {
        let stage = try await rolling(["Camera A"])
        let c = stage.coordinator
        lose(0, stage)
        try await seconds(10, on: stage, [nil])
        #expect(c.recordAlerts.map(\.problem) == [.silent])
        c.acknowledgeRecordAlert(stage.entry(0))
        #expect(!c.recordWatch.isWatching, "the alarm forgets the camera")
        try await seconds(120, on: stage, [nil])
        #expect(!isBack(0, stage))
        bringBack(0, stage)
        try await seconds(61, on: stage, [nil])
        #expect(isBack(0, stage), "the search does not")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theSearchEndsTenMinutesAfterTheTake() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(2, stage)
        try await seconds(10, on: stage, [true, true, nil])
        c.acknowledgeRecordAlert(stage.entry(2))
        // The operator stops the two that answer.
        for _ in 0..<2 {
            for slot in 0..<2 { stage.host.liveViewStops[slot] = stage.clock.date }
            try await seconds(1, on: stage, [false, false, nil])
        }
        #expect(!c.recordWatch.isWatching)
        try await seconds(540, on: stage, [false, false, nil])
        #expect(c.retry.searches[stage.entry(2)] != nil, "nine minutes later it is still looked for")
        try await seconds(70, on: stage, [false, false, nil])
        #expect(c.retry.searches.isEmpty)
        let probed = stage.links[2].probes.count
        try await seconds(130, on: stage, [false, false, nil])
        #expect(stage.links[2].probes.count == probed)
        #expect(tileText(2, stage) == "Connection failed · Options")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func removingTheCameraEndsItsSearch() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(2, stage)
        try await seconds(8, on: stage, [true, true, nil])
        #expect(c.retry.searches[stage.entry(2)] != nil)
        #expect(c.remove(slot: 2))
        #expect(c.retry.searches.isEmpty)
        let probed = stage.links[2].probes.count
        try await seconds(70, on: stage, [true, true])
        #expect(stage.links[2].probes.count == probed)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func stoppingTheStageEndsALookUnderWay() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(2, stage)
        try await seconds(8, on: stage, [true, true, nil])
        bringBack(2, stage)
        let gate = FakeGate()
        stage.links[2].openGate = gate
        try await seconds(12, on: stage, [true, true, nil])
        #expect(gate.waiting == 1)
        c.stop()
        #expect(c.retry == MultiviewRetryState())
        gate.open()
        await settle()
        #expect(!c.members[2].publishing)
        #expect(c.retry == MultiviewRetryState())
    }

    @available(macOS 14, *)
    @Test func reconnectDuringATakeNeverUsesBluetoothAndSaysWhy() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        let paired = stage.commissioner.connects.count
        lose(2, stage)
        try await seconds(8, on: stage, [true, true, nil])
        let pressed = Task { await c.reconnect(slot: 2) }
        try await seconds(5, on: stage, [true, true, nil])  // two passes, three seconds apart
        await pressed.value
        #expect(stage.links[2].opens.count == 2, "the network is tried at once")
        #expect(stage.commissioner.connects.count == paired)
        #expect(c.members[2].failureMessage == MultiviewRetryCopy.setupRefused)
        try await seconds(1, on: stage, [true, true, nil])
        #expect(tileText(2, stage)?.contains("only over Wi-Fi") == true)

        await c.tryExperimentalNetwork(slot: 2)
        #expect(stage.commissioner.connects.count == paired)
        #expect(c.members[2].camera != nil, "the camera keeps its tile")
        bringBack(2, stage)
        try await seconds(61, on: stage, [true, true, nil])
        #expect(isBack(2, stage), "and it is still looked for")
        c.stop()
    }

    /// The router restarted and this phone went to another network it knows. Setting a camera up
    /// brought it back; during a take that is refused, and Reconnect still has to.
    @available(macOS 14, *)
    @Test func reconnectDuringATakeTakesThePhoneBackToItsNetwork() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        for slot in 0..<3 { lose(slot, stage) }
        stage.path.addresses[false] = "192.168.7.10"
        try await seconds(8, on: stage)
        let joined = stage.path.joins.count
        let paired = stage.commissioner.connects.count
        let pressed = Task { await c.reconnect(slot: 0) }
        try await seconds(5, on: stage)  // two passes, three seconds apart
        await pressed.value
        #expect(stage.path.joins.count == joined + 1)
        #expect(stage.path.joins.last?.ssid == "Test network")
        #expect(stage.commissioner.connects.count == paired, "the cameras are sent nothing")
        #expect(c.members[0].failureMessage == MultiviewRetryCopy.setupRefused)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraLastHeardRecordingIsNotSetUpAgainAfterTheOthersStop() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        let paired = stage.commissioner.connects.count
        lose(1, stage)
        lose(2, stage)
        // B says that it stopped, and the operator has seen it. C goes silent while it records.
        try await seconds(3, on: stage, [true, false, true])
        #expect(c.recordAlerts.map(\.problem) == [.stopped])
        c.acknowledgeRecordAlert(stage.entry(1))
        try await seconds(8, on: stage, [true, nil, nil])
        #expect(c.recordAlerts.map(\.entry) == [stage.entry(2)])
        c.acknowledgeRecordAlert(stage.entry(2))
        for _ in 0..<2 {
            stage.host.liveViewStops[0] = stage.clock.date
            try await seconds(1, on: stage, [false, nil, nil])
        }
        let silent = Task { await c.reconnect(slot: 2) }
        try await seconds(5, on: stage, [false, nil, nil])
        await silent.value
        #expect(stage.commissioner.connects.count == paired)
        #expect(c.members[2].failureMessage == MultiviewRetryCopy.setupRefused)

        let stopped = Task { await c.reconnect(slot: 1) }
        try await seconds(12, on: stage, [false, nil, nil])  // it is looked for twice, and set up
        await stopped.value
        #expect(stage.commissioner.connects.count == paired + 1, "B is set up again, as before")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theRefusalLeavesTheTileWithTheTake() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(1, stage)
        // B stopped by itself, said so, and is lost while the others go on.
        try await seconds(3, on: stage, [true, false, true])
        c.acknowledgeRecordAlert(stage.entry(1))
        try await seconds(7, on: stage, [true, nil, true])
        let pressed = Task { await c.reconnect(slot: 1) }
        try await seconds(5, on: stage, [true, nil, true])
        await pressed.value
        #expect(c.members[1].failureMessage == MultiviewRetryCopy.setupRefused)
        for _ in 0..<2 {
            for slot in [0, 2] { stage.host.liveViewStops[slot] = stage.clock.date }
            try await seconds(1, on: stage, [false, nil, false])
        }
        #expect(c.members[1].failureMessage == MultiviewCopy.couldNotRestore, "Reconnect works now")
        #expect(tileText(1, stage)?.contains("only over Wi-Fi") == false)
        #expect(tileText(1, stage)?.contains("next try in") == true, "it is still looked for")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraThatStillAnswersKeepsItsLink() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        // Its picture is lost for good, but it answers and can be stopped.
        stage.links[2].repairStep = { _ in .waitForOperator("No picture") }
        try await seconds(90, on: stage, [true, true, true])
        #expect(stage.links[2].opens.count == 1)
        #expect(c.members[2].failureMessage == "No picture")
        #expect(tileText(2, stage) == "Connection failed · Options")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func linksThatOutliveTheNetworkGoOnWithoutBeingOpenedAgain() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        stage.path.addresses[false] = nil
        try await seconds(60, on: stage)
        #expect(c.members[0].failureMessage == MultiviewCopy.sharedNetworkLost)
        stage.path.addresses[false] = "192.168.1.10"
        try await seconds(2, on: stage, [true, true, true])
        for slot in 0..<3 {
            #expect(isBack(slot, stage))
            #expect(stage.links[slot].opens.count == 1, "the camera spoke first: nothing to open")
        }
        c.stop()
    }

    @available(macOS 14, *)
    @Test func anOrderToRecordGoesFirst() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(2, stage)
        try await seconds(8, on: stage, [true, true, nil])
        bringBack(2, stage)
        let probed = stage.links[2].probes.count
        c.members[0].recordingBusy = true
        try await seconds(30, on: stage, [true, true, nil])
        #expect(stage.links[2].probes.count == probed, "the network is left to the order")
        c.members[0].recordingBusy = false
        try await seconds(2, on: stage, [true, true, nil])
        #expect(isBack(2, stage))
        c.stop()
    }

    /// The question may stay open for a while with someone in front of the camera: a look that
    /// starts under it would close it.
    @available(macOS 14, *)
    @Test func theLooksStandAsideWhileTheQuestionIsRead() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(2, stage)
        try await seconds(8, on: stage, [true, true, nil])
        bringBack(2, stage)
        let asked = c.recordContext(slot: nil)
        _ = asked.press.warnings(asked.plan)
        try await seconds(25, on: stage, [true, true, nil])
        #expect(!isBack(2, stage))
        try await seconds(8, on: stage, [true, true, nil])
        #expect(isBack(2, stage), "and then they go on")
        c.stop()
    }

    /// The look had already begun when Stop was pressed. C is not there before it nor during it:
    /// the question on screen is still the same one.
    @available(macOS 14, *)
    @Test func aLookUnderWayDoesNotChangeTheQuestion() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        lose(2, stage)
        try await seconds(8, on: stage, [true, true, nil])
        // Its session went with its link.
        stage.links[2].snapshot = CameraSnapshot(session: stage.links[2].fakeSession.id)
        let asked = c.recordContext(slot: nil)
        #expect(asked.stopping)
        #expect(asked.subset?.targets.count == 2)
        #expect(asked.blockers.count == 1)
        #expect(asked.blockers.first?.contains("not connected") == true)
        bringBack(2, stage)
        let gate = FakeGate()
        stage.links[2].openGate = gate
        try await seconds(12, on: stage, [true, true, nil])
        #expect(gate.waiting == 1, "C is being opened")
        #expect(c.members[2].connecting)
        #expect(c.recordContext(slot: nil) == asked)
        gate.open()
        c.stop()
    }

    @available(macOS 14, *)
    @Test func withTheOptionOffNothingChanges() async throws {
        let stage = try await rolling()
        let c = stage.coordinator
        c.keepsTryingDuringTake = false
        let paired = stage.commissioner.connects.count
        lose(2, stage)
        let probed = stage.links[2].probes.count
        try await seconds(120, on: stage, [true, true, nil])
        #expect(stage.links[2].probes.count == probed)
        #expect(tileText(2, stage) == "Connection failed · Options")
        let pressed = Task { await c.reconnect(slot: 2) }
        try await seconds(12, on: stage, [true, true, nil])
        await pressed.value
        #expect(stage.commissioner.connects.count == paired + 1, "Reconnect sets it up as it did")
        c.stop()
    }
}
