import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import Testing

/// «Go on as last time»: one press for the last shoot's network and cameras, ninety seconds at
/// most, naming who is missing, and never a setup for a camera that may still be recording.
@MainActor @Suite struct MultiviewLastShootTests {
    let bodies = ["Camera A", "Camera B", "Camera C"].map { FakeStationCamera(name: $0) }

    /// A stage saved with the three cameras. `returned` false is an app that died with them on;
    /// `left` is what each was doing when the stage closed.
    private func saved(returned: Bool = true, left: [Bool?] = [nil, nil, nil])
        -> MultiviewStageJournal.Stage
    {
        MultiviewStageJournal.Stage(
            ssid: "Studio", hotspot: false, layout: "2 × 2 grid", focusedIndex: 0,
            cameras: bodies.enumerated().map { slot, body in
                MultiviewStageJournal.Camera(
                    slot: slot, id: body.id, name: body.name, identity: body.identity,
                    address: "192.168.1.1\(slot + 1)", experimental: false, lutEnabled: true,
                    leftRecording: left[slot])
            }, returnedToCameraWiFi: returned)
    }

    /// A stage that has just appeared, with its scanner running and nothing pressed.
    @available(macOS 14, *)
    private func appeared(returned: Bool = true, left: [Bool?] = [nil, nil, nil]) async -> TakeStage {
        let stage = TakeStage(saved: saved(returned: returned, left: left))
        stage.lastNetwork = MultiviewSavedNetwork(ssid: "Studio", hotspot: false)
        stage.passwords["Studio"] = "test-password"
        #expect(stage.coordinator.screenAppeared(startsSession: true), "a new stage asks for its network")
        await stage.until { stage.scanner.scanning }
        return stage
    }

    /// Camera `slot` is switched on nearby and will answer on the network at its usual address.
    @available(macOS 14, *)
    private func switchOn(_ slot: Int, _ stage: TakeStage) {
        stage.links[slot].place(bodies[slot], at: "192.168.1.1\(slot + 1)")
        stage.scanner.see(bodies[slot])
    }

    /// Lets whatever was started run until it waits for the clock.
    private func settle() async { for _ in 0..<150 { await Task.yield() } }

    @available(macOS 14, *)
    private func seconds(_ count: Int, on stage: TakeStage) async throws {
        for _ in 0..<count {
            await settle()
            try await stage.clock.waitForSleeps(1)
            stage.clock.advance(by: .seconds(1))
        }
        await settle()
    }

    /// The same, with the cameras saying this each second.
    @available(macOS 14, *)
    private func seconds(_ count: Int, on stage: TakeStage, saying recording: [Bool?]) async throws {
        for _ in 0..<count {
            await settle()
            try await stage.second(recording)
        }
        await settle()
    }

    @available(macOS 14, *)
    private func statuses(_ stage: TakeStage) -> [MultiviewLastShootState.Camera.Status] {
        stage.coordinator.lastShootCameras.map(\.status)
    }

    @available(macOS 14, *)
    @Test func theCardIsOfferedOnlyWithANetworkAndCamerasAndNothingStartsByItself() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        #expect(c.offersLastShoot)
        #expect(c.lastShootNetwork?.ssid == "Studio")
        #expect(c.lastShootCameras.map(\.letter) == ["A", "B", "C"])
        #expect(c.lastShootCameras.map(\.name) == bodies.map(\.name))
        #expect(!c.lastShootMayBeRecording)
        for slot in 0..<3 { switchOn(slot, stage) }
        try await seconds(5, on: stage)
        #expect(stage.path.joins.isEmpty, "no network is joined without a press")
        #expect(stage.commissioner.connects.isEmpty)
        #expect(statuses(stage) == [.waiting, .waiting, .waiting])
        stage.lastNetwork = nil
        #expect(!c.offersLastShoot, "without a saved network, the wizard")
        c.stop()

        let new = TakeStage()
        new.lastNetwork = MultiviewSavedNetwork(ssid: "Studio", hotspot: false)
        _ = new.coordinator.screenAppeared(startsSession: true)
        #expect(!new.coordinator.offersLastShoot, "nor without cameras to bring back")
        new.coordinator.stop()
    }

    @available(macOS 14, *)
    @Test func onePressBringsTheNetworkAndTheThreeCameras() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        for slot in 0..<3 { switchOn(slot, stage) }
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .back] }
        #expect(
            stage.path.joins.allSatisfy {
                $0 == StationNetwork(ssid: "Studio", password: "test-password", hotspot: false)
            })
        #expect(c.members.prefix(3).compactMap { $0.camera } == bodies, "each in its own tile")
        #expect(stage.commissioner.connects.count == 3, "as Reconnect last cameras brings them")
        #expect(c.lastShootProblem == nil)
        try await seconds(2, on: stage)
        #expect(c.lastShoot.step == .ended)
        #expect(!c.offersLastShoot)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraSwitchedOnLaterComesInByItself() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        switchOn(0, stage)
        switchOn(1, stage)
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .waiting] }
        try await seconds(30, on: stage)
        #expect(c.lastShoot.step == .looking)
        switchOn(2, stage)
        try await seconds(3, on: stage)
        #expect(statuses(stage) == [.back, .back, .back])
        #expect(c.lastShoot.step == .ended)
        c.stop()
    }

    /// The app died during a take: A and B come back recording, and C is switched on later. Nearby
    /// discovery, which rests during a take, has to see it.
    @available(macOS 14, *)
    @Test func aCameraSwitchedOnLaterComesInWhileTheOthersRecord() async throws {
        let stage = await appeared(returned: false)
        let c = stage.coordinator
        switchOn(0, stage)
        switchOn(1, stage)
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .waiting] }
        try await seconds(10, on: stage, saying: [true, true])
        #expect(c.recordWatch.isWatching)
        #expect(c.lastShoot.step == .looking)
        #expect(stage.scanner.scanning, "the card says that it is looking for C")
        switchOn(2, stage)
        try await seconds(3, on: stage, saying: [true, true])
        #expect(statuses(stage) == [.back, .back, .back])
        #expect(c.lastShoot.step == .ended)
        try await seconds(2, on: stage, saying: [true, true, true])
        #expect(!stage.scanner.scanning, "with nobody to look for, it rests")
        c.stop()
    }

    /// One camera was set up alone since the last shoot, over this phone's hotspot.
    @available(macOS 14, *)
    @Test func theNetworkIsTheOneOfTheShootAndNotTheLastOneSaved() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        let hotspot = MultiviewSavedNetwork(ssid: "Phone", hotspot: true)
        stage.lastNetwork = hotspot
        stage.passwords["Phone"] = "other-password"
        #expect(c.lastShootNetwork == MultiviewSavedNetwork(ssid: "Studio", hotspot: false))
        stage.passwords["Studio"] = nil
        #expect(c.lastShootNetwork == hotspot, "without its password it cannot be joined")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func afterNinetySecondsItNamesTheCameraThatIsMissing() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        switchOn(0, stage)
        switchOn(1, stage)
        c.resumeLastShoot()
        try await seconds(80, on: stage)
        #expect(c.lastShoot.step == .looking)
        #expect(c.lastShootProblem == nil)
        try await seconds(12, on: stage)
        #expect(c.lastShoot.step == .ended)
        #expect(statuses(stage) == [.back, .back, .missing])
        #expect(c.lastShootProblem?.hasPrefix("C ") == true, "it says which one")
        #expect(!c.canChangeLastShootNetwork, "cameras on the stage lock the network")

        // It is switched on now. Nothing takes it until the operator presses again.
        switchOn(2, stage)
        try await seconds(5, on: stage)
        #expect(stage.commissioner.connects.count == 2)
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .back] }
        #expect(stage.commissioner.connects.count == 3, "the ones that are here are not touched")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aNetworkThatFailsSaysSoAndLeavesTheCamerasAlone() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        for slot in 0..<3 { switchOn(slot, stage) }
        stage.path.joinError = FakeMultiviewFailure("That network is not here.")
        c.resumeLastShoot()
        await stage.until { c.lastShoot.step == .ended }
        #expect(c.lastShootProblem == "That network is not here.")
        #expect(c.canChangeLastShootNetwork)
        #expect(c.offersLastShoot)
        #expect(stage.commissioner.connects.isEmpty)
        await settle()

        stage.path.joinError = nil
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .back] }
        c.stop()
    }

    @available(macOS 14, *)
    @Test func closingHalfwayBringsNothingBack() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        for slot in 0..<3 { switchOn(slot, stage) }
        let gate = FakeGate()
        stage.path.joinGate = gate
        c.resumeLastShoot()
        await stage.until { gate.waiting == 1 }
        #expect(c.lastShoot.step == .joining)
        #expect(await c.closeStage())
        gate.open()
        await settle()
        #expect(c.lastShoot == MultiviewLastShootState())
        #expect(stage.commissioner.connects.isEmpty)
        #expect(c.members.allSatisfy { $0.camera == nil })
    }

    @available(macOS 14, *)
    @Test func leavingTheCardLooksForNobodyElse() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        switchOn(0, stage)
        c.resumeLastShoot()
        await stage.until { self.statuses(stage).first == .back }
        c.leaveLastShoot()
        switchOn(1, stage)
        try await seconds(5, on: stage)
        #expect(stage.commissioner.connects.count == 1)
        #expect(c.members[0].publishing, "the one that came in stays")
        c.stop()
    }

    /// The search has not left yet when the card is pressed again: the press is not lost.
    @available(macOS 14, *)
    @Test func aPressWhileTheSearchIsLeavingKeepsItLooking() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        switchOn(0, stage)
        c.resumeLastShoot()
        await stage.until { self.statuses(stage).first == .back }
        c.leaveLastShoot()
        c.resumeLastShoot()
        switchOn(1, stage)
        switchOn(2, stage)
        try await seconds(3, on: stage)
        #expect(statuses(stage) == [.back, .back, .back])
        c.stop()
    }

    @available(macOS 14, *)
    @Test func camerasLeftOnComeBackOverTheNetworkWithoutAnyOrder() async throws {
        let stage = await appeared(returned: false)
        let c = stage.coordinator
        #expect(c.lastShootMayBeRecording)
        for slot in 0..<3 { switchOn(slot, stage) }
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .back] }
        #expect(stage.commissioner.connects.isEmpty, "no setup, so no Video mode")
        for slot in 0..<3 {
            #expect(stage.links[slot].opens.map(\.address) == ["192.168.1.1\(slot + 1)"])
            #expect(stage.links[slot].opens.first?.expecting == bodies[slot].identity)
        }
        await stage.report([true, true, true])
        try await seconds(3, on: stage)
        #expect(c.recordWatch.isWatching, "the take is followed again")
        for slot in 0..<3 { #expect(await stage.links[slot].fakeSession.wire.isEmpty) }
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraThatMayBeRecordingIsSetUpOnlyWhenTheOperatorSaysSo() async throws {
        let stage = await appeared(returned: false)
        let c = stage.coordinator
        switchOn(0, stage)
        stage.scanner.see(bodies[1])  // near, and not on the network
        c.resumeLastShoot()
        await stage.until { self.statuses(stage).prefix(2) == [.back, .unanswered] }
        try await seconds(95, on: stage)
        #expect(stage.commissioner.connects.isEmpty)
        #expect(statuses(stage) == [.back, .unanswered, .missing])
        #expect(c.members[1].failureMessage == MultiviewLastShootCopy.unansweredTile)
        #expect(c.lastShootProblem?.contains("may still be recording") == true)

        stage.links[1].place(bodies[1], at: "192.168.1.12")
        c.connectUnansweredCameras()
        await stage.until { self.statuses(stage).prefix(2) == [.back, .back] }
        #expect(stage.commissioner.connects == [bodies[1].id], "only the one that was looked at")
        #expect(c.members[1].camera == bodies[1])
        c.stop()
    }

    /// B and C did not answer. B came back by itself, recording, before the operator went to look
    /// at C: the press is about C alone.
    @available(macOS 14, *)
    @Test func aCameraThatCameBackByItselfIsNotSetUpWithTheOneThatWasLookedAt() async throws {
        let stage = await appeared(returned: false)
        let c = stage.coordinator
        c.keepsTryingDuringTake = true
        switchOn(0, stage)
        for slot in 1...2 { stage.scanner.see(bodies[slot]) }  // near, and not on the network
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .unanswered, .unanswered] }

        stage.links[1].place(bodies[1], at: "192.168.1.12")
        try await seconds(45, on: stage, saying: [true])
        #expect(statuses(stage) == [.back, .back, .unanswered])
        #expect(c.lastShoot.unanswered == [bodies[2].id])
        stage.links[2].place(bodies[2], at: "192.168.1.13")
        c.connectUnansweredCameras()
        await stage.until { self.statuses(stage) == [.back, .back, .back] }
        #expect(stage.commissioner.connects == [bodies[2].id], "B may be recording")
        #expect(c.members[1].publishing)
        #expect(stage.links[1].opens.count == 1, "its link is not touched")
        c.stop()
    }

    /// C loses the Wi-Fi during the take, goes on recording and is taken off its tile. The button
    /// that brings the last cameras back must not select Video mode on it.
    @available(macOS 14, *)
    @Test func aCameraTakenOffWhileItRecordsIsOnlyLookedForOverTheNetwork() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        c.keepsTryingDuringTake = true
        for slot in 0..<3 { switchOn(slot, stage) }
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .back] }
        try await seconds(2, on: stage, saying: [true, true, true])
        stage.links[2].answering = [:]
        stage.links[2].repairStep = { _ in .waitForOperator("Lost") }
        try await seconds(8, on: stage, saying: [true, true])
        let paired = stage.commissioner.connects.count
        #expect(c.remove(slot: 2))
        #expect(c.lastCamerasFound == 1, "the button offers it")
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .unanswered] }
        try await seconds(2, on: stage, saying: [true, true])
        #expect(stage.commissioner.connects.count == paired)

        // The operator has looked at it, and it is not recording: now it is set up.
        stage.links[2].repairStep = { _ in .healthy }
        stage.links[2].place(bodies[2], at: "192.168.1.13")
        c.connectUnansweredCameras()
        await stage.until { self.statuses(stage) == [.back, .back, .back] }
        #expect(stage.commissioner.connects.count == paired + 1)

        // It records after that: that word is not for this time.
        try await seconds(2, on: stage, saying: [true, true, true])
        stage.links[2].answering = [:]
        #expect(c.remove(slot: 2))
        c.addListOpen = true
        await stage.until { stage.scanner.scanning }
        stage.scanner.see(bodies[2])
        c.addListOpen = false
        #expect(c.lastCamerasFound == 1)
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .unanswered] }
        #expect(stage.commissioner.connects.count == paired + 1)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func anotherCameraAtTheAddressIsNeverTakenForTheLastOne() async throws {
        let stage = await appeared(returned: false)
        let c = stage.coordinator
        stage.links[0].place(FakeStationCamera(name: "Camera Z"), at: "192.168.1.11")
        stage.scanner.see(bodies[0])
        c.resumeLastShoot()
        try await seconds(8, on: stage)
        #expect(stage.links[0].opens.allSatisfy { $0.expecting == bodies[0].identity })
        #expect(!c.members[0].publishing)
        #expect(statuses(stage).first == .unanswered)
        #expect(stage.commissioner.connects.isEmpty)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func anotherNetworkCanStillBeChosenWhenNobodyAnswers() async throws {
        let stage = await appeared(returned: false)
        let c = stage.coordinator
        for body in bodies { stage.scanner.see(body) }
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.unanswered, .unanswered, .unanswered] }
        #expect(c.canChangeLastShootNetwork)
        c.giveUpLastShoot()
        #expect(c.members.allSatisfy { $0.camera == nil }, "nothing locks the network")
        c.selectNetwork("Another network")
        #expect(c.ssid == "Another network")
        try await seconds(3, on: stage)
        #expect(stage.commissioner.connects.isEmpty)
        c.stop()
    }

    /// The stage was closed properly while the cameras went on recording: the next one, in the same
    /// app, does not set them up as if nothing were happening.
    @available(macOS 14, *)
    @Test func camerasClosedWhileRecordingAreAskedForFirst() async throws {
        let first = TakeStage()
        first.coordinator.keepsTryingDuringTake = true
        await first.open(["Camera A", "Camera B"])
        try await first.second([true, false])
        let rolling = try #require(first.coordinator.members[0].camera)
        let idle = try #require(first.coordinator.members[1].camera)
        #expect(await first.coordinator.closeStage())

        let next = TakeStage(saved: first.journal)
        next.lastNetwork = MultiviewSavedNetwork(ssid: "Test network", hotspot: false)
        _ = next.coordinator.screenAppeared(startsSession: true)
        await next.until { next.scanner.scanning }
        #expect(next.coordinator.lastShootMayBeRecording)
        for (slot, camera) in [rolling, idle].enumerated() {
            next.scanner.see(camera)
            // Both are on their own Wi-Fi now: only a setup brings them to the shared one.
            if slot == 1 { next.links[1].place(camera, at: "192.168.1.12") }
        }
        next.coordinator.resumeLastShoot()
        await next.until {
            next.coordinator.lastShootCameras.map(\.status) == [.unanswered, .back]
        }
        #expect(next.commissioner.connects == [idle.id])
        next.coordinator.stop()
    }

    /// iOS closes the app after the stage: the next one knows from the journal alone that C went on
    /// recording.
    @available(macOS 14, *)
    @Test func whatEachCameraWasDoingOutlivesTheApp() async throws {
        let first = TakeStage()
        await first.open(["Camera A", "Camera B"])
        try await first.second([true, false])
        let open = try #require(first.journal)
        #expect(open.cameras.allSatisfy { $0.leftRecording == nil }, "the stage is open")
        #expect(await first.coordinator.closeStage())
        let closed = try #require(first.journal)
        #expect(closed.cameras.map(\.leftRecording) == [true, false])

        // Cameras that no stage of this process has seen.
        let stage = await appeared(left: [false, nil, true])
        let c = stage.coordinator
        #expect(c.lastShootMayBeRecording)
        switchOn(0, stage)
        switchOn(1, stage)
        stage.scanner.see(bodies[2])
        c.resumeLastShoot()
        await stage.until { self.statuses(stage) == [.back, .back, .unanswered] }
        #expect(Set(stage.commissioner.connects) == Set(bodies.prefix(2).map(\.id)))
        c.stop()
    }

    /// Taken off the stage, a camera is in the journal only as one of the last shoot's.
    @available(macOS 14, *)
    @Test func aCameraTakenOffWhileItRecordsIsInTheJournalWhenNoneIsLeft() async throws {
        let stage = await appeared()
        let c = stage.coordinator
        switchOn(0, stage)
        c.resumeLastShoot()
        await stage.until { self.statuses(stage).first == .back }
        try await seconds(2, on: stage, saying: [true])
        c.leaveLastShoot()
        #expect(c.remove(slot: 0))
        #expect(await c.closeStage())
        let closed = try #require(stage.journal)
        #expect(closed.cameras.isEmpty)
        #expect(closed.remembered?.map(\.leftRecording) == [true, nil, nil])
    }

    /// A stage saved by `last`, with its card on screen and its scanner running.
    @available(macOS 14, *)
    private func after(_ last: TakeStage) async -> TakeStage {
        let stage = TakeStage(saved: last.journal)
        stage.lastNetwork = MultiviewSavedNetwork(ssid: "Test network", hotspot: false)
        _ = stage.coordinator.screenAppeared(startsSession: true)
        await stage.until { stage.scanner.scanning }
        return stage
    }

    @available(macOS 14, *)
    @Test func aCameraLeftRecordingIsNotForgottenByAStageThatNeverHeardIt() async throws {
        let first = TakeStage()
        await first.open(["Camera A"])
        try await first.second([true])
        let rolling = try #require(first.coordinator.members[0].camera)
        #expect(await first.coordinator.closeStage())

        let second = await after(first)
        second.scanner.see(rolling)
        second.coordinator.resumeLastShoot()
        await second.until { self.statuses(second) == [.unanswered] }
        #expect(await second.coordinator.closeStage())

        let third = await after(second)
        #expect(third.coordinator.lastShootMayBeRecording)
        third.scanner.see(rolling)
        third.coordinator.resumeLastShoot()
        await third.until { self.statuses(third) == [.unanswered] }
        #expect(third.commissioner.connects.isEmpty)
        third.coordinator.stop()
    }

    /// Switched off before closing, no camera could go back to its own Wi-Fi. They had said that
    /// they were idle: the next shoot asks nothing about them.
    @available(macOS 14, *)
    @Test func idleCamerasSwitchedOffBeforeClosingNeedNoSecondPress() async throws {
        let first = TakeStage()
        await first.open(["Camera A", "Camera B"])
        try await first.second([false, false])
        let cameras = first.coordinator.members.compactMap { $0.camera }
        for camera in cameras { first.commissioner.restoreResults[camera.id] = [.failed] }
        #expect(await first.coordinator.closeStage() == false)

        let next = await after(first)
        #expect(!next.coordinator.lastShootMayBeRecording)
        for (slot, camera) in cameras.enumerated() {
            next.links[slot].place(camera, at: "192.168.1.1\(slot + 1)")
            next.scanner.see(camera)
        }
        next.coordinator.resumeLastShoot()
        await next.until { self.statuses(next) == [.back, .back] }
        #expect(next.commissioner.connects.count == 2)
        next.coordinator.stop()
    }
}
