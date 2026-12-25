import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineMulticam
import Testing

/// The black veil: it comes only when asked for, says what the cameras say, and a red alarm takes it
/// away.
@MainActor @Suite struct MultiviewDarkRoomTests {
    @available(macOS 14, *)
    @Test func itShowsTheTakeAndTheCamerasUntilTheOperatorLeavesIt() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        #expect(!c.offersDarkRoom, "an empty stage has nothing to watch")
        c.enterDarkRoom()
        #expect(!c.darkRoom.isOn)

        await stage.open()
        try await stage.second([false, false, false])
        #expect(c.offersDarkRoom)
        c.enterDarkRoom()
        #expect(c.darkRoom.isOn && c.darkRoom.nothingRecords)
        #expect(c.darkRoom.cameras.map(\.letter) == ["A", "B", "C"])
        #expect(c.darkRoom.since == nil)

        for _ in 0..<2 { try await stage.second([true, true, false]) }
        #expect(c.darkRoom.cameras.map(\.recording) == [true, true, false])
        #expect(!c.darkRoom.nothingRecords)
        #expect(c.darkRoom.since == c.lastTakePulse?.take?.started)
        #expect(c.darkRoom.since != nil)
        let quiet = c.darkRoom
        for _ in 0..<5 { try await stage.second([true, true, false]) }
        #expect(c.darkRoom == quiet, "the system counts the seconds")

        // C, which does not record, goes quiet: that is no red alarm, and it is not «stopped».
        for _ in 0..<7 { try await stage.second([true, true, nil]) }
        #expect(c.darkRoom.isOn)
        #expect(c.darkRoom.cameras.map(\.recording) == [true, true, nil])

        c.leaveDarkRoom()
        #expect(c.darkRoom == MultiviewDarkRoomState())
        try await stage.second([true, true, false])
        #expect(!c.darkRoom.isOn, "it never comes by itself")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func aRedAlarmTakesItAwayAndKeepsItAway() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        for _ in 0..<2 { try await stage.second([true, true, true]) }
        c.enterDarkRoom()
        #expect(c.darkRoom.isOn)
        for _ in 0..<3 where c.recordAlerts.isEmpty { try await stage.second([true, false, true]) }
        #expect(c.recordAlerts.map(\.problem) == [.stopped])
        #expect(!c.darkRoom.isOn, "in the same second as the alarm")
        c.enterDarkRoom()
        #expect(!c.darkRoom.isOn)
        c.acknowledgeRecordAlert(stage.entry(1))
        c.enterDarkRoom()
        #expect(c.darkRoom.isOn)
        c.stop()
        #expect(c.darkRoom == MultiviewDarkRoomState())
    }

    /// The finger that was on the black must not land on the button that stops the take.
    @available(macOS 14, *)
    @Test func afterAnAlarmTheStageTakesNoTouchesForAMoment() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        for _ in 0..<2 { try await stage.second([true, true, true]) }
        c.enterDarkRoom()
        c.leaveDarkRoom()
        #expect(!c.darkRoom.settles, "he took it off himself")
        c.enterDarkRoom()
        for _ in 0..<3 where c.recordAlerts.isEmpty { try await stage.second([true, false, true]) }
        #expect(!c.darkRoom.isOn && c.darkRoom.settles)
        try await stage.second([true, false, true])
        #expect(c.darkRoom == MultiviewDarkRoomState(), "also if no screen says so")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func anAmberWarningLeavesItOn() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await stage.second([false, false, false])
        c.enterDarkRoom()
        for _ in 0..<3 {
            for slot in 0..<3 {
                stage.host.facts[slot] = TakeFacts(
                    entry: stage.entry(slot), letter: c.presentation.letter(slot), name: "Camera",
                    updatedAt: stage.clock.date, batteryPercent: slot == 1 ? 9 : 90,
                    charging: false, recording: true)
            }
            try await stage.second([true, true, true])
        }
        #expect(!c.takeWarnings.warnings.isEmpty)
        #expect(c.darkRoom.isOn)
        c.stop()
    }
}
