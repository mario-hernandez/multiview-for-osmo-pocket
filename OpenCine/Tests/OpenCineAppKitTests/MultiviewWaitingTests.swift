import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineMulticam
import Testing

/// Between takes on a running stage: who is said to be lost or low, and the sound that nobody
/// records. And in the take, this phone's battery.
@MainActor @Suite struct MultiviewWaitingTests {
    /// One second in which these cameras speak: nil in `recording` keeps that one silent.
    @available(macOS 14, *)
    private func second(
        _ stage: TakeStage, _ recording: [Bool?] = [false, false, false],
        battery: [Int] = [90, 90, 90], sound: Double? = nil
    ) async throws {
        for (slot, state) in recording.enumerated() {
            guard let state else { continue }
            stage.host.facts[slot] = TakeFacts(
                entry: stage.entry(slot), letter: stage.coordinator.presentation.letter(slot),
                name: "Camera", updatedAt: stage.clock.date, batteryPercent: battery[slot],
                charging: false, cardSeconds: 9_000,
                audio: sound.map { AudioLevels(left: .init(level: $0), right: .init(level: $0)) },
                recording: state)
        }
        try await stage.second(recording)
    }

    /// The operator stops the take from Live View, which raises no alarm.
    @available(macOS 14, *)
    private func stopTake(_ stage: TakeStage, sound: Double? = nil) async throws {
        for _ in 0..<3 {
            for slot in 0..<3 { stage.host.liveViewStops[slot] = stage.clock.date }
            try await second(stage, sound: sound)
        }
        #expect(!stage.coordinator.recordWatch.isWatching)
    }

    @available(macOS 14, *)
    @Test func aCameraLostInTheWaitIsSaidWithTheHourOfItsLastWord() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<65 { try await second(stage) }
        #expect(c.takeWarnings.warnings.isEmpty)
        let last = try #require(stage.host.facts[1]?.updatedAt)
        for _ in 0..<35 { try await second(stage, [false, nil, false]) }
        let warning = try #require(c.takeWarnings.warnings.first)
        #expect(c.takeWarnings.warnings.count == 1)
        #expect(warning.id == .init(entry: stage.entry(1), cause: .quiet))
        #expect(warning.hour == last)
        let hour = last.formatted(date: .omitted, time: .shortened)
        #expect(warning.text == "B: it is not answering (last heard \(hour))")
        #expect(c.recordAlerts.isEmpty, "no take, no red alarm")

        c.acknowledgeTakeWarning(warning.id)
        #expect(c.takeWarnings.warnings.isEmpty)
        for _ in 0..<5 { try await second(stage, [false, nil, false]) }
        #expect(c.takeWarnings.warnings.isEmpty)
        c.stop()
        #expect(c.takeWarnings == MultiviewTakeWarningsState())
    }

    @available(macOS 14, *)
    @Test func aBatteryThatRunsLowInTheWaitIsSaidOnceAndLeavesWithTheTake() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<65 { try await second(stage, battery: [90, 90, 31]) }
        #expect(c.takeWarnings.warnings.isEmpty)
        for _ in 0..<15 { try await second(stage, battery: [90, 90, 29]) }
        #expect(c.takeWarnings.warnings.map(\.text) == ["C: battery at 30% or less"])
        #expect(c.takeWarnings.warnings.map(\.level) == [30])
        for _ in 0..<3 { try await second(stage, [true, true, true], battery: [90, 90, 29]) }
        #expect(c.takeWarnings.warnings.isEmpty, "the take has its own steps")
        #expect(c.shootReport?.takes.first?.incidents.isEmpty == true)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func soundLikeTheTakeWithNothingRecordingIsSaidAndDismissed() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        func music(_ index: Int) -> Double { [-30, -21, -34, -26][index % 4] }
        func murmur(_ index: Int) -> Double { [-51, -47, -55][index % 3] }
        try await second(stage)
        for index in 0..<40 { try await second(stage, [true, true, true], sound: music(index)) }
        #expect(!c.waiting.soundsUnrecorded, "it records")
        try await stopTake(stage, sound: -52)
        for index in 0..<25 { try await second(stage, sound: murmur(index)) }
        #expect(!c.waiting.soundsUnrecorded, "a break")
        for index in 0..<30 { try await second(stage, sound: music(index)) }
        #expect(c.waiting.soundsUnrecorded)
        c.acknowledgeUnrecordedSound()
        #expect(!c.waiting.soundsUnrecorded)
        for index in 0..<10 { try await second(stage, sound: music(index)) }
        #expect(!c.waiting.soundsUnrecorded, "once")
        c.stop()
        #expect(c.waiting == MultiviewWaitingState())
    }

    @available(macOS 14, *)
    @Test func thisPhonesBatteryIsSaidDuringATakeAndNotAgainInTheNext() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        stage.host.phone = TakePhone(batteryPercent: 19, charging: false)
        for _ in 0..<15 { try await second(stage) }
        #expect(c.takeWarnings.phoneBattery == nil, "nothing is recording")
        for _ in 0..<2 { try await second(stage, [true, true, true]) }
        #expect(c.takeWarnings.phoneBattery == 20)
        #expect(c.takeWarnings.warnings.isEmpty, "it is no camera's warning")
        c.acknowledgePhoneBattery()
        #expect(c.takeWarnings.phoneBattery == nil)
        try await stopTake(stage)
        for _ in 0..<5 { try await second(stage, [true, true, true]) }
        #expect(c.takeWarnings.phoneBattery == nil)
        stage.host.phone = TakePhone(batteryPercent: 9, charging: false)
        for _ in 0..<3 { try await second(stage, [true, true, true]) }
        #expect(c.takeWarnings.phoneBattery == 10)
        stage.host.phone = TakePhone(batteryPercent: 9, charging: true)
        try await second(stage, [true, true, true])
        #expect(c.takeWarnings.phoneBattery == nil)
        c.stop()
    }

    @available(macOS 14, *)
    @Test func thisPhonesBatteryIsNotSaidAgainInTheNextTakeEvenUntouched() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        stage.host.phone = TakePhone(batteryPercent: 19, charging: false)
        for _ in 0..<15 { try await second(stage) }
        for _ in 0..<3 { try await second(stage, [true, true, true]) }
        #expect(c.takeWarnings.phoneBattery == 20)
        try await stopTake(stage)
        #expect(c.takeWarnings.phoneBattery == nil)
        for _ in 0..<5 { try await second(stage, [true, true, true]) }
        #expect(c.takeWarnings.phoneBattery == nil)
        stage.host.phone = TakePhone(batteryPercent: 9, charging: false)
        for _ in 0..<3 { try await second(stage, [true, true, true]) }
        #expect(c.takeWarnings.phoneBattery == 10)
        c.stop()
    }

    /// The hour travels in the warning, so a camera's second warning says it too.
    @Test func theHourIsReadOnTheCamerasOnlyLine() {
        let entry = MonitorEntryID()
        let until = Date(timeIntervalSince1970: 1_800_000_000)
        let hour = until.formatted(date: .omitted, time: .shortened)
        var state = MultiviewTakeWarningsState()
        state.warnings = [
            MultiviewTakeWarning(entry: entry, cause: .battery, level: 20, text: "A: low"),
            MultiviewTakeWarning(
                entry: entry, cause: .hours, estimated: true, hour: until, limit: .card, text: ""),
        ]
        #expect(
            state.lines.map(\.text) == [
                "A: low · it may not reach the planned end (card, until \(hour))"
            ])
        var phone = MultiviewTakeWarningsState()
        phone.phoneBattery = 20
        #expect(phone.hasNews(since: .init()))
        #expect(!phone.hasNews(since: phone))
        #expect(!MultiviewTakeWarningsState().hasNews(since: phone))
        var tighter = phone
        tighter.phoneBattery = 10
        #expect(tighter.hasNews(since: phone))
        #expect(!phone.hasNews(since: tighter))
    }
}
