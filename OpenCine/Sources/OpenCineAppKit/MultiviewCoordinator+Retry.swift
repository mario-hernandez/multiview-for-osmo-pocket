import Foundation
import OpenCineCore
import OpenCineMulticam

// A camera lost during a take comes back by itself, over the shared network only (block 3).
//
// The take matters more than the picture: setting a camera up over Bluetooth selects Video mode on
// it (`StationJoin`), and that may cut the clip it is recording. So nothing here ever pairs, joins
// or sets a camera up. It opens the camera's link again where it was, checking that it is the same
// one: what the stage's own repairs already do.

/// Which cameras are being looked for, as their tiles tell it. Written only when it changes.
public struct MultiviewRetryState: Hashable, Sendable {
    public enum Search: Hashable, Sendable {
        case now
        /// Seconds until the next look, in tens: a tile that counts every second redraws every
        /// second.
        case next(seconds: Int)
        /// This phone is off the network: the look waits for it.
        case noNetwork
    }

    public internal(set) var searches: [MonitorEntryID: Search] = [:]
    /// A camera records, or may still.
    public internal(set) var takeRuns = false

    public init() {}
}

/// Waits, attempts and the task of the one under way. No view reads it.
struct MultiviewRetryMemory {
    /// How long the looks stand aside after a press on Record or Stop: a camera that starts
    /// connecting changes the plan, and that closes the question the operator is reading. Long
    /// enough to read it with someone in front of the camera.
    static let yields: Duration = .seconds(30)

    /// The one look under way.
    struct Look {
        let id: Int
        let entry: MonitorEntryID
        let task: Task<Void, Never>
    }

    /// How a look ended.
    enum Outcome {
        case back, away
        /// The operator, or an order to record, took the stage meanwhile: it does not count.
        case interrupted
    }

    var take = TakeRecall()
    var retries: [MonitorEntryID: PatientRetry] = [:]
    /// Where each camera was last controlled at. A failed search leaves its last candidate in
    /// `MultiviewMember.address`, which is often another camera's.
    var addresses: [MonitorEntryID: String] = [:]
    /// This phone's address at the last pulse; nil while it was off the network.
    var phoneAddress: String?
    /// No camera is opened again until then.
    var yieldsUntil: MonotonicInstant?
    var look: Look?
    var looks = 0

    init() {}
}

/// The retries' operator copy.
public enum MultiviewRetryCopy {
    /// Why a camera is not set up again now, and the way out.
    public static let setupRefused = localized(
        "It may be recording and Bluetooth could cut the clip, so it is only looked for over Wi-Fi. If it is not recording, remove it and add it again."
    )
    public static let looking = localized("Looking for the camera over Wi-Fi…")
    public static let noNetwork = localized("No Wi-Fi · the camera is looked for as soon as it returns")
    public static let afterTheTake = localized("Connect it again when the take ends")

    public static func next(seconds: Int) -> String {
        localized("Looking for the camera over Wi-Fi · next try in \(String(seconds)) s")
    }

    /// The same after a refused setup: the tile says why Bluetooth waits.
    public static func onlyOverWiFi(seconds: Int) -> String {
        localized("It may be recording: only over Wi-Fi · next try in \(String(seconds)) s")
    }
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// Looks for lost cameras once a second, while `keepsTryingDuringTake`: during a take and ten
    /// minutes after it, one camera at a time, and only those the stage had given up on.
    func retryTick(_ pulse: MultiviewTakePulse) {
        guard keepsTryingDuringTake else { return }
        let now = clock.now()
        var heard: Set<MonitorEntryID> = []
        if pulse.hearing {
            retryMemory.take.observe(
                pulse.readings,
                unanswered: Set(
                    recordWatch.alerts.filter { $0.problem == .silent }.map(\.entry)),
                at: pulse.at)
            heard = Set(
                pulse.readings.filter { TakeRecall.isFresh($0, at: pulse.at) }.map(\.entry))
        }
        // Back on the network, or on another one: a phone that hops between known networks never
        // reads as being off them.
        let phoneAddress = pathAddress()
        let onNetwork = phoneAddress != nil
        let returned = onNetwork && phoneAddress != retryMemory.phoneAddress
        retryMemory.phoneAddress = phoneAddress
        if returned {
            retryMemory.retries = retryMemory.retries.mapValues { retry in
                var retry = retry
                retry.networkReturned(at: now)
                return retry
            }
        }

        let matters = retryMemory.take.matters(at: pulse.at)
        var lost: [Int] = []
        for slot in presentation.order where members[slot].camera != nil {
            let member = members[slot]
            if member.failureMessage == nil, let host = member.controlHost {
                retryMemory.addresses[member.entryID] = host
            }
            if member.failureMessage == MultiviewRetryCopy.setupRefused,
                setupRefusal(slot: slot) == nil
            {
                // The take is over: Reconnect sets it up again, and its tile must not say no.
                member.failureMessage = MultiviewCopy.couldNotRestore
            }
            guard matters, gaveUp(slot) else { continue }
            guard heard.contains(member.entryID) else {
                lost.append(slot)
                continue
            }
            // It still answers, so it can still be stopped: its link is not touched. If only the
            // network was lost, the stage's own repairs take it from here.
            if onNetwork, member.failureMessage == MultiviewCopy.sharedNetworkLost {
                member.pathLostAt = nil
                member.budget.reset()
                member.failureMessage = nil
            }
        }

        let kept = Set(lost.map { members[$0].entryID })
        let underWay = retryMemory.look?.entry
        retryMemory.retries = retryMemory.retries.filter {
            kept.contains($0.key) || $0.key == underWay
        }
        for entry in kept where retryMemory.retries[entry] == nil {
            retryMemory.retries[entry] = PatientRetry(lostAt: now)
        }

        if onNetwork, pulse.hearing, retryMemory.look == nil, mayLook,
            let slot = nextToLookFor(lost, at: now)
        {
            look(for: slot)
        }
        showRetries()
    }

    /// A lost camera is being opened again and no other one is connecting. It goes over the network,
    /// so nearby discovery has nothing to do for it and may go on resting.
    var onlyLostCameraConnects: Bool {
        guard let look = retryMemory.look else { return false }
        return !members.contains { $0.connecting && $0.entryID != look.entry }
    }

    /// The operator has pressed Record or Stop and may be reading its question.
    func retryYields() {
        retryMemory.yieldsUntil = clock.now() + MultiviewRetryMemory.yields
    }

    /// `slot`'s camera is being removed: whatever looks for it ends at once.
    func retryForget(slot: Int) {
        let entry = members[slot].entryID
        retryMemory.take.forget(entry)
        retryMemory.addresses[entry] = nil
        retryMemory.retries[entry] = nil
        if retryMemory.look?.entry == entry {
            retryMemory.look?.task.cancel()
            retryMemory.look = nil
        }
        showRetries()
    }

    /// The stage stopped: no attempt outlives it.
    func retryStopped() {
        if running { rememberCamerasLeftRecording() }
        retryMemory.look?.task.cancel()
        // The counter goes on: a cancelled look that ends late is nobody's.
        let looks = retryMemory.looks
        retryMemory = MultiviewRetryMemory()
        retryMemory.looks = looks
        if retry != MultiviewRetryState() { retry = MultiviewRetryState() }
    }

    /// What the tile says while a lost camera is looked for ("Looking for the camera · next try in
    /// 20 s"), in place of "Connection failed · Options". Nil when nothing looks for it.
    func retryNote(slot: Int) -> String? {
        guard keepsTryingDuringTake else { return nil }
        let refused = members[slot].failureMessage == MultiviewRetryCopy.setupRefused
        switch retry.searches[members[slot].entryID] {
        case .now?: return MultiviewRetryCopy.looking
        case .noNetwork?: return MultiviewRetryCopy.noNetwork
        case .next(let seconds)?:
            return refused
                ? MultiviewRetryCopy.onlyOverWiFi(seconds: seconds)
                : MultiviewRetryCopy.next(seconds: seconds)
        case nil: return refused && retry.takeRuns ? MultiviewRetryCopy.afterTheTake : nil
        }
    }

    /// Why `slot`'s camera must not be set up again over Bluetooth now, in the operator's words.
    /// Its setup selects a shooting mode, and the camera may be rolling. Nil lets it go on.
    /// Reconnect asks this before it leaves the shared network.
    func setupRefusal(slot: Int) -> String? {
        guard keepsTryingDuringTake else { return nil }
        let now = clock.date()
        // The last pulse is up to a second old: a camera heard recording since then counts too.
        let heardRolling = memberSlots.contains { slot in
            links[slot].recordReport.map {
                $0.recording && now.timeIntervalSince($0.receivedAt) < TakeFacts.staleAfter
            } ?? false
        }
        guard
            heardRolling || retryMemory.take.isRunning
                || retryMemory.take.mayBeRecording(members[slot].entryID, at: now)
        else { return nil }
        return MultiviewRetryCopy.setupRefused
    }

    /// An address where a camera answers for `slot`: `known` first and then, when `searching`, any
    /// host of the shared network where no other member is. It only asks whether something is
    /// there. Who it is, the link checks as it opens. An integration whose cameras are never
    /// dialled unasked gets `known` back.
    func answeringAddress(_ slot: Int, known: String, searching: Bool) async -> String? {
        let valid = StationSubnet.validAddress(known)
        guard policy.discoversByProbe else { return valid ? known : nil }
        let network = stationNetwork
        let taken = Set(
            members.indices.filter { $0 != slot }.compactMap { members[$0].controlHost }
                .map(policy.hostKey))
        if valid, !taken.contains(policy.hostKey(known)), await links[slot].probe(known, on: network)
        {
            return known
        }
        let hotspot = watchesHotspot
        guard searching, !Task.isCancelled, let local = hostPath.address(hotspot: hotspot),
            let mask = hostPath.netmask(hotspot: hotspot),
            let hosts = StationSubnet.hosts(address: local, mask: mask)
        else { return nil }
        let others = hosts.filter { !taken.contains(policy.hostKey($0)) }
        for start in stride(from: 0, to: others.count, by: probeWidth) {
            let batch = Array(others[start..<min(start + probeWidth, others.count)])
            let probes = batch.map { host in
                Task { @MainActor in await self.links[slot].probe(host, on: network) }
            }
            var answers: [Bool] = []
            for probe in probes { answers.append(await probe.value) }
            guard running, !Task.isCancelled else { return nil }
            if let index = answers.firstIndex(of: true) { return batch[index] }
        }
        return nil
    }

    // MARK: One look

    /// The stage gave up on `slot`'s camera, known by its identity. The refusal of a camera that is
    /// already on another tile is final.
    private func gaveUp(_ slot: Int) -> Bool {
        let member = members[slot]
        guard member.identity != nil, let failure = member.failureMessage else { return false }
        return member.budget.exhausted && !member.connecting && !member.recovering
            && failure != MultiviewCopy.duplicate
    }

    /// Nobody else needs the stage or the network now: not the operator, not another camera, not an
    /// order to record that waits for its answer.
    private var mayLook: Bool {
        guard running, !closing, !busy, !connectingCameras, !groupRecordingBusy else { return false }
        if let until = retryMemory.yieldsUntil, clock.now() < until { return false }
        return !members.contains { $0.recordingBusy }
    }

    /// The camera whose turn came first, in the operator's order when several came together.
    private func nextToLookFor(_ lost: [Int], at now: MonotonicInstant) -> Int? {
        var next: (slot: Int, due: MonotonicInstant)?
        for slot in lost {
            guard let retry = retryMemory.retries[members[slot].entryID], retry.isDue(at: now),
                next.map({ retry.nextAt < $0.due }) ?? true
            else { continue }
            next = (slot, retry.nextAt)
        }
        return next?.slot
    }

    private func look(for slot: Int) {
        let entry = members[slot].entryID
        let searching = retryMemory.retries[entry]?.searchesNetwork ?? false
        retryMemory.looks &+= 1
        let id = retryMemory.looks
        let task = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.bringBack(slot, searching: searching)
            self.lookEnded(id, slot: slot, outcome)
        }
        retryMemory.look = MultiviewRetryMemory.Look(id: id, entry: entry, task: task)
    }

    /// Opens `slot`'s camera again once something answers for it. A camera that is off or out of
    /// range costs one short question, and never an opened session.
    private func bringBack(_ slot: Int, searching: Bool) async -> MultiviewRetryMemory.Outcome {
        let member = members[slot]
        let known = retryMemory.addresses[member.entryID] ?? member.address
        let address = await answeringAddress(slot, known: known, searching: searching)
        guard !Task.isCancelled, mayLook, gaveUp(slot) else { return .interrupted }
        guard let address else { return .away }
        member.address = address
        await connectPreview(slot: slot)
        guard !Task.isCancelled else { return .away }
        guard member.failureMessage == nil, member.publishing else {
            // Reconnect and the journal keep where it was, not the last host that was tried.
            member.address = known
            return .away
        }
        member.budget.reset()
        return .back
    }

    private func lookEnded(_ id: Int, slot: Int, _ outcome: MultiviewRetryMemory.Outcome) {
        // Removing the camera or stopping the stage already ended it.
        guard retryMemory.look?.id == id else { return }
        retryMemory.look = nil
        let entry = members[slot].entryID
        switch outcome {
        case .back:
            host?.log("multiview: lost camera slot=\(slot) is back")
            retryMemory.retries[entry] = nil
        case .away:
            retryMemory.retries[entry]?.missed(at: clock.now())
            host?.log(
                "multiview: lost camera slot=\(slot) looks=\(retryMemory.retries[entry]?.misses ?? 0)")
        case .interrupted: break
        }
        showRetries()
    }

    /// Copies the searches to what the tiles read, when that changes.
    private func showRetries() {
        let now = clock.now()
        let onNetwork = pathAddress() != nil
        var next = MultiviewRetryState()
        next.takeRuns = retryMemory.take.isRunning
        for (entry, retry) in retryMemory.retries {
            if retryMemory.look?.entry == entry {
                next.searches[entry] = .now
            } else if !onNetwork {
                next.searches[entry] = .noNetwork
            } else {
                let seconds = Int(retry.wait(at: now).components.seconds)
                next.searches[entry] = seconds > 0 ? .next(seconds: (seconds + 9) / 10 * 10) : .now
            }
        }
        if next != retry { retry = next }
    }
}
