import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// Sound during a take: only a camera that was heard, and misses a voice another one hears.
@Suite struct AudioWatchTests {
    let a = MonitorEntryID(), b = MonitorEntryID(), c = MonitorEntryID()
    let start = Date(timeIntervalSince1970: 1_000)

    private enum Sound {
        /// Somebody speaks: the meter moves all the time.
        case voice
        /// The room's own noise.
        case room
        /// The floor of the meter.
        case flat
        case none
        /// The same loud reading over and over: the camera's levels stopped arriving.
        case frozen
    }

    private func at(_ second: Int) -> Date { start.addingTimeInterval(TimeInterval(second)) }

    private func camera(
        _ entry: MonitorEntryID, _ second: Int, _ sound: Sound, recording: Bool? = true,
        heardAt: Int? = nil
    ) -> TakeFacts {
        let peak: Double? =
            switch sound {
            case .voice: [-30, -21.4, -34.3, -25.7][second % 4]
            case .room: [-51.4, -47.1, -55.7][second % 3]
            case .flat: -60
            case .none: nil
            case .frozen: -25.7
            }
        let audio = peak.map {
            AudioLevels(left: .init(level: $0 - 4, peak: $0), right: .init(level: -60, peak: -60))
        }
        return TakeFacts(
            entry: entry, letter: "A", name: "Wide", updatedAt: at(heardAt ?? second), audio: audio,
            recording: recording)
    }

    /// The first second at which each camera is said to have stopped hearing.
    private func firstDeaf(
        _ seconds: Range<Int>, _ facts: (Int) -> [TakeFacts]
    ) -> [MonitorEntryID: Int] {
        var watch = AudioWatch()
        var first: [MonitorEntryID: Int] = [:]
        for second in seconds {
            watch.observe(facts(second), at: at(second))
            for entry in watch.deaf where first[entry] == nil { first[entry] = second }
        }
        return first
    }

    @Test func aMicrophoneThatDiesWhileTheOthersHearIsSaidInTenSeconds() {
        let first = firstDeaf(0..<60) { second in
            [camera(a, second, .voice), camera(b, second, second < 20 ? .voice : .flat),
             camera(c, second, .voice)]
        }
        #expect(first == [b: 29])
    }

    @Test func aSilentRoomNeverWarnsHoweverLong() {
        let first = firstDeaf(0..<1_200) { second in
            // Voice, ten minutes of silence in a guided practice, and voice again.
            let sound: Sound = (30..<630).contains(second) ? .flat : .voice
            return [camera(a, second, sound), camera(b, second, sound), camera(c, second, sound)]
        }
        #expect(first.isEmpty)
    }

    @Test func aCameraASecondLateAfterALongSilenceIsNotDeaf() {
        let first = firstDeaf(0..<400) { second in
            [camera(a, second, (20..<320).contains(second) ? .flat : .voice),
             camera(b, second, (20..<325).contains(second) ? .flat : .voice)]
        }
        #expect(first.isEmpty, "the silence itself does not count")
    }

    @Test func aCameraFlatFromTheStartIsUnknownNotDeaf() {
        let first = firstDeaf(0..<300) { second in
            [camera(a, second, .voice), camera(b, second, .flat), camera(c, second, .none)]
        }
        #expect(first.isEmpty)
    }

    @Test func blipsNowAndThenDoNotMakeACameraOneThatHears() {
        let first = firstDeaf(0..<300) { second in
            [camera(a, second, .voice), camera(b, second, second % 30 == 10 ? .voice : .flat)]
        }
        #expect(first.isEmpty, "its meter is almost always on the floor: that is how it hears")
    }

    @Test func aCameraThatHearsOnlyTheRoomIsNotDeaf() {
        let first = firstDeaf(0..<300) { second in
            [camera(a, second, .voice), camera(b, second, second < 20 ? .voice : .room)]
        }
        #expect(first.isEmpty, "far from the voice, but its microphone works")
    }

    @Test func aReadingThatStoppedMovingIsNobodysVoice() {
        let first = firstDeaf(0..<300) { second in
            [camera(a, second, second < 20 ? .voice : .frozen),
             camera(b, second, second < 20 ? .voice : .flat)]
        }
        #expect(first.isEmpty)
    }

    @Test func onlyVoiceMissedCountsAndHearingAnythingStartsOver() {
        var watch = AudioWatch()
        for second in 0..<10 {
            watch.observe([camera(a, second, .voice), camera(b, second, .voice)], at: at(second))
        }
        // Eight seconds missed, a sound, and eight more.
        for second in 10..<27 {
            let sound: Sound = second == 18 ? .room : .flat
            watch.observe([camera(a, second, .voice), camera(b, second, sound)], at: at(second))
        }
        #expect(watch.deaf.isEmpty)
        // The voice rests: the seconds missed wait for it.
        for second in 27..<60 {
            watch.observe([camera(a, second, .flat), camera(b, second, .flat)], at: at(second))
        }
        #expect(watch.deaf.isEmpty)
        for second in 60..<66 {
            watch.observe([camera(a, second, .voice), camera(b, second, .flat)], at: at(second))
        }
        #expect(watch.deaf == [b])
    }

    @Test func itEndsWhenTheCameraHearsAgainAndIsNewsAfterThat() {
        var watch = AudioWatch()
        func run(_ seconds: Range<Int>, _ sound: Sound) {
            for second in seconds {
                watch.observe([camera(a, second, .voice), camera(b, second, sound)], at: at(second))
            }
        }
        run(0..<10, .voice)
        run(10..<25, .flat)
        #expect(watch.deaf == [b])
        watch.acknowledge(b)
        #expect(watch.deaf.isEmpty)
        run(25..<100, .flat)
        #expect(watch.deaf.isEmpty, "the operator knows")
        run(100..<102, .room)
        run(102..<120, .flat)
        #expect(watch.deaf.isEmpty, "a crackle is not hearing again")
        run(120..<130, .voice)
        run(130..<145, .flat)
        #expect(watch.deaf == [b])
        run(145..<151, .voice)
        #expect(watch.deaf.isEmpty)
    }

    @Test func itLearnsBetweenTakesAndSpeaksOnlyOfCamerasThatRecord() {
        var watch = AudioWatch()
        func run(_ seconds: Range<Int>, _ sound: Sound, recording: Bool) {
            for second in seconds {
                watch.observe(
                    [camera(a, second, .voice, recording: recording),
                     camera(b, second, sound, recording: recording)], at: at(second))
            }
        }
        run(0..<10, .voice, recording: false)
        run(10..<60, .flat, recording: false)
        #expect(watch.deaf.isEmpty)
        run(60..<75, .flat, recording: true)
        #expect(watch.deaf == [b], "it was heard before the take")
        watch.endTake()
        #expect(watch.deaf.isEmpty)
        run(75..<80, .flat, recording: true)
        #expect(watch.deaf.isEmpty)
        run(80..<90, .flat, recording: true)
        #expect(watch.deaf == [b], "a new take says it again")
    }

    @Test func aCameraThatComesBackIsJudgedOnlyOnceItIsHeardAgain() {
        var watch = AudioWatch()
        func run(_ seconds: Range<Int>, _ sound: Sound, heardAt: Int? = nil) {
            for second in seconds {
                watch.observe(
                    [camera(a, second, .voice), camera(b, second, sound, heardAt: heardAt)],
                    at: at(second))
            }
        }
        run(0..<10, .voice)
        run(10..<30, .flat, heardAt: 9)
        // It answers, still with the level it had when it fell: that is no silence of its own.
        run(30..<60, .flat)
        #expect(watch.deaf.isEmpty)
        run(60..<65, .voice)
        run(65..<80, .flat)
        #expect(watch.deaf == [b])
        // Falling and coming back does not clear what was said of it.
        run(80..<100, .flat, heardAt: 79)
        run(100..<110, .flat)
        #expect(watch.deaf == [b])
        run(110..<117, .voice)
        #expect(watch.deaf.isEmpty)
    }

    @Test func aCameraThatGoesQuietIsNotJudged() {
        var watch = AudioWatch()
        for second in 0..<20 {
            watch.observe([camera(a, second, .voice), camera(b, second, .voice)], at: at(second))
        }
        for second in 20..<60 {
            watch.observe(
                [camera(a, second, .voice), camera(b, second, .flat, heardAt: 13)], at: at(second))
        }
        #expect(watch.deaf.isEmpty)
        // Off the stage and back, it is a camera nobody heard.
        watch.observe([camera(a, 60, .voice)], at: at(60))
        for second in 61..<90 {
            watch.observe([camera(a, second, .voice), camera(b, second, .flat)], at: at(second))
        }
        #expect(watch.deaf.isEmpty)
    }
}
