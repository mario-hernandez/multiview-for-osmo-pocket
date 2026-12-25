import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// "It sounds and you are not recording": only after a take, only like that take, and once.
@Suite struct MissedTakeTests {
    private enum Sound {
        /// The meter moves all the time, as with music or a voice.
        case music
        /// People in a break.
        case murmur
        /// The floor of the meter.
        case flat
        /// The same loud reading over and over: the levels stopped arriving.
        case frozen
        case none
    }

    /// A stage, one second at a time.
    private struct Stage {
        var entries: [MonitorEntryID]
        var watch = MissedTake()
        var second = 0
        /// Seconds at which it was said, from the last `run`.
        var said: [Int] = []

        init(_ count: Int = 3) { entries = (0..<count).map { _ in MonitorEntryID() } }

        var now: Date { Date(timeIntervalSince1970: 1_000 + TimeInterval(second)) }

        /// - Parameters:
        ///   - sounds: what each camera hears; the last one stands for the rest.
        ///   - lost: cameras that no longer answer.
        mutating func run(
            _ seconds: Int, _ sounds: [Sound], recording: Bool = false, lost: Set<Int> = []
        ) {
            said = []
            for index in 0..<seconds {
                second += 1
                let before = watch.sounds
                let facts = entries.indices.map { slot in
                    TakeFacts(
                        entry: entries[slot], letter: "A", name: "Wide",
                        updatedAt: lost.contains(slot) ? nil : now,
                        audio: levels(sounds[min(slot, sounds.count - 1)]),
                        recording: lost.contains(slot) ? nil : recording)
                }
                watch.observe(facts, waiting: !recording, at: now)
                if watch.sounds, !before { said.append(index) }
            }
        }

        private func levels(_ sound: Sound) -> AudioLevels? {
            let peak: Double? =
                switch sound {
                case .music: [-30, -21.4, -34.3, -25.7][second % 4]
                case .murmur: [-51.4, -47.1, -55.7][second % 3]
                case .flat: -60
                case .frozen: -25.7
                case .none: nil
                }
            return peak.map {
                AudioLevels(
                    left: .init(level: $0 - 4, peak: $0), right: .init(level: -60, peak: -60))
            }
        }
    }

    @Test func soundLikeTheLastTakeIsSaidInTwentySeconds() {
        var stage = Stage()
        stage.run(120, [.music], recording: true)
        stage.run(80, [.murmur])
        #expect(stage.said.isEmpty, "a break")
        stage.run(40, [.music])
        #expect(stage.said.count == 1)
        #expect((19...24).contains(stage.said.first ?? 0))
        #expect(stage.watch.sounds)
        stage.run(1, [.music], recording: true)
        #expect(!stage.watch.sounds, "it records")
    }

    @Test func applauseAfterTheStopIsNoNewsAndAnActThatGoesOnIs() {
        var stage = Stage()
        stage.run(120, [.murmur], recording: false)
        stage.run(120, [.music], recording: true)
        stage.run(45, [.music])
        #expect(stage.said.isEmpty)
        stage.run(45, [.music])
        #expect(stage.said.count == 1)
    }

    @Test func onceUntilTheSoundIsDownForAMinute() {
        var stage = Stage()
        stage.run(120, [.music], recording: true)
        stage.run(30, [.murmur])
        stage.run(30, [.music])
        #expect(stage.said.count == 1)
        stage.watch.acknowledge()
        #expect(!stage.watch.sounds)
        stage.run(300, [.music])
        #expect(stage.said.isEmpty)
        stage.run(30, [.murmur])
        stage.run(60, [.music])
        #expect(stage.said.isEmpty, "half a minute is a pause")
        stage.run(80, [.murmur])
        stage.run(40, [.music])
        #expect(stage.said.count == 1)
        stage.run(80, [.murmur])
        #expect(!stage.watch.sounds, "it is over without a tap")
    }

    @Test func oneCameraAloneIsNotEnoughUnlessItIsTheOnlyOne() {
        var stage = Stage()
        stage.run(120, [.music], recording: true)
        stage.run(40, [.murmur])
        stage.run(200, [.music, .murmur])
        #expect(stage.said.isEmpty, "somebody speaks next to one of them")
        stage.run(40, [.music, .music, .murmur])
        #expect(stage.said.count == 1)

        var alone = Stage(1)
        alone.run(120, [.music], recording: true)
        alone.run(40, [.murmur])
        alone.run(40, [.music])
        #expect(alone.said.count == 1)
    }

    @Test func withoutATakeOrWithoutLevelsItSaysNothing() {
        var fresh = Stage()
        fresh.run(60, [.murmur])
        fresh.run(200, [.music])
        #expect(fresh.said.isEmpty, "nothing to compare with")
        for sound in [Sound.frozen, .none, .flat, .murmur] {
            var stage = Stage()
            stage.run(120, [.music], recording: true)
            stage.run(40, [.murmur])
            stage.run(200, [sound])
            #expect(stage.said.isEmpty)
        }
    }

    @Test func aTakeAsQuietAsItsRoomCannotBeTold() {
        var stage = Stage()
        stage.run(300, [.murmur], recording: true)
        stage.run(300, [.murmur])
        #expect(stage.said.isEmpty)
    }

    @Test func aTestTakeDoesNotReplaceTheLastRealOne() {
        var stage = Stage()
        stage.run(120, [.music], recording: true)
        stage.run(60, [.murmur])
        stage.run(10, [.murmur], recording: true)
        stage.run(30, [.murmur])
        #expect(stage.said.isEmpty)
        stage.run(40, [.music])
        #expect(stage.said.count == 1)
    }

    @Test func aCameraLostWhileItRecordedMayBeRecordingStill() {
        var stage = Stage()
        stage.run(120, [.music], recording: true)
        stage.run(40, [.murmur], lost: [2])
        stage.run(100, [.music], lost: [2])
        #expect(stage.said.isEmpty)
    }

    @Test func aCameraLostInOneTakeDoesNotSilenceTheRestOfTheNight() {
        var stage = Stage()
        stage.run(120, [.music], recording: true)
        stage.run(80, [.murmur], lost: [2])
        stage.run(120, [.music], recording: true, lost: [2])
        stage.run(80, [.murmur], lost: [2])
        stage.run(40, [.music], lost: [2])
        #expect(stage.said.count == 1)
    }

    @Test func aPauseOfTheAppIsNotTimeHeard() {
        var stage = Stage()
        stage.run(120, [.music], recording: true)
        stage.run(40, [.murmur])
        stage.run(10, [.music])
        stage.second += 600
        stage.run(15, [.music])
        #expect(stage.said.isEmpty)
    }
}
