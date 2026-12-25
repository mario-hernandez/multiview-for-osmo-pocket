import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// One camera's facts: what was not reported stays unknown, and old facts say nothing about now.
@Suite struct TakeFactsTests {
    let start = Date(timeIntervalSince1970: 1_000)

    private func camera(updatedAt: Date? = nil, audio: AudioLevels? = nil) -> TakeFacts {
        TakeFacts(
            entry: MonitorEntryID(), letter: "A", name: "Wide", updatedAt: updatedAt, audio: audio)
    }

    @Test func whatTheCameraHasNotReportedIsUnknownNeverZero() {
        let facts = camera()
        #expect(facts.mode == nil && facts.fps == nil && facts.vertical == nil && facts.resolution == nil)
        #expect(facts.balance == nil && facts.exposure == nil && facts.iso == nil && facts.shutter == nil)
        #expect(facts.batteryPercent == nil && facts.charging == nil)
        #expect(facts.cardSeconds == nil && facts.freeBytes == nil)
        #expect(facts.audio == nil && facts.audioPeak == nil, "no report is not silence")
        #expect(facts.recording == nil && facts.hasPicture == nil && facts.playingBack == nil)
    }

    @Test func whereACameraPointsAndWhoTurnsItAreUnknownUntilItSaysSo() {
        var facts = camera()
        #expect(facts.aim == nil && facts.zoom == nil && facts.isoCeiling == nil)
        #expect(facts.following == nil && facts.drivenByApp == nil)
        facts.aim = TakeFacts.Aim(pan: -48.5, tilt: 12, at: start)
        #expect(facts.isStale(at: start), "the gimbal's hour is not the camera's")
        #expect(TakePhone(batteryPercent: 54).charging == nil)
    }

    @Test func factsGoStaleAfterSixSecondsAndWithoutAReportFromTheStart() {
        #expect(camera().isStale(at: start), "a camera that never spoke")
        let spoke = camera(updatedAt: start)
        #expect(!spoke.isStale(at: start))
        #expect(!spoke.isStale(at: start.addingTimeInterval(5.9)))
        #expect(spoke.isStale(at: start.addingTimeInterval(6)))
    }

    @Test func staleFactsAndTheTakesSilenceShareTheirLimit() {
        #expect(TakeFacts.staleAfter == RecordWatch().silentAfter)
    }

    @Test func thePeakIsTheLouderChannelAndFallsBackToItsLevel() {
        let held = camera(
            audio: AudioLevels(left: .init(level: -30, peak: -12), right: .init(level: -20)))
        #expect(held.audioPeak == -12)
        let levels = camera(audio: AudioLevels(left: .init(level: -30), right: .init(level: -20)))
        #expect(levels.audioPeak == -20)
    }
}
