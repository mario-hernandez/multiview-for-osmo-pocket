import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineMulticam
import Testing

/// The amber warnings on a running stage: whose they are, how they read, and that the red alarm
/// and the operator's own words come first.
@MainActor @Suite struct MultiviewTakeWarningsTests {
    /// One second in which these cameras speak: nil in `recording` keeps that one silent.
    @available(macOS 14, *)
    private func second(
        _ stage: TakeStage, _ recording: [Bool?] = [true, true, true],
        battery: [Int] = [90, 90, 90], card: [Int] = [9_000, 9_000, 9_000],
        charging: Bool = false, sound: [Double] = []
    ) async throws {
        for (slot, state) in recording.enumerated() {
            guard let state else { continue }
            stage.host.facts[slot] = TakeFacts(
                entry: stage.entry(slot), letter: stage.coordinator.presentation.letter(slot),
                name: "Camera", updatedAt: stage.clock.date, batteryPercent: battery[slot],
                charging: charging, cardSeconds: card[slot],
                audio: sound.isEmpty
                    ? nil
                    : AudioLevels(
                        left: .init(level: sound[slot]), right: .init(level: sound[slot])),
                recording: state)
        }
        try await stage.second(recording)
    }

    @available(macOS 14, *)
    @Test func eachCameraHasOneLineInTheOperatorsOrder() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<3 {
            try await second(stage, battery: [19, 90, 4], card: [500, 9_000, 9_000])
        }
        let state = c.takeWarnings
        #expect(state.warnings.map(\.cause) == [.card, .battery, .battery])
        #expect(state.warnings.map(\.level) == [10, 20, 5])
        #expect(state.warnings.first?.text == "A: 10 min of card left, or less")
        #expect(
            state.lines.map(\.text) == [
                "A: 10 min of card left, or less · battery at 20% or less",
                "C: battery at 5% or less",
            ])
        #expect(!state.phoneTooHot)

        // The operator moves C to the front: the warnings follow the tiles, and nothing is new.
        c.presentation.move(2, to: 0)
        try await second(stage, battery: [19, 90, 4], card: [500, 9_000, 9_000])
        #expect(c.takeWarnings.warnings.map(\.entry) == [2, 0, 0].map { stage.entry($0) })
        #expect(c.takeWarnings.lines.first?.text == "A: battery at 5% or less")
        #expect(!c.takeWarnings.hasNews(since: state))
        c.stop()
        #expect(c.takeWarnings == MultiviewTakeWarningsState())
    }

    @available(macOS 14, *)
    @Test func aDismissedWarningGoesAtOnceAndReturnsOnlyAtItsNextStep() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<3 { try await second(stage, battery: [90, 18, 90]) }
        let id = try #require(c.takeWarnings.warnings.first?.id)
        #expect(id == .init(entry: stage.entry(1), cause: .battery))
        c.acknowledgeTakeWarning(id)
        #expect(c.takeWarnings.warnings.isEmpty, "at the tap, not at the next pulse")
        for level in [21, 19, 18, 20, 17] { try await second(stage, battery: [90, level, 90]) }
        #expect(c.takeWarnings.warnings.isEmpty)
        for _ in 0..<2 { try await second(stage, battery: [90, 10, 90]) }
        #expect(c.takeWarnings.warnings.map(\.level) == [10])
        // A cable ends it without a tap.
        try await second(stage, battery: [90, 10, 90], charging: true)
        #expect(c.takeWarnings.warnings.isEmpty)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraThatStopsAnsweringKeepsItsWarningUnderTheRedAlarm() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<3 { try await second(stage, battery: [90, 5, 90]) }
        let known = c.takeWarnings
        #expect(known.warnings.map(\.level) == [5])
        for _ in 0..<10 { try await second(stage, [true, nil, true]) }
        #expect(c.recordAlerts.map(\.problem) == [.silent])
        #expect(c.takeWarnings == known, "its last word may be why")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func withEveryCameraSilentTheTakeIsNotOver() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<3 { try await second(stage, battery: [5, 18, 90]) }
        c.acknowledgeTakeWarning(.init(entry: stage.entry(1), cause: .battery))
        let known = c.takeWarnings
        #expect(known.warnings.map(\.level) == [5])
        // The network falls, and the operator dismisses the three alarms.
        for _ in 0..<10 { try await second(stage, [nil, nil, nil]) }
        #expect(c.recordAlerts.map(\.problem) == [.silent, .silent, .silent])
        for slot in 0..<3 { c.acknowledgeRecordAlert(stage.entry(slot)) }
        for _ in 0..<3 { try await second(stage, [nil, nil, nil]) }
        #expect(!c.recordWatch.isWatching)
        #expect(c.takeWarnings == known, "nobody said that the take ended")
        // They answer again, still recording: what was dismissed is not said twice.
        for _ in 0..<4 { try await second(stage, battery: [5, 18, 90]) }
        #expect(c.takeWarnings == known)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aCameraThatStopsByItselfKeepsItsWarningUntilTheAlarmIsDismissed() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<3 { try await second(stage, card: [9_000, 100, 9_000]) }
        for _ in 0..<8 { try await second(stage, [true, false, true], card: [9_000, 100, 9_000]) }
        #expect(c.recordAlerts.map(\.problem) == [.stopped])
        #expect(c.takeWarnings.warnings.map(\.cause) == [.card])
        c.acknowledgeRecordAlert(stage.entry(1))
        for _ in 0..<5 { try await second(stage, [true, false, true], card: [9_000, 100, 9_000]) }
        #expect(c.takeWarnings.warnings.isEmpty)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theWarningsEndWithTheTake() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await second(stage, [false, false, false], battery: [3, 3, 3], card: [60, 60, 60])
        try await second(stage, [false, false, false], battery: [3, 3, 3], card: [60, 60, 60])
        #expect(c.takeWarnings.warnings.isEmpty, "before the take, that is for the ready check")
        for _ in 0..<3 { try await second(stage, battery: [3, 90, 90]) }
        #expect(c.takeWarnings.warnings.count == 1)
        for _ in 0..<5 {
            for slot in 0..<3 { stage.host.liveViewStops[slot] = stage.clock.date }
            try await second(stage, [false, false, false], battery: [3, 90, 90])
        }
        #expect(!c.recordWatch.isWatching)
        #expect(c.takeWarnings.warnings.isEmpty)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aDeadMicrophoneIsNamedAndASilentRoomIsNot() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        func voice(_ index: Int) -> Double { [-30, -24, -35][index % 3] }
        for index in 0..<5 {
            try await second(stage, sound: [voice(index), voice(index + 1), voice(index + 2)])
        }
        for _ in 0..<30 { try await second(stage, sound: [-60, -60, -60]) }
        #expect(c.takeWarnings.warnings.isEmpty, "a guided practice is silent on every camera")
        for index in 0..<12 {
            try await second(stage, sound: [voice(index), voice(index + 1), -60])
        }
        let deaf = MultiviewTakeWarning.ID(entry: stage.entry(2), cause: .noSound)
        #expect(c.takeWarnings.warnings.map(\.id) == [deaf])
        #expect(
            c.takeWarnings.warnings.first?.text
                == "C: it has stopped hearing: check its microphone")
        #expect(c.takeWarnings.warnings.first?.level == nil)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aStageOffScreenJudgesNothingAndForgetsNothing() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<3 { try await second(stage, battery: [90, 18, 90]) }
        let known = c.takeWarnings
        c.setInBackground(true)
        for _ in 0..<8 { try await second(stage, battery: [3, 3, 3], card: [60, 60, 60]) }
        #expect(c.takeWarnings == known)
        c.setInBackground(false)
        for _ in 0..<6 { try await second(stage, battery: [90, 18, 90]) }
        #expect(c.takeWarnings == known)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aPhoneThatOverheatsSaysSoOnceDuringATake() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        stage.host.phone = TakePhone(heat: .critical)
        try await second(stage, [false, false, false])
        #expect(!c.takeWarnings.phoneTooHot, "nothing is recording")
        try await second(stage)
        #expect(c.takeWarnings.phoneTooHot)
        #expect(c.takeWarnings.warnings.isEmpty, "it is no camera's warning")
        c.acknowledgePhoneHeat()
        #expect(!c.takeWarnings.phoneTooHot)
        for heat in [TakePhone.Heat.hot, .critical, .hot, .critical] {
            stage.host.phone = TakePhone(heat: heat)
            try await second(stage)
        }
        #expect(!c.takeWarnings.phoneTooHot, "around its limit it is the same warning")
        for heat in [TakePhone.Heat.warm, .critical] {
            stage.host.phone = TakePhone(heat: heat)
            try await second(stage)
        }
        #expect(c.takeWarnings.phoneTooHot)
        c.stop()
        #expect(!c.takeWarnings.phoneTooHot)
    }

    /// The strip vibrates for what is new or worse, never for what goes away.
    @Test func onlyNewOrTighterWarningsAreNews() {
        let a = MonitorEntryID()
        func state(_ warnings: [(MultiviewTakeWarning.Cause, Int?)], hot: Bool = false)
            -> MultiviewTakeWarningsState
        {
            var state = MultiviewTakeWarningsState()
            state.warnings = warnings.map {
                MultiviewTakeWarning(entry: a, cause: $0.0, level: $0.1, text: "")
            }
            state.phoneTooHot = hot
            return state
        }
        let none = state([]), twenty = state([(.battery, 20)]), ten = state([(.battery, 10)])
        #expect(twenty.hasNews(since: none))
        #expect(ten.hasNews(since: twenty))
        #expect(!twenty.hasNews(since: twenty))
        #expect(!twenty.hasNews(since: ten), "it charged for a while")
        #expect(!none.hasNews(since: ten))
        #expect(state([(.battery, 20), (.noSound, nil)]).hasNews(since: twenty))
        #expect(state([], hot: true).hasNews(since: none))
        #expect(!state([]).hasNews(since: state([], hot: true)))
    }
}
