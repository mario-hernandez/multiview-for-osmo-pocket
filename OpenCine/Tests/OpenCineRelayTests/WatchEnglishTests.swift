import OpenCineCore
import OpenCineRelay
import Testing

/// The wrist in English: the same words, no longer than what a watch can show at a glance.
@Suite struct WatchEnglishTests {
    private func both<T>(_ words: () -> T) -> (english: T, spanish: T) {
        (
            OperatorWords.$spanish.withValue(false, operation: words),
            OperatorWords.$spanish.withValue(true, operation: words)
        )
    }

    private func camera(_ id: String, _ problem: WatchGroup.Problem? = nil) -> WatchGroup.Camera {
        .init(id: id, name: "Camera \(id)", recording: true, problem: problem)
    }

    /// Everything the wrist can say, with one, two and three cameras.
    private var said: [String] {
        let one = [camera("B", .stopped)]
        let three = [camera("A"), camera("B"), camera("C")]
        var all = [
            WatchGroupCopy.openPhone, WatchGroupCopy.openMultiview, WatchGroupCopy.noCameras, WatchGroupCopy.lost,
            WatchGroupCopy.closed, WatchGroupCopy.notStarted, WatchGroupCopy.noneRolling, WatchGroupCopy.unguarded,
            WatchGroupCopy.hourEnding, WatchGroupCopy.hourEnded, WatchGroupCopy.waiting, WatchGroupCopy.noAnswer,
            WatchGroupCopy.alreadyRolling, WatchGroupCopy.alreadyStopped, WatchGroupCopy.nothingMissing,
            WatchGroupCopy.mark, WatchGroupCopy.nothingToMark, WatchGroupCopy.markLost, WatchGroupCopy.soundsUnrecorded,
            WatchGroupCopy.didItSound, WatchGroupCopy.howToSilence, WatchGroupCopy.tryAgain, WatchGroupCopy.noSound,
            WatchGroupCopy.hours, WatchGroupCopy.matchCut, WatchGroupCopy.allCut(stopping: true),
            WatchGroupCopy.allCut(stopping: false), WatchGroupCopy.alerts(one), WatchGroupCopy.stillRolling(one),
            WatchGroupCopy.stillRolling(three), WatchGroupCopy.mayRoll(one), WatchGroupCopy.mayRoll(three),
            WatchGroupCopy.startMissing(one), WatchGroupCopy.startMissing(three), WatchGroupCopy.startReady(1),
            WatchGroupCopy.startReady(3), WatchGroupCopy.count(1), WatchGroupCopy.count(3), WatchGroupCopy.marked(3),
            WatchGroupCopy.card(minutes: 10, estimated: false), WatchGroupCopy.card(minutes: 3, estimated: true),
        ]
        all += [20, 10, 5].map(WatchGroupCopy.battery)
        all += [WatchGroup.Problem.stopped, .notStarted, .silent].map(WatchGroupCopy.problem)
        all += [WatchGroup.Block.busy, .unknown, .mode, .disconnected].map(WatchGroupCopy.block)
        for doubt in WatchGroupCopy.Doubt.allCases {
            all.append(WatchGroupCopy.doubt(doubt, ["B"]))
            all.append(WatchGroupCopy.doubt(doubt, ["A", "B", "C"]))
            all.append(WatchGroupCopy.doubt(doubt, ["B"], value: "30"))
            all.append(WatchGroupCopy.doubt(doubt, ["A", "B"], value: "30"))
        }
        return all
    }

    @Test func everyPhraseHasItsOwnWordsInEachLanguage() {
        let (english, spanish) = both { said }
        for (one, other) in zip(english, spanish) {
            #expect(one != other, "\(one): left without translating")
            #expect(!one.isEmpty && one.unicodeScalars.allSatisfy { $0.isASCII || $0 == "·" }, "\(one)")
        }
    }

    @Test func theEnglishReadsAsAPersonWouldSayIt() {
        OperatorWords.$spanish.withValue(false) {
            #expect(WatchGroupCopy.alerts([camera("B", .stopped), camera("C", .silent)]) == "B has stopped · C is not answering")
            #expect(WatchGroupCopy.stillRolling([camera("A"), camera("B"), camera("C")]) == "A, B and C are still recording")
            #expect(WatchGroupCopy.mayRoll([camera("C")]) == "C is not answering: it may still be recording")
            #expect(WatchGroupCopy.startReady(1) == "Record with 1 camera")
            #expect(WatchGroupCopy.startReady(2) == "Record with 2 cameras")
            #expect(WatchGroupCopy.startMissing([camera("B")]) == "Record B")
            #expect(WatchGroupCopy.card(minutes: 3, estimated: true) == "card <3 min?")
            #expect(WatchGroupCopy.doubt(.speed, ["C"], value: "30") == "C is at 30 fps")
            #expect(WatchGroupCopy.doubt(.card, ["B"], value: "60 min") == "B lacks card space for 60 min")
            #expect(
                WatchGroupCopy.startedAnyway(["B is not answering", "C is not in Video"])
                    == "Recording, but B is not answering. There is more on the iPhone")
        }
    }

    /// Screens in points as in `WatchGroupLayoutTests`, under the clock.
    @Test func itFitsOnTheSmallestAndTheLargestWatch() {
        let (english, _) = both { said }
        for (width, height) in [(172.0, 154.5), (204.0, 187.5), (207.0, 196.5)] {
            for words in english {
                let fit = WatchGroupLayout(width: width, height: height, cameras: 3, marks: true, notice: words.count)
                #expect(fit.total <= height + 0.01 && fit.button >= 46, "\(Int(width)): \(words)")
            }
        }
        for words in english { #expect(words.count <= 90, "\(words): it has to be read at a glance") }
        OperatorWords.$spanish.withValue(false) {
            for doubt in WatchGroupCopy.Doubt.allCases {
                let words = WatchGroupCopy.startedAnyway([WatchGroupCopy.doubt(doubt, ["A", "B", "C"]), "x"]) ?? ""
                #expect(words.count <= 90, "\(words): it has to be read at a glance")
            }
        }
    }

    /// One line of the watch takes both: the problem and the name of the button.
    @Test func whatGoesOnACameraLineIsShort() {
        OperatorWords.$spanish.withValue(false) {
            for text in [WatchGroup.Problem.stopped, .notStarted, .silent].map(WatchGroupCopy.problem)
                + [20, 10, 5].map(WatchGroupCopy.battery) + [WatchGroupCopy.noSound, WatchGroupCopy.hours]
            { #expect(text.count <= 20, "\(text)") }
        }
    }
}
