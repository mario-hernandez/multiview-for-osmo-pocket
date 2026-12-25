import Foundation
import OpenCineCore
import OpenCineMulticam

// Going on as in the last shoot: its network and its cameras with one press (block 3).
//
// The cameras come in as Reconnect last cameras brings them, over Bluetooth, except those that may
// still be recording: the setup selects Video mode, which may cut a clip. Those are only opened
// over the network they were left on, and one that does not answer there waits for the operator.

/// What the last shoot's card shows. Written only when it changes.
public struct MultiviewLastShootState: Hashable, Sendable {
    public enum Step: Hashable, Sendable {
        /// Nothing happens until the operator presses.
        case offered
        /// This phone is joining the last shoot's network.
        case joining
        /// The cameras come in as they are seen, for ninety seconds at most.
        case looking
        /// Nobody is looked for any more. Cameras already coming in go on.
        case ended
    }

    /// One camera of the last shoot, as the card lists it.
    public struct Camera: Hashable, Sendable, Identifiable {
        public enum Status: Hashable, Sendable {
            case waiting, connecting, back
            /// It was seen and could not come in.
            case failed
            /// It was never seen.
            case missing
            /// It may still be recording, and it does not answer over the network.
            case unanswered
        }

        public let id: UUID
        public let letter: String
        public let name: String
        public let status: Status
        /// What it is doing while it comes in (it may ask to be approved on the camera).
        public let detail: String?
    }

    public internal(set) var step = Step.offered
    /// Why this phone did not join the network.
    public internal(set) var networkError: String?
    /// Cameras that may still be recording and did not answer over the network.
    public internal(set) var unanswered: Set<UUID> = []

    public init() {}
}

/// The task that brings the cameras back. No view reads it.
struct MultiviewLastShootMemory {
    /// How long the cameras are looked for after each press.
    static let limit: Duration = .seconds(90)

    var task: Task<Void, Never>?
    var retries: [Task<Void, Never>] = []
    /// Which press the task belongs to.
    var run = 0
    /// The card is gone: no more cameras are looked for.
    var left = false
    /// Cameras the operator has looked at: they are not recording.
    var idle: Set<UUID> = []

    init() {}
}

/// What each camera last said when it left its stage. A closed stage leaves a recording camera
/// recording on its own Wi-Fi. The journal of a closed stage keeps it (`Camera.leftRecording`), in
/// case iOS closes the app before the next one opens.
@MainActor
final class MultiviewLeftRecording {
    static let shared = MultiviewLeftRecording()
    /// By camera, whether it was recording; none for one that said nothing and was not known to.
    var cameras: [UUID: Bool] = [:]

    private init() {}
}

/// The last shoot card's operator copy.
public enum MultiviewLastShootCopy {
    public static let title = localized("Go on as last time")
    public static let stopFirst = localized(
        "If a camera is already recording, stop it first: connecting it could cut the clip.")
    public static let overWiFiFirst = localized(
        "They may still be recording: they are looked for over Wi-Fi first, which does not touch the recording."
    )
    /// The tile's failure for a camera that may still be recording.
    public static let unansweredTile = localized(
        "It does not answer over Wi-Fi and may still be recording. Look at the camera: if it is not, tap Reconnect."
    )

    static func missing(_ letters: [String]) -> String {
        letters.count == 1
            ? localized("\(letters[0]) does not show up. Is it switched on?")
            : localized("\(joined(letters)) do not show up. Are they switched on?")
    }

    static func unanswered(_ letters: [String]) -> String {
        letters.count == 1
            ? localized(
                "\(letters[0]) does not answer over Wi-Fi and may still be recording. Look at the camera."
            )
            : localized(
                "\(joined(letters)) do not answer over Wi-Fi and may still be recording. Look at the cameras."
            )
    }

    static func failed(_ letters: [String]) -> String {
        letters.count == 1
            ? localized("\(letters[0]) could not connect.")
            : localized("\(joined(letters)) could not connect.")
    }

    static func goOnWith(_ letters: [String]) -> String {
        localized("Go on with \(joined(letters))")
    }

    /// "A", "A and B", "A, B and C".
    static func joined(_ letters: [String]) -> String { MultiviewReadinessCopy.list(letters) }
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// A new stage may show the last shoot's card in place of the network wizard. The screen asks
    /// once, as it appears; nothing connects until the operator presses.
    public var offersLastShoot: Bool {
        running && !closing && choosesNetwork && !networkConfigured && !rememberedCameras.isEmpty
            && lastShootNetwork != nil
    }

    /// The network the last shoot used, without its password; nil when none is saved. It reads the
    /// app's store: ask once, not on every redraw.
    public var lastShootNetwork: MultiviewSavedNetwork? {
        guard let last = networks.last(), !last.ssid.isEmpty else { return nil }
        // The store's last one may come from setting up a single camera since then.
        if let own = rememberedNetwork, networks.password(own.ssid, own.hotspot) != nil { return own }
        return last
    }

    /// The last shoot's cameras as they are now, by their letters.
    public var lastShootCameras: [MultiviewLastShootState.Camera] {
        rememberedCameras.map { record -> MultiviewLastShootState.Camera in
            let slot = stageSlot(of: record.id)
            let status = lastShootStatus(record.id, slot: slot)
            return MultiviewLastShootState.Camera(
                id: record.id, letter: presentation.letter(slot ?? record.slot), name: record.name,
                status: status,
                detail: status == .connecting
                    ? slot.map { MultiviewCopy.shown(members[$0].status) } : nil)
        }.sorted { $0.letter < $1.letter }
    }

    /// Some camera of the last shoot may still be recording: it is looked for over Wi-Fi first.
    public var lastShootMayBeRecording: Bool {
        rememberedCameras.contains { mayStillRecord($0) }
    }

    /// The operator may choose another network: nothing is coming in and nothing is back.
    public var canChangeLastShootNetwork: Bool {
        lastShoot.step != .joining
            && !lastShootCameras.contains { $0.status == .back || $0.status == .connecting }
    }

    /// What the operator should know, naming each camera that is not here; nil while all goes well.
    public var lastShootProblem: String? {
        if let error = lastShoot.networkError { return error }
        let cameras = lastShootCameras
        func letters(_ status: MultiviewLastShootState.Camera.Status) -> [String] {
            cameras.filter { $0.status == status }.map(\.letter)
        }
        var lines: [String] = []
        let unanswered = letters(.unanswered)
        if !unanswered.isEmpty { lines.append(MultiviewLastShootCopy.unanswered(unanswered)) }
        let missing = letters(.missing)
        if !missing.isEmpty { lines.append(MultiviewLastShootCopy.missing(missing)) }
        let failed = letters(.failed)
        if !failed.isEmpty { lines.append(MultiviewLastShootCopy.failed(failed)) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// The operator's press: joins the last shoot's network and brings its cameras in as they are
    /// seen, for ninety seconds at most. Pressed again, it looks for the ones that are not here.
    public func resumeLastShoot() {
        guard running, !closing else { return }
        guard lastShootMemory.task == nil else {
            // The search is still there, on its way out since the card was taken away: it goes on.
            lastShootMemory.left = false
            return
        }
        lastShootMemory.run &+= 1
        lastShootMemory.left = false
        let run = lastShootMemory.run
        lastShootMemory.task = Task { [weak self] in
            guard let self else { return }
            await self.goOnAsLastTime()
            if self.lastShootMemory.run == run { self.lastShootMemory.task = nil }
        }
    }

    /// The operator has looked at the cameras that did not answer and they are not recording: they
    /// are set up again, over Bluetooth.
    public func connectUnansweredCameras() {
        guard running, networkConfigured, !closing, !busy else { return }
        for record in rememberedCameras {
            // Only the ones the card shows as not answering now: the operator looked at those. One
            // that came back by itself since may be recording.
            guard let slot = stageSlot(of: record.id),
                lastShootStatus(record.id, slot: slot) == .unanswered,
                let camera = members[slot].camera, remove(slot: slot)
            else { continue }
            lastShootMemory.idle.insert(record.id)
            lastShoot.unanswered.remove(record.id)
            enqueueAdd(
                camera, slot: slot, experimental: record.experimental && offersExperimentalJoin,
                remembered: record)
        }
    }

    /// The card is gone, or the operator takes a camera off the stage: no more cameras are looked
    /// for, or the one just removed would come back by itself. The ones coming in go on.
    public func leaveLastShoot() { lastShootMemory.left = true }

    /// The operator wants another network: cameras that did not come in leave the stage, because
    /// while a camera is on it the network is locked.
    public func giveUpLastShoot() {
        guard canChangeLastShootNetwork else { return }
        leaveLastShoot()
        for camera in lastShootCameras {
            if let slot = stageSlot(of: camera.id) { remove(slot: slot) }
        }
        if !lastShoot.unanswered.isEmpty { lastShoot.unanswered = [] }
    }

    /// The stage stopped: whatever was coming back stops too.
    func lastShootStopped() {
        lastShootMemory.task?.cancel()
        for retry in lastShootMemory.retries { retry.cancel() }
        // The count of presses goes on: a cancelled one that ends late is nobody's.
        let run = lastShootMemory.run &+ 1
        lastShootMemory = MultiviewLastShootMemory()
        lastShootMemory.run = run
        if lastShoot != MultiviewLastShootState() { lastShoot = MultiviewLastShootState() }
    }

    /// The stage is about to stop: the next one must not touch a camera that goes on recording.
    func rememberCamerasLeftRecording() {
        for slot in memberSlots { rememberLeftRecording(slot) }
    }

    /// `slot`'s camera is about to leave the stage, and it may go on recording.
    func rememberLeftRecording(_ slot: Int) {
        guard let id = members[slot].camera.map({ describe($0).id }) else { return }
        let left = MultiviewLeftRecording.shared
        let said = links[slot].recordReport?.recording
        if said == true || retryMemory.take.lastHeardRecording(members[slot].entryID) {
            left.cameras[id] = true
            // It has recorded since the operator looked at it.
            lastShootMemory.idle.remove(id)
        } else if said == false {
            left.cameras[id] = false
        } else if left.cameras[id] == false {
            // Not heard on this stage: it was idle before, and nobody knows about now.
            left.cameras[id] = nil
        }
    }

    // MARK: Bringing the cameras back

    private func stageSlot(of camera: UUID) -> Int? {
        members.indices.first { slot in
            members[slot].camera.map { describe($0).id == camera } ?? false
        }
    }

    private func lastShootStatus(_ camera: UUID, slot: Int?)
        -> MultiviewLastShootState.Camera.Status
    {
        guard let slot else {
            return lastShoot.step == .ended && lastShoot.networkError == nil ? .missing : .waiting
        }
        let member = members[slot]
        if member.failureMessage != nil {
            return lastShoot.unanswered.contains(camera) ? .unanswered : .failed
        }
        guard !member.connecting, !member.recovering else { return .connecting }
        return member.publishing || member.networkVerified ? .back : .connecting
    }

    /// The camera may still be recording: it was when its stage closed, or the app died without
    /// closing it. One that said it was idle and was switched off before closing is not.
    private func mayStillRecord(_ record: MultiviewStageJournal.Camera) -> Bool {
        guard !lastShootMemory.idle.contains(record.id) else { return false }
        return MultiviewLeftRecording.shared.cameras[record.id]
            ?? pendingReset.contains { $0.id == record.id }
    }

    /// The press still stands: nobody closed the stage or left the card.
    private var lastShootGoesOn: Bool {
        running && !closing && !Task.isCancelled && !lastShootMemory.left
    }

    private func goOnAsLastTime() async {
        if !networkConfigured {
            guard let network = lastShootNetwork else { return }
            lastShoot.networkError = nil
            lastShoot.step = .joining
            selectNetworkSource(hotspot: network.hotspot)
            selectNetwork(network.ssid)
            guard await configureNetwork() else {
                guard running, !closing, !Task.isCancelled else { return }
                lastShoot.networkError = networkSetupError ?? MultiviewCopy.joinNetworkFirst
                lastShoot.step = .ended
                return
            }
        }
        guard lastShootGoesOn else { return }
        lastShoot.step = .looking
        let deadline = clock.now() + MultiviewLastShootMemory.limit
        await retryLastShoot()
        while lastShootGoesOn {
            while let next = nextToFindOnTheNetwork() {
                await place(next.camera, from: next.record)
                guard lastShootGoesOn else { break }
            }
            guard lastShootGoesOn, clock.now() < deadline else { break }
            // Nothing seen until now may still be recording: those are on the stage already.
            reconnectLastCameras()
            // The adds take their tiles as soon as this waits.
            do { try await clock.sleep(.seconds(1)) } catch { return }
            guard lastShootCameras.contains(where: { $0.status == .waiting }) else { break }
        }
        guard running, !closing, !Task.isCancelled else { return }
        lastShoot.step = .ended
    }

    /// The second press: the cameras that could not come in try again, each as it did before.
    private func retryLastShoot() async {
        for camera in lastShootCameras {
            guard lastShootGoesOn else { return }
            guard let slot = stageSlot(of: camera.id) else { continue }
            switch camera.status {
            case .failed:
                lastShootMemory.retries.append(
                    Task { [weak self] in
                        guard let self else { return }
                        await self.reconnect(slot: slot)
                    })
            case .unanswered: await findOnTheNetwork(slot)
            case .waiting, .connecting, .back, .missing: break
            }
        }
    }

    /// A camera of the last shoot, seen nearby and not on the stage yet, that may be recording.
    private func nextToFindOnTheNetwork() -> (camera: Camera, record: MultiviewStageJournal.Camera)?
    {
        guard !busy, members.contains(where: { $0.camera == nil && !$0.connecting }) else {
            return nil
        }
        let seen = addable.filter { policy.seenNearby($0) }
        for record in rememberedCameras where mayStillRecord(record) {
            if let camera = seen.first(where: { describe($0).id == record.id }) {
                return (camera, record)
            }
        }
        return nil
    }

    /// Puts a camera that may be recording on its tile and opens it over the network, where it was.
    private func place(_ camera: Camera, from record: MultiviewStageJournal.Camera) async {
        let free = presentation.order.filter {
            members[$0].camera == nil && !members[$0].connecting
        }
        guard let first = free.first else { return }
        let slot = free.contains(record.slot) ? record.slot : first
        let member = members[slot]
        member.removedAddress = nil
        member.address = record.address
        member.identity = record.identity
        member.lutEnabled = record.lutEnabled
        member.experimental = record.experimental
        member.camera = camera
        revealMembers()
        persistStage()
        await findOnTheNetwork(slot)
        refreshDiscovery()
    }

    /// Opens `slot`'s camera over the shared network if it is there and it is the same one, and
    /// sends it no setup. When it is not, it waits on its tile for the operator to look at it.
    private func findOnTheNetwork(_ slot: Int) async {
        let member = members[slot]
        guard let camera = member.camera, !member.connecting, !member.recovering else { return }
        let id = describe(camera).id
        member.failureMessage = nil
        member.networkVerified = false
        member.status = MultiviewCopy.connectingPreview
        if member.identity != nil,
            let address = await answeringAddress(slot, known: member.address, searching: true)
        {
            // The operator may have taken the tile while the network answered.
            guard running, !closing, !Task.isCancelled, !member.connecting, !member.recovering,
                member.camera.map({ describe($0).id }) == id
            else { return }
            // Reconnect may have brought it in meanwhile: a live link is not opened again.
            if !member.publishing {
                member.address = address
                await connectPreview(slot: slot)
            }
        }
        guard running, !closing, !Task.isCancelled, !member.connecting, !member.recovering,
            member.camera.map({ describe($0).id }) == id
        else { return }
        if member.failureMessage == nil, member.publishing || member.networkVerified {
            member.budget.reset()
            if lastShoot.unanswered.contains(id) { lastShoot.unanswered.remove(id) }
            return
        }
        links[slot].close()
        member.budget.exhaust()
        member.status = MultiviewCopy.couldNotConnectPreview
        member.failureMessage = MultiviewLastShootCopy.unansweredTile
        lastShoot.unanswered.insert(id)
    }
}
