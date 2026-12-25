import Foundation
import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineMulticam
import Testing

/// A started stage over Core's Multiview fakes (SIMULATED), one pulse per `second()`: what the
/// tests of the take's tools (ready, warnings, report, retries, last shoot) share. Four slots on
/// 192.168.1.8/29, this phone at .10, on a manual clock.
@available(macOS 14, *)
@MainActor
final class TakeStage {
    let clock = ManualHostClock()
    let path = FakeStationHostPath()
    let commissioner = FakeStationCommissioner()
    let scanner = FakeNearbyScanner()
    let links = (0..<4).map { _ in FakeMemberLink() }
    let host = TakeHost()
    var journal: MultiviewStageJournal.Stage?
    /// By network name, for either kind of network.
    var passwords: [String: String] = [:]
    var lastNetwork: MultiviewSavedNetwork?
    private var built: MultiviewCoordinator<FakeMemberLink>!
    var coordinator: MultiviewCoordinator<FakeMemberLink> { built }

    init(saved: MultiviewStageJournal.Stage? = nil) {
        journal = saved
        let policy = MultiviewCameraPolicy<FakeStationCamera>(
            qualification: { _, _ -> MulticamQualification in .qualified }, hasPreview: { _ in true })
        let describe: @MainActor (FakeStationCamera) -> StationCameraRecord = { $0.record }
        let sighting: @MainActor (FakeStationCamera) -> String? = { $0.sightedAt }
        built = MultiviewCoordinator<FakeMemberLink>(
            links: links, policy: policy, commissioner: commissioner, scanner: scanner,
            hostPath: path, describe: describe,
            journal: MultiviewJournalStorage(
                load: { [unowned self] in self.journal },
                save: { [unowned self] in
                    self.journal = $0
                    return true
                }),
            networks: MultiviewNetworkStorage(
                password: { [unowned self] ssid, _ in self.passwords[ssid] },
                save: { _ in },
                last: { [unowned self] in self.lastNetwork }),
            sightingAddress: sighting, clock: clock.clock)
        built.host = host
    }

    func entry(_ slot: Int) -> MonitorEntryID { coordinator.members[slot].entryID }

    /// Starts the stage on "Test network" with these cameras live and reporting idle.
    func open(_ names: [String] = ["Camera A", "Camera B", "Camera C"]) async {
        coordinator.start()
        coordinator.selectNetworkSource(hotspot: false)
        coordinator.selectNetwork("Test network")
        let configured = await coordinator.configureNetwork()
        #expect(configured)
        for (slot, name) in names.enumerated() {
            let camera = FakeStationCamera(name: name)
            links[slot].place(camera, at: "192.168.1.1\(slot + 1)")
            await coordinator.add(camera, slot: slot)
            #expect(coordinator.members[slot].publishing)
            await links[slot].fakeSession.cameraReportsStatus()
            await links[slot].fakeSession.setLiveViewReady(true)
            await links[slot].syncSnapshot()
        }
        await report(names.map { _ in false })
    }

    /// What the cameras say now about their takes, on both of a link's paths. Nil says nothing.
    func report(_ recording: [Bool?]) async {
        for (slot, state) in recording.enumerated() {
            guard let state else { continue }
            links[slot].recordReport = MultiviewRecordReport(
                recording: state, receivedAt: clock.date)
            await links[slot].fakeSession.cameraReportsRecording(state)
            await links[slot].syncSnapshot()
        }
    }

    /// Reports, then lets one pulse of the stage read it.
    func second(_ recording: [Bool?] = []) async throws {
        try await clock.waitForSleeps(1)
        await report(recording)
        clock.advance(by: .seconds(1))
        await until { self.coordinator.lastTakePulse?.at == self.clock.date }
    }

    /// Yields until `condition` holds (bounded, so a broken expectation fails instead of hanging).
    func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<20_000 {
            if condition() { return }
            await Task.yield()
        }
        Issue.record("condition never held", sourceLocation: sourceLocation)
    }
}

/// The app's side of a `TakeStage`: whatever the test says the cameras and the phone report.
@MainActor
final class TakeHost: MultiviewHost {
    var facts: [Int: TakeFacts] = [:]
    var phone: TakePhone?
    var readings: [Int: MultiviewTileReadings] = [:]
    /// When the operator stopped a camera from its Live View.
    var liveViewStops: [Int: Date] = [:]
    private(set) var logChanges = 0
    /// What the tools keep between sessions: hand it to another stage's host to open the app again.
    var kept: [MultiviewTakeKey: Data] = [:]
    /// What iOS would show, by kind, and how often it was asked for permission.
    private(set) var notices: [MultiviewPhoneNotice.Kind: [MultiviewPhoneNotice]] = [:]
    private(set) var noticeQuestions = 0
    var phoneNoticesAllowed: Bool?
    var setsAllNow = false
    var chosenISOCeiling: Int?

    func takeFacts(slot: Int) -> TakeFacts? { facts[slot] }
    var phoneHealth: TakePhone? { phone }
    func shootLogChanged() { logChanges += 1 }
    func readings(slot: Int) -> MultiviewTileReadings? { readings[slot] }
    func liveViewStop(slot: Int) -> Date? { liveViewStops[slot] }
    func takeValue(_ key: MultiviewTakeKey) -> Data? { kept[key] }
    func keepTakeValue(_ value: Data?, _ key: MultiviewTakeKey) { kept[key] = value }
    func askForPhoneNotices() { noticeQuestions += 1 }
    func replacePhoneNotices(
        _ kind: MultiviewPhoneNotice.Kind, with notices: [MultiviewPhoneNotice]
    ) { self.notices[kind] = notices.isEmpty ? nil : notices }
}
