import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import Testing

/// Until what hour the stage lasts, as the ready sheet says it and the warnings read it.
@MainActor @Suite struct MultiviewTakeHoursTests {
    private static let working = "Worked out as if they all recorded from now on"

    /// What the app reads from a camera with nothing wrong, then `change`d.
    @available(macOS 14, *)
    private func tell(
        _ stage: TakeStage, _ slot: Int, battery: Int = 80, recording: Bool = false,
        _ change: (inout TakeFacts) -> Void = { _ in }
    ) {
        var facts = TakeFacts(
            entry: stage.entry(slot), letter: stage.coordinator.presentation.letter(slot),
            name: "Camera", updatedAt: stage.clock.date, mode: .video, playingBack: false,
            resolution: "4K", fps: 25, vertical: false, color: "D-Log M",
            balance: .kelvin(5_600, tint: 0), exposure: .manual, iso: 400, shutter: 50, lens: "1×",
            batteryPercent: battery, charging: false, cardSeconds: 95 * 60,
            audio: AudioLevels(left: .init(level: -20), right: .init(level: -20)),
            recording: recording, hasPicture: true)
        change(&facts)
        stage.host.facts[slot] = facts
    }

    /// The stage has seen these cameras, and this phone, spend a point every two minutes.
    @available(macOS 14, *)
    private func remember(_ stage: TakeStage) throws {
        let start = Date(timeIntervalSinceReferenceDate: -100_000)
        var keys: [MonitorEntryID: String] = [:]
        for slot in 0..<3 {
            keys[stage.entry(slot)] = try #require(stage.coordinator.members[slot].camera)
                .id.uuidString
        }
        var hours = TakeHours()
        for second in 0...700 {
            let now = start.addingTimeInterval(TimeInterval(second))
            let percent = 90 - second / 120
            let facts = (0..<3).map { slot in
                TakeFacts(
                    entry: stage.entry(slot), letter: "", name: "", updatedAt: now,
                    resolution: "4K", fps: 25, batteryPercent: percent, charging: false,
                    recording: true)
            }
            hours.observe(
                facts, keys: keys, phone: TakePhone(batteryPercent: percent, charging: false),
                at: now)
        }
        let learned = try #require(hours.battery.data)
        stage.host.kept[.batteryPace] = learned
    }

    @available(macOS 14, *)
    private func hour(_ stage: TakeStage, in seconds: Int) -> String {
        MultiviewTakeHoursCopy.hour(
            TakeHours.settled(
                stage.clock.date.addingTimeInterval(TimeInterval(seconds)), shown: nil))
    }

    @available(macOS 14, *)
    @Test func theFirstNightItSaysWhatItDoesNotKnow() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for slot in 0..<3 { tell(stage, slot) }
        try await stage.second()
        let line = try #require(c.takeHours.line)
        #expect(line.text == "Until \(hour(stage, in: 95 * 60)) at most · A, card")
        #expect(line.warning == nil)
        #expect(
            line.notes == [
                "Battery of A, B and C: known once you have recorded for a while", Self.working,
            ])
        #expect(c.readiness.report.map { MultiviewReadinessCopy.sentence($0) } == "All 3 ready for 60 min")

        c.setInBackground(true)
        try await stage.second()
        #expect(c.takeHours == MultiviewTakeHoursState(), "nothing is known off screen")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func theNextOneItNamesTheFirstThatRunsOut() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try remember(stage)
        for slot in 0..<3 { tell(stage, slot, battery: slot == 1 ? 40 : 80) }
        for _ in 0..<2 { try await stage.second() }
        #expect(
            c.takeHours.line?.text
                == "They last until \(hour(stage, in: 35 * 120)) · B runs out first, battery")
        #expect(c.takeHours.line?.warning == nil)
        #expect(c.takeHours.line?.notes == [Self.working])
        #expect(c.readiness.report?.isReady == true)

        // Said at once, in amber, and without asking anything new before a take.
        c.planTake(minutes: 90)
        #expect(c.takeHours.line?.warning == "Not enough for 90 min")
        let report = try #require(c.readiness.report)
        #expect(MultiviewReadinessCopy.sentence(report) == "B: battery for less than 90 min")
        #expect(c.recordContext(slot: nil).press.warnings(c.recordPlan(slot: nil)).isEmpty)
        #expect(c.takeHours.short.isEmpty, "no take runs")
        c.stop()
    }

    @available(macOS 14, *)
    @Test func thePhoneCountsAndABatteryThatChargesDoesNot() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try remember(stage)
        stage.host.phone = TakePhone(batteryPercent: 30, charging: false)
        for slot in 0..<3 {
            tell(stage, slot, battery: slot == 2 ? 10 : 80) { $0.charging = slot == 2 }
        }
        for _ in 0..<2 { try await stage.second() }
        #expect(
            c.takeHours.line?.text
                == "They last until \(hour(stage, in: 25 * 120)) · this phone runs out first, battery")
        #expect(c.takeHours.line?.warning == "Not enough for 60 min")
        #expect(
            c.takeHours.line?.notes
                == ["Not counting the battery of C, which is charging", Self.working])
        c.stop()
    }

    @available(macOS 14, *)
    @Test func inATakeOnlyTheCameraThatDoesNotReachItsEndIsShort() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        try remember(stage)
        for _ in 0..<6 {
            for slot in 0..<3 { tell(stage, slot, battery: slot == 1 ? 30 : 80, recording: true) }
            try await stage.second([true, true, true])
        }
        #expect(c.lastTakePulse?.take?.running == true)
        #expect(c.takeHours.short.map(\.entry) == [stage.entry(1)])
        #expect(c.takeHours.short.first?.limit == .battery)
        let left = try #require(c.takeHours.short.first).until.timeIntervalSince(stage.clock.date)
        #expect(left <= 25 * 120 && left > 25 * 120 - 600)

        for slot in 0..<3 { tell(stage, slot, battery: slot == 1 ? 30 : 80) }
        try await stage.second([false, false, false])
        #expect(c.takeHours.short.isEmpty)
        c.stop()
    }

    /// Eleven minutes of take, heard every four seconds.
    @available(macOS 14, *)
    @Test func whatATakeTeachesIsKeptWithoutTheNameOfAnyCamera() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for step in 0..<165 {
            try await stage.clock.waitForSleeps(1)
            for slot in 0..<3 { tell(stage, slot, battery: 90 - step * 4 / 120, recording: true) }
            await stage.report([true, true, true])
            stage.clock.advance(by: .seconds(4))
            await stage.until { c.lastTakePulse?.at == stage.clock.date }
        }
        #expect(c.takeHours.line?.text?.hasPrefix("They last until") == true)
        let entry = stage.entry(0)
        let key = try #require(c.members[0].camera).id.uuidString
        c.stop()
        let kept = try #require(stage.host.kept[.batteryPace])
        #expect(!String(decoding: kept, as: UTF8.self).contains("Camera"))
        let again = TakeHours(battery: TakeHours.BatteryPace(data: kept))
        let facts = TakeFacts(
            entry: entry, letter: "A", name: "", updatedAt: stage.clock.date, resolution: "4K",
            fps: 25, batteryPercent: 80)
        let left = again.batterySeconds([facts], keys: [entry: key], at: stage.clock.date)[entry]
        #expect(abs((left ?? 0) - 75 * 120) < 300, "\(left ?? 0)")
    }

    // MARK: Words

    @available(macOS 14, *)
    @Test func theLightIsSaidInFewWordsByTheButtonAndInFullInTheSheet() async throws {
        let stage = TakeStage()
        let c = stage.coordinator
        await stage.open()
        for slot in 0..<3 { tell(stage, slot) { $0.shutter = 120 } }
        try await stage.second()
        var report = try #require(c.readiness.report)
        #expect(
            MultiviewReadinessCopy.sentence(report)
                == "A, B and C 1/120: it may flicker, set 1/50")
        let line = try #require(MultiviewReadinessCopy.lines(report).first)
        #expect(line.text.contains("record ten seconds") && line.settable)
        let entry = stage.entry(0)
        #expect(MultiviewReadinessCopy.severity(of: entry, row: .shutter, in: report) == .amber)
        #expect(MultiviewReadinessCopy.severity(of: entry, row: .iso, in: report) == nil)

        for slot in 0..<3 {
            tell(stage, slot) { $0.exposure = .auto; $0.isoCeiling = slot == 1 ? 6_400 : 1_600 }
        }
        try await stage.second()
        report = try #require(c.readiness.report)
        #expect(
            MultiviewReadinessCopy.lines(report).map(\.text) == [
                "Exposure: A, B and C automatic", "ISO ceiling: B 6400, A and C 1600",
            ])
        #expect(
            c.readiness.columns.map { $0.values.contains("up to 6400") } == [false, true, false])

        stage.host.chosenISOCeiling = 1_600
        for slot in 0..<3 { tell(stage, slot) { $0.exposure = .auto; $0.isoCeiling = 1_600 } }
        try await stage.second()
        report = try #require(c.readiness.report)
        #expect(MultiviewReadinessCopy.sentence(report) == "All 3 ready for 60 min")
        #expect(
            MultiviewReadinessCopy.lines(report).map(\.text)
                == ["Automatic exposure, ISO up to 1600 on all of them"])
        c.stop()
    }
}
