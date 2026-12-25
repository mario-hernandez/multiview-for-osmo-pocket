import Foundation
import MonitorPresentation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import Testing

/// What the take's tools stand on: one pulse a second with every camera's facts, discovery that
/// rests during a take, and the place of the take's own button.
@MainActor @Suite struct MultiviewTakeTests {
    @available(macOS 14, *)
    @Test func onePulseCarriesEveryCameraInTheOperatorsOrder() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([true, true, false])
        let pulse = try #require(c.lastTakePulse)
        #expect(pulse.hearing)
        #expect(pulse.facts.map(\.letter) == ["A", "B", "C"])
        #expect(pulse.facts.map(\.name) == ["Camera A", "Camera B", "Camera C"])
        #expect(pulse.facts.map(\.recording) == [true, true, false])
        #expect(pulse.facts.map(\.entry) == (0..<3).map { stage.entry($0) })
        #expect(pulse.facts.allSatisfy { !$0.isStale(at: pulse.at) })
        #expect(pulse.facts.allSatisfy { $0.fps == nil && $0.batteryPercent == nil }, "nothing is made up")
        #expect(Set(pulse.readings.map(\.entry)) == Set(pulse.facts.map(\.entry)))

        c.presentation.move(1, to: 0)
        try await stage.second([true, true, false])
        #expect(c.lastTakePulse?.facts.map(\.letter) == ["A", "B", "C"])
        #expect(c.lastTakePulse?.facts.map(\.name) == ["Camera B", "Camera A", "Camera C"])
        c.stop()
        #expect(c.lastTakePulse == nil)
    }

    @available(macOS 14, *)
    @Test func theAppsFactsAndItsPhoneReachThePulse() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open(["Camera A"])
        #expect(c.takeFacts(slot: 1) == nil, "an empty slot has no facts")
        stage.host.facts[0] = TakeFacts(
            entry: stage.entry(0), letter: "A", name: "Camera A", mode: .video, fps: 25)
        stage.host.phone = TakePhone(heat: .warm, batteryPercent: 54)
        try await stage.second()
        #expect(c.lastTakePulse?.facts.first?.fps == 25)
        #expect(c.lastTakePulse?.phone == TakePhone(heat: .warm, batteryPercent: 54))
        c.stop()
    }

    /// The pulse says when the take began and ended, a second behind the cameras.
    @available(macOS 14, *)
    @Test func thePulseKnowsTheRunningTakeAndTheLastOne() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        #expect(c.lastTakePulse?.take == nil, "no take yet")

        for _ in 0..<4 { try await stage.second([true, true, true]) }
        let running = try #require(c.lastTakePulse?.take)
        #expect(running.running && running.number == 1)
        #expect(running.ended == nil && running.seconds == nil)
        #expect(stage.clock.date.timeIntervalSince(running.started) < 6)

        for _ in 0..<4 {
            for slot in 0..<3 { stage.host.liveViewStops[slot] = stage.clock.date }
            try await stage.second([false, false, false])
        }
        let last = try #require(c.lastTakePulse?.take)
        #expect(!last.running && last.number == 1)
        #expect(last.started == running.started)
        let seconds = try #require(last.seconds)
        #expect(seconds >= 3 && seconds <= 5)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aStageOffScreenSaysItHearsNothingAndRaisesNoAlarm() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([true, true, true])
        c.setInBackground(true)
        for _ in 0..<8 { try await stage.second() }
        #expect(c.lastTakePulse?.hearing == false)
        #expect(c.recordAlerts.isEmpty, "silence off screen means nothing")
        c.setInBackground(false)
        try await stage.second([true, true, true])
        #expect(c.lastTakePulse?.hearing == false, "back for a moment, every report is old")
        for _ in 0..<4 { try await stage.second([true, true, true]) }
        #expect(c.lastTakePulse?.hearing == true)
        #expect(c.recordAlerts.isEmpty)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func discoveryRestsDuringATakeUnlessTheAddListIsOpen() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        await stage.until { stage.scanner.scanning }

        try await stage.second([true, true, true])
        #expect(c.recordWatch.isWatching)
        await stage.until { !stage.scanner.scanning }

        c.addListOpen = true
        await stage.until { stage.scanner.scanning }
        c.addListOpen = false
        await stage.until { !stage.scanner.scanning }
        // Leaving and coming back to the app does not wake it during the take.
        c.setApplicationActive(false)
        c.setApplicationActive(true)
        for _ in 0..<4 { try await stage.second([true, true, true]) }
        #expect(!stage.scanner.scanning)

        for _ in 0..<2 {
            for slot in 0..<3 { stage.host.liveViewStops[slot] = stage.clock.date }
            try await stage.second([false, false, false])
        }
        #expect(!c.recordWatch.isWatching)
        await stage.until { stage.scanner.scanning }
        c.stop()
    }

    #if DEBUG
        /// The watch turns on and off again before a pulse sees it (an order that did not go out,
        /// a camera removed): discovery, stopped in between, still comes back.
        @available(macOS 14, *)
        @Test func discoveryReturnsWhenTheTakeEndsBetweenTwoPulses() async throws {
            let stage = TakeStage()
            let c = stage.coordinator
            await stage.open()
            await stage.until { stage.scanner.scanning }

            c.reviewOrder(.start)
            c.setApplicationActive(false)
            c.setApplicationActive(true)
            await stage.until { !stage.scanner.scanning }
            c.reviewOrder(.stop)
            #expect(!c.recordWatch.isWatching)

            try await stage.second([false, false, false])
            await stage.until { stage.scanner.scanning }
            c.stop()
        }
    #endif

    @available(macOS 14, *)
    @Test func aLivePictureNeverClaimsAShootingMode() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open(["Camera A"])
        stage.links[0].onStatus?(.live)
        let tile = try #require(c.tile(0, MultiviewTileReadings(name: "Camera A", hasPicture: true)))
        #expect(c.members[0].status == MultiviewCopy.live, "the member's own status is unchanged")
        #expect(tile.detail == MultiviewCopy.livePicture)
        #expect(!tile.detail.localizedCaseInsensitiveContains("mode"))
        #expect(MultiviewCopy.shown(MultiviewCopy.waitingForVideo) == MultiviewCopy.waitingForVideo)
        c.stop()
    }

    /// A router that restarts takes every link at once. Until a camera speaks again the take goes
    /// on, and a press where «Mark» was must mark, not open «Ready?».
    @available(macOS 14, *)
    @Test func markKeepsItsPlaceWhileEveryCameraOfTheTakeIsOpenedAgain() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        #expect(!c.takeToolMarks)
        for _ in 0..<2 { try await stage.second([true, true, true]) }
        #expect(c.takeToolMarks)

        // A link that is opened again has said nothing yet.
        for slot in 0..<3 { stage.links[slot].recordReport = nil }
        for _ in 0..<3 { try await stage.second() }
        #expect(!c.anyRecording && c.takeToolMarks)
        #expect(c.mark(from: .phone, at: stage.clock.date))

        // The take still waits for the other two, but one camera is known to be stopped.
        await stage.report([false])
        #expect(c.canMark && !c.takeToolMarks, "«Ready?» is not kept away for minutes")
        await stage.report([true])
        #expect(c.takeToolMarks)
        for slot in 0..<3 { #expect(c.remove(slot: slot)) }
        #expect(c.canMark && !c.takeToolMarks, "an empty stage offers no mark")
        c.stop()
    }

    private func apart(_ a: MonitorRect, _ b: MonitorRect) -> Bool {
        a.maxX <= b.x || b.maxX <= a.x || a.maxY <= b.y || b.maxY <= a.y
    }

    /// The island of `MultiviewPresentationLayoutTests`, 51 x 126 at the middle of a short edge. The
    /// button and the sentence under it (`MultiviewReadinessButton`) stay out of it whichever way
    /// the phone is turned, and across the screen from Record.
    @Test func theTakesButtonAndItsSentenceClearTheDynamicIsland() {
        for (width, height, inset, bottom) in [
            (852.0, 393.0, 59.0, 21.0), (874, 402, 62, 20), (932, 430, 59, 21), (956, 440, 62, 20),
        ] {
            for islandOnTrailing in [false, true] {
                let island = MonitorRect(
                    x: islandOnTrailing ? width - 51 : 0, y: height / 2 - 63, width: 51,
                    height: 126)
                for arrangement in [
                    MultiviewPresentationLayout.Arrangement.centerStage, .grid, .sideBySide,
                ] {
                    let layout = MultiviewPresentationLayout(
                        width: width, height: height,
                        safeArea: .init(
                            leading: islandOnTrailing ? 0 : inset, bottom: bottom,
                            trailing: islandOnTrailing ? inset : 0),
                        arrangement: arrangement, selected: 0)
                    let tool = layout.takeTool
                    let sentence = MonitorRect(
                        x: tool.x - 5, y: tool.maxY + 4, width: tool.width + 10, height: 64)
                    let place = "\(width) x \(height), trailing: \(islandOnTrailing), \(arrangement)"
                    #expect(apart(tool, island), "\(place)")
                    #expect(apart(sentence, island), "\(place)")
                    #expect(apart(sentence, layout.assists), "\(place)")
                    #expect(layout.record.x - tool.maxX > width / 2, "\(place)")
                }
            }
        }
    }

    /// The battery and the card of every camera are read beside the tools, not under them.
    @Test func inGridTheToolsNeverCoverTheBatteryOfACamera() {
        for (width, height, safe) in [
            (874.0, 402.0, MonitorSafeArea(leading: 62, bottom: 21)),
            (956.0, 440.0, MonitorSafeArea(leading: 62, bottom: 21)),
        ] {
            let layout = MultiviewPresentationLayout(
                width: width, height: height, safeArea: safe, arrangement: .grid, selected: 0)
            let (a, b, c) = (layout.tiles[0], layout.tiles[1], layout.tiles[2])
            #expect(a.x + layout.footerLeading(of: a) >= layout.takeTool.maxX)
            #expect(c.x + layout.footerLeading(of: c) >= layout.assists.maxX)
            #expect(layout.footerLeading(of: b) == 0, "nothing lies over the camera on the right")
            #expect(layout.footerLeading(of: a) < a.width / 3 && layout.footerLeading(of: c) < c.width / 3)
        }
        let upright = MultiviewPresentationLayout(
            width: 440, height: 956, safeArea: .init(top: 62, bottom: 34), arrangement: .grid, selected: 0)
        #expect(upright.tiles.allSatisfy { upright.footerLeading(of: $0) == 0 })
    }

    /// Phones with and without a cutout and tablets, both ways up, in every four-slot layout.
    @Test func theTakesButtonKeepsClearOfRecordAndOfEveryOtherControl() {
        let screens: [(width: Double, height: Double, safe: MonitorSafeArea)] = [
            (375, 667, .init(top: 20)), (667, 375, .init()),
            (402, 874, .init(top: 62, bottom: 34)), (874, 402, .init(leading: 62, bottom: 21)),
            (874, 402, .init(bottom: 21, trailing: 62)),
            (440, 956, .init(top: 62, bottom: 34)), (956, 440, .init(leading: 62, bottom: 21)),
            (834, 1194, .init(top: 24, bottom: 20)), (1194, 834, .init(top: 24, bottom: 20)),
        ]
        for screen in screens {
            for arrangement in [
                MultiviewPresentationLayout.Arrangement.centerStage, .grid, .sideBySide,
            ] {
                let layout = MultiviewPresentationLayout(
                    width: screen.width, height: screen.height, safeArea: screen.safe,
                    arrangement: arrangement, selected: 0)
                let tool = layout.takeTool
                let place = "\(screen.width) x \(screen.height), \(arrangement)"
                #expect(tool.width >= 44 && tool.height >= 36, "\(place)")
                #expect(tool.x >= 0 && tool.maxX <= screen.width, "\(place)")
                #expect(tool.y >= 0 && tool.maxY <= screen.height, "\(place)")
                for other in [
                    layout.record, layout.display, layout.sessionControls, layout.network,
                    layout.assists,
                ] { #expect(apart(tool, other), "\(place)") }
                // Beside a cutout the column has no room for it: there, and only there, it leans on
                // the left edge of the picture, and no further in.
                let lean = layout.hasCutout ? 30.0 : 0
                #expect(
                    layout.tiles.allSatisfy {
                        $0.width == 0 || apart(tool, $0) || tool.maxX - $0.x <= lean
                    }, "\(place)")
                // A press meant to mark never lands on Record: another control or more than half
                // the screen lies between them.
                #expect(abs(tool.midX - layout.record.midX) > layout.record.width, "\(place)")
            }
        }
    }
}

/// How long the next take is meant to last, kept with the stage's other preferences.
@MainActor @Suite struct MultiviewPlannedTakeTests {
    @available(macOS 14, *)
    @Test func theLengthIsRememberedAndOlderStoresAskForAnHour() throws {
        let old = try JSONDecoder().decode(
            MultiviewStagePreferences.self, from: Data(#"{"layout":"Center stage"}"#.utf8))
        #expect(old.plannedMinutes == 60)

        var saved: MultiviewStagePreferences?
        let state = MultiviewStageState(slotCount: 4)
        state.attachPersistence(load: { nil }, save: { saved = $0; return true })
        state.plannedMinutes = 90
        let stored = try #require(saved)
        let decoded = try JSONDecoder().decode(
            MultiviewStagePreferences.self, from: JSONEncoder().encode(stored))
        #expect(decoded.plannedMinutes == 90)
        state.plannedMinutes = 0
        #expect(state.plannedMinutes == 1, "a take lasts something")
    }
}
