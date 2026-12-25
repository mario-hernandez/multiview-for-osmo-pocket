import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// What «Ready?» says of the light and of a battery that does not last the take.
@Suite struct TakeReadinessLightTests {
    typealias Finding = TakeReadiness.Finding
    typealias Group = TakeReadiness.Group
    let now = Date(timeIntervalSince1970: 1_000)
    let a = MonitorEntryID(), b = MonitorEntryID(), c = MonitorEntryID()

    /// A, B and C with nothing wrong, then `change`d.
    private func judge(
        minutes: Int = 60, battery: [MonitorEntryID: TimeInterval] = [:], chosenCeiling: Int? = nil,
        _ change: (String, inout TakeFacts) -> Void = { _, _ in }
    ) -> TakeReadiness {
        let level = AudioLevels(left: .init(level: -20), right: .init(level: -20))
        let facts = zip(["A", "B", "C"], [a, b, c]).map { letter, entry in
            var facts = TakeFacts(
                entry: entry, letter: letter, name: "Camera \(letter)", updatedAt: now, mode: .video,
                playingBack: false, resolution: "4K", fps: 25, vertical: false, color: "D-Log M",
                balance: .kelvin(5_600, tint: 0), exposure: .manual, iso: 400, shutter: 50,
                lens: "1×", batteryPercent: 80, charging: false, cardSeconds: 300 * 60, audio: level,
                recording: false, hasPicture: true)
            change(letter, &facts)
            return facts
        }
        var listening = TakeReadiness.Listening()
        listening.observe(facts, at: now)
        return TakeReadiness(
            facts, at: now, plannedMinutes: minutes, listening: listening, battery: battery,
            chosenCeiling: chosenCeiling)
    }

    // MARK: Flicker

    @Test func aShutterThatDoesNotGoWithTheMainsIsAmberAlsoWhenTheyAllHaveIt() {
        let slow = judge { $1.shutter = 120 }
        #expect(
            slow.findings
                == [Finding(
                    cause: .flicker, severity: .amber, entries: [a, b, c],
                    groups: [Group(entries: [a, b, c], value: .shutter(120))], hint: .shutter(50))])
        #expect(!slow.isReady)
        #expect(judge { $1.shutter = 120; $1.fps = 60 }.findings.map(\.hint) == [.shutter(100)])
        for shutter in [25, 33, 50, 100] {
            #expect(judge { $1.shutter = shutter }.isReady, "1/\(shutter)")
        }
    }

    @Test func anAutomaticShutterOrOneNobodyHasSaidDoesNotFlicker() {
        #expect(judge { $1.exposure = .auto; $1.shutter = 120 }.findings.map(\.cause) == [.exposure])
        #expect(judge { $1.shutter = nil }.findings.map(\.cause) == [.shutter])
        #expect(judge { $1.exposure = nil; $1.shutter = 120 }.findings.map(\.cause) == [.exposure])
    }

    @Test func onlyTheOneOutOfStepIsNamed() {
        let report = judge { if $0 == "B" { $1.shutter = 60 } }
        #expect(report.findings.map(\.cause) == [.shutter, .flicker])
        #expect(report.findings.map(\.entries) == [[b], [b]])
    }

    // MARK: ISO ceiling

    @Test func differentCeilingsAreAmberAndAnUnknownOneIsNoNews() {
        let report = judge { $1.exposure = .auto; $1.isoCeiling = $0 == "B" ? 6_400 : 1_600 }
        #expect(report.findings.map(\.cause) == [.exposure, .isoCeiling])
        #expect(
            report.findings.last
                == Finding(
                    cause: .isoCeiling, severity: .amber, entries: [b],
                    groups: [
                        Group(entries: [b], value: .iso(6_400)),
                        Group(entries: [a, c], value: .iso(1_600)),
                    ]))
        #expect(
            judge { $1.exposure = .auto; $1.isoCeiling = $0 == "B" ? nil : 1_600 }
                .findings.map(\.cause) == [.exposure])
    }

    @Test func automaticExposureHoldsNothingBackOnceAllHaveTheChosenCeiling() {
        let wanted = judge(chosenCeiling: 1_600) { $1.exposure = .auto; $1.isoCeiling = 1_600 }
        #expect(wanted.isReady)
        #expect(wanted.findings.map(\.severity) == [.info])
        #expect(wanted.findings.map(\.hint) == [.ceiling(1_600)])
        let amber: [(String, TakeReadiness)] = [
            ("nobody chose it", judge { $1.exposure = .auto; $1.isoCeiling = 1_600 }),
            ("another one", judge(chosenCeiling: 800) { $1.exposure = .auto; $1.isoCeiling = 1_600 }),
            (
                "B has not confirmed it",
                judge(chosenCeiling: 1_600) {
                    $1.exposure = .auto
                    $1.isoCeiling = $0 == "B" ? nil : 1_600
                }
            ),
            (
                "B is on manual",
                judge(chosenCeiling: 1_600) {
                    guard $0 != "B" else { return }
                    $1.exposure = .auto
                    $1.isoCeiling = 1_600
                }
            ),
        ]
        for (why, report) in amber {
            #expect(!report.isReady, "\(why)")
            #expect(report.findings.first?.cause == .exposure, "\(why)")
            #expect(report.findings.first?.severity == .amber, "\(why)")
        }
    }

    // MARK: Battery

    @Test func aBatteryThatDoesNotLastTheTakeIsAmberThoughItIsNotLow() {
        #expect(judge(battery: [b: 3_600]).isReady, "just enough")
        #expect(
            judge(battery: [a: 9_000, b: 3_599]).findings
                == [Finding(cause: .battery, severity: .amber, entries: [b], hint: .tooShort)])
        #expect(judge(minutes: 180, battery: [a: 9_000]).findings.map(\.entries) == [[a]])
        #expect(
            judge(battery: [b: 600]) { if $0 == "B" { $1.batteryPercent = 12 } }.findings.map(\.hint)
                == [.tooShort], "said once")
        #expect(judge(battery: [b: 600]) { if $0 == "B" { $1.charging = true } }.isReady)
    }
}
