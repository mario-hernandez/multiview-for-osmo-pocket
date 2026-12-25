import Foundation
import OpenCineAppKit
import OpenCineMulticam
import OpenCineRelay
import Testing

/// What an order from the wrist says of the settings it cut, and what the phone tells it between takes.
@MainActor @Suite(.inSpanish) struct MultiviewWristVigilTests {
    /// Two seconds of three cameras with nothing wrong.
    @available(macOS 14, *)
    private func settle(_ stage: TakeStage, rolling: Bool) async throws {
        for _ in 0..<2 {
            for slot in 0..<3 {
                stage.host.facts[slot] = TakeFacts(
                    entry: stage.entry(slot), letter: stage.coordinator.presentation.letter(slot),
                    name: "Camera", updatedAt: stage.clock.date, mode: .video, fps: 25,
                    batteryPercent: 90, cardSeconds: 9_000, recording: rolling)
            }
            try await stage.second([rolling, rolling, rolling])
        }
    }

    /// The same settings may be on their way to every camera also during a take, so a stop cuts them
    /// too, and whoever is at the wrist does not see it on the phone.
    @available(macOS 14, *)
    @Test func anOrderThatCutsTheSettingsForAllSaysSoAlsoWhenItStops() async throws {
        for rolling in [false, true] {
            let stage = TakeStage()
            let c = stage.coordinator
            stage.host.setsAllNow = true
            await stage.open()
            try await settle(stage, rolling: rolling)
            let shown = c.wristGroup()
            let order: WatchGroupCommand = rolling ? .stopAll : .startAll
            let result = c.wristCommand(order, shown: shown)
            #expect(result.accepted, "the order is never held back")
            #expect(result.note == WatchGroupCopy.allCut(stopping: rolling))
            #expect(shown.after(order, result).advice == result.note)
            await stage.until { c.groupRecordingBusy }
            c.stop()
        }
    }

    @available(macOS 14, *)
    @Test func withNothingOnItsWayAStopSaysNothing() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await settle(stage, rolling: true)
        #expect(c.wristGroup().soundsUnrecorded == nil)
        let stopped = c.wristCommand(.stopAll, shown: c.wristGroup())
        #expect(stopped.accepted && stopped.note == nil)
        await stage.until { c.groupRecordingBusy }
        c.stop()
    }
}
