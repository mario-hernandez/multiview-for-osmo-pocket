import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineMulticam
import Testing

/// A camera that something moved, on trial: it is seen on its tile and written in the report, and
/// it is neither an alarm nor a warning.
@MainActor @Suite struct MultiviewMovedTests {
    @available(macOS 14, *)
    private func second(
        _ stage: TakeStage, pan: Double = 0, zoom: Double = 1, recording: Bool = true
    ) async throws {
        for slot in 0..<3 {
            stage.host.facts[slot] = TakeFacts(
                entry: stage.entry(slot), letter: stage.coordinator.presentation.letter(slot),
                name: "Camera", updatedAt: stage.clock.date, recording: recording,
                zoom: slot == 0 ? zoom : 1,
                aim: .init(pan: slot == 1 ? pan : 0, tilt: 0, at: stage.clock.date))
        }
        try await stage.second([recording, recording, recording])
    }

    @available(macOS 14, *)
    @Test func itIsSeenOnItsTileAndWrittenOnce() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try await second(stage, recording: false)
        for _ in 0..<40 { try await second(stage) }
        #expect(c.moved == MultiviewMovedState())
        for _ in 0..<8 { try await second(stage, pan: 8) }
        #expect(c.moved.entries == [stage.entry(1)])
        let readings = MultiviewTileReadings(name: "Camera", hasPicture: true)
        #expect(c.tile(1, readings)?.tileNote == "It has moved: check the shot")
        #expect(c.tile(0, readings)?.tileNote == nil)
        #expect(c.takeWarnings.warnings.isEmpty && c.recordAlerts.isEmpty)
        let incidents = try #require(c.shootReport?.takes.first).incidents
        #expect(incidents.map(\.kind) == [.moved])
        #expect(incidents.map(\.letter) == ["B"])

        for _ in 0..<8 { try await second(stage, pan: 8, zoom: 2) }
        #expect(c.moved.entries == [stage.entry(0), stage.entry(1)])
        #expect(c.tile(0, readings)?.tileNote == "Its zoom has changed: check the shot")
        #expect(c.shootReport?.takes.first?.incidents.count == 2)
        c.stop()
        #expect(c.moved == MultiviewMovedState())
    }

    @available(macOS 14, *)
    @Test func aStageOffScreenJudgesNothing() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for _ in 0..<40 { try await second(stage) }
        c.setInBackground(true)
        for _ in 0..<8 { try await second(stage, pan: 8) }
        c.setInBackground(false)
        for _ in 0..<10 { try await second(stage, pan: 8) }
        #expect(c.moved.entries.isEmpty)
        c.stop()
    }
}
