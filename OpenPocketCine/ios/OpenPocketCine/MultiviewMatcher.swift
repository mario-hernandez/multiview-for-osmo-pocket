import Foundation
import Observation
import OpenCineAppKit
import OpenCineCore
import OpenCineMulticam
import OpenPocketViewCore

/// Copies one camera's settings to the others, one camera at a time and never while any of them
/// records (block 6): the only part of the take's tools that sends anything to a camera.
///
/// It drives the editor the settings popup uses (`openCameraSettings`), with its lease and its own
/// methods, one value after another. A value is done when the camera reports it in the tile's
/// `latestSettings`, never because it was sent or because the editor already shows it. It never
/// changes a shooting mode, and it leaves every editor closed.
///
/// With values `picked` by hand it is the page «All» instead (`MultiviewSession.forAll`): every
/// camera takes the same ones, none is copied, and it may send while they record if the operator
/// has just said yes to that.
@MainActor @Observable
final class MultiviewMatcher {
    /// One value for one camera.
    struct Step: Identifiable, Equatable {
        let value: CameraMatchValue
        /// What the camera had.
        let before: CameraMatchValue?
        /// What can be done with it.
        let verdict: CameraMatchVerdict
        /// How it ended; nil until it did.
        var outcome: CameraMatchOutcome?
        var id: CameraMatchSetting { value.setting }
    }

    /// One camera and what it would take, or took, to match.
    struct Camera: Identifiable, Equatable {
        let id: UUID
        let letter: String
        let name: String
        var steps: [Step]
        var hasChanges: Bool { steps.contains { $0.verdict == .change } }
    }

    /// Why nothing can be sent now.
    enum Obstacle: Equatable {
        case recording
        /// The camera to copy is not answering.
        case silent
        /// The camera to copy is not in plain video.
        case notInVideo
    }

    /// The value a camera is answering for.
    struct Asking: Equatable {
        let camera: UUID
        let setting: CameraMatchSetting
    }

    private struct Interruption: Error {
        let why: CameraMatchSkip
    }

    /// The camera being changed, with the editor opened for it.
    private struct Turn {
        let session: MultiviewSession
        let tile: MultiviewSession.Tile
        let editor: AppModel
        let index: Int
    }

    /// The camera to copy; nil is the first one, A.
    var reference: UUID? { didSet { forget() } }
    var groups: Set<CameraMatchGroup> = Set(CameraMatchGroup.allCases) { didSet { forget() } }
    /// What the camera to copy has on automatic goes to manual, on it and on the others.
    var fixesAutomatic = true { didSet { forget() } }
    /// The values chosen for every camera; nil while it copies one camera to the others.
    var picked: [CameraMatchValue]? { didSet { forget() } }

    private(set) var running = false
    /// The last run, camera by camera; empty before the first.
    private(set) var report: [Camera] = []
    private(set) var asking: Asking?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// No press counts before this: see `press`.
    @ObservationIgnored private var quietUntil: MonotonicInstant?
    /// Only while it sends with the operator's yes: what each camera said of its take when he gave
    /// it. One that had said nothing is not here.
    @ObservationIgnored private var takeAtPress: [UUID: Bool]?

    /// Puts one value on the wire through the tile's open editor. Tests replace it; production
    /// uses the editor's own methods.
    @ObservationIgnored var transmit: @MainActor (CameraMatchValue, CameraSession) -> Void = {
        MultiviewMatcher.send($0, through: $1)
    }
    @ObservationIgnored var clock: HostClock = .live

    /// How long a camera has to say that it has the value (Pocket's window for a record order).
    static let window: Duration = .seconds(8)
    /// After a refusal, how long its own report may still say otherwise.
    static let grace: Duration = .seconds(1)
    /// A format or a color moves other values and brings new lists a moment later.
    static let settling: Duration = .milliseconds(1500)
    static let poll: Duration = .milliseconds(100)
    /// A poll that took longer than this means that the app was put to sleep.
    static let gap: Duration = .seconds(3)
    static let doubleTap: Duration = .milliseconds(500)
    /// How long a camera has to say its ISO ceiling before its old word is dropped.
    static let hearing: Duration = .seconds(1)
    /// A new ceiling is never pushed: it is asked for this long after the order, and then every
    /// second.
    static let firstReread: Duration = .milliseconds(500)
    static let rereads: Duration = .seconds(1)

    init(picked: [CameraMatchValue]? = nil) { self.picked = picked }

    static func send(_ value: CameraMatchValue, through editor: CameraSession) {
        switch value {
        case .format(let format):
            editor.setVideoFormat(resolution: format.resolution, frameRate: format.frameRate)
        case .color(let mode): editor.setColorMode(mode)
        case .exposure(let mode): editor.setExpoMode(mode)
        case .iso(let index): editor.setISO(index)
        case .nativeISO:
            if case .iso(let index) = value.resolved(on: editor.status) { editor.setISO(index) }
        case .isoLimit(let limit): editor.setIsoLimit(limit)
        // Only a camera that is already on manual gets here: no hidden order goes with it.
        case .shutter(let denominator): editor.setShutterDenom(denominator, ensureManual: false)
        case .whiteBalance(let balance):
            if balance.mode == .auto {
                editor.setWhiteBalanceAuto(tint: balance.tint)
            } else {
                editor.setWhiteBalanceCustom(kelvin: balance.kelvin, tint: balance.tint)
            }
        case .focus(let mode): editor.setFocusMode(mode)
        }
    }

    // MARK: What differs

    /// The camera to copy: the operator's choice while it is on the stage, else the first one.
    func sourceTile(_ session: MultiviewSession) -> MultiviewSession.Tile? {
        let tiles = Self.tiles(session)
        return tiles.first { $0.id == reference } ?? tiles.first
    }

    /// The cameras on the stage in the operator's order: A, B, C.
    static func tiles(_ session: MultiviewSession) -> [MultiviewSession.Tile] {
        session.presentation.order.filter { session.tiles.indices.contains($0) }
            .map { session.tiles[$0] }.filter { $0.camera != nil }
    }

    /// Whether the camera to copy decides something by itself.
    func hasAutomatic(_ session: MultiviewSession) -> Bool {
        guard let status = sourceTile(session)?.latestSettings else { return false }
        return CameraMatch.values(from: status, fixingAutomatic: true)
            != CameraMatch.values(from: status, fixingAutomatic: false)
    }

    /// Every value of the camera to copy, ticked or not; the picked ones on the page «All».
    func wanted(_ session: MultiviewSession) -> [CameraMatchValue] {
        if let picked { return picked }
        guard let source = sourceTile(session) else { return [] }
        return CameraMatch.values(from: source.latestSettings, fixingAutomatic: fixesAutomatic)
    }

    /// What each camera would need now. The camera to copy is among them only while some of its
    /// automatic values are to be fixed: it goes first, with those alone. Picked values are for
    /// every camera, in the operator's order.
    func cameras(_ session: MultiviewSession) -> [Camera] {
        let source = picked == nil ? sourceTile(session) : nil
        guard picked != nil || source != nil else { return [] }
        let values = wanted(session).filter { groups.contains(CameraMatchGroup($0.setting)) }
        let others = Self.tiles(session).filter { $0 !== source }
        return ([source].compactMap { $0 } + others).compactMap { tile in
            guard let slot = session.tiles.firstIndex(where: { $0 === tile }),
                let camera = tile.camera
            else { return nil }
            let status = tile.latestSettings
            let own = tile === source ? values.filter { !$0.isReported(by: status) } : values
            guard !own.isEmpty else { return nil }
            // The last values of a camera that is not there prove nothing.
            let connected = session.controlsAvailable(for: tile) || Self.isDemonstration
            let steps = CameraMatch.plan(own, on: status, model: camera.model).map { step in
                Step(
                    value: step.value,
                    before: CameraMatchValue.current(step.value.setting, in: status),
                    verdict: connected ? step.verdict : .blocked(.noControl))
            }
            return Camera(
                id: tile.id, letter: session.presentation.letter(slot), name: camera.name,
                steps: steps)
        }
    }

    /// The made-up cameras of the review have no link: their page is drawn, and a press sends
    /// nothing, because the run asks for the link itself.
    private static var isDemonstration: Bool {
        #if DEBUG
            return MultiviewUIReview.isActive
        #else
            return false
        #endif
    }

    /// What the page shows: how the last run left each value, or what its camera says since.
    func shown(_ session: MultiviewSession) -> [Camera] {
        let now = cameras(session)
        guard !report.isEmpty else { return now }
        guard !running else { return report }
        let past: [Camera] = report.map { past in
            guard let camera = now.first(where: { $0.id == past.id }) else { return past }
            var past = past
            for index in past.steps.indices {
                guard let step = camera.steps.first(where: { $0.id == past.steps[index].id })
                else { continue }
                past.steps[index] = Self.latest(past.steps[index], now: step)
            }
            return past
        }
        // The button counts every camera that differs now: none of them is missing above it.
        return past + now.filter { camera in !report.contains { $0.id == camera.id } }
    }

    /// The last run's word on one value, while it still is the camera's.
    private static func latest(_ past: Step, now step: Step) -> Step {
        // The camera to copy has another value since: that word was about the old one.
        guard past.value == step.value else { return step }
        var past = past
        let confirmed = past.outcome?.isConfirmed == true
        if step.verdict == .same {
            if !confirmed { past.outcome = .already }
            return past
        }
        if confirmed { return step }
        guard case .skipped(let why)? = past.outcome else { return past }
        switch why {
        // What ended the run stays said: these values were never sent.
        case .recording, .stopped: return past
        // Its link is back, or it is at 1× now: the reason is gone with it.
        default: return step.verdict == .blocked(why) ? past : step
        }
    }

    /// Letters of the cameras that are not on the lens of the one to copy: the numbers can match
    /// and the picture will not.
    func otherLenses(_ session: MultiviewSession) -> [String] {
        guard let source = sourceTile(session), let zoom = source.latestSettings.zoomFactor else {
            return []
        }
        return session.presentation.order.compactMap { slot in
            guard session.tiles.indices.contains(slot), session.tiles[slot] !== source,
                session.tiles[slot].camera != nil,
                let other = session.tiles[slot].latestSettings.zoomFactor,
                !CamFov.matches(other, zoom)
            else { return nil }
            return session.presentation.letter(slot)
        }
    }

    /// An order to record or to stop is on its way: nothing goes out with it, whatever he said.
    private func isOrdering(_ session: MultiviewSession) -> Bool {
        session.coordinator.groupRecordingBusy || session.tiles.contains { $0.recordingBusy }
    }

    /// Whether a camera records, is about to, or may still be recording without answering.
    private func isRolling(_ session: MultiviewSession) -> Bool {
        let stage = session.coordinator
        return stage.anyRecording || stage.recordWatch.isWatching || isOrdering(session)
    }

    /// Picked values can be sent now, but they may be seen in a clip: the operator has to say yes
    /// first. The same rule that would stop them, so no press is left without an answer.
    func needsYes(_ session: MultiviewSession) -> Bool {
        picked != nil && isRolling(session) && !isOrdering(session)
    }

    /// The take is no longer what it was when the operator pressed. A camera that said nothing
    /// then (it was coming back) is taken at its first word: that is not a change.
    private func takeMoved(_ session: MultiviewSession) -> Bool {
        guard var known = takeAtPress else { return isRolling(session) }
        if isOrdering(session) { return true }
        for tile in session.tiles {
            guard let active = tile.recordingActive else { continue }
            if let before = known[tile.id], before != active { return true }
            known[tile.id] = active
        }
        takeAtPress = known
        return false
    }

    /// Why nothing can be sent now. With picked values only an order on its way stops them: a take
    /// needs a yes instead (`needsYes`).
    func obstacle(_ session: MultiviewSession) -> Obstacle? {
        if picked != nil { return isOrdering(session) ? .recording : nil }
        if isRolling(session) { return .recording }
        guard let source = sourceTile(session),
            let slot = session.tiles.firstIndex(where: { $0 === source }),
            let facts = session.takeFacts(slot: slot), !facts.isStale(at: Date()),
            let films = CameraMatch.filmsVideo(source.latestSettings)
        else { return .silent }
        return films ? nil : .notInVideo
    }

    // MARK: The run

    /// The page's one button: Match, or Stop while it copies. The second tap of a double one is
    /// not another order: it would stop what has just started, or send again what has just been
    /// stopped. Whether this one counted. `whileRolling` is the operator's yes to a change that
    /// will be seen in the clips: it is good for this press alone, and it never stops anything.
    @discardableResult
    func press(_ session: MultiviewSession, whileRolling: Bool = false) -> Bool {
        if whileRolling, running { return false }
        let now = clock.now()
        if let quietUntil, now < quietUntil { return false }
        quietUntil = now + Self.doubleTap
        if running { stop() } else { start(session, whileRolling: whileRolling) }
        return true
    }

    func start(_ session: MultiviewSession, whileRolling: Bool = false) {
        guard task == nil else { return }
        task = Task {
            await match(session, whileRolling: whileRolling)
            task = nil
        }
    }

    /// Nothing more is sent; what was on its way stays unconfirmed.
    func stop() { task?.cancel() }

    /// The page forgets the last run: another choice, or opened again.
    func forget() { if !running, !report.isEmpty { report = [] } }

    func match(_ session: MultiviewSession, whileRolling: Bool = false) async {
        // One editor at a time: the two pages never send at once.
        guard !running, !session.matcher.running, !session.forAll.running else { return }
        report = []
        guard obstacle(session) == nil, whileRolling || !needsYes(session) else { return }
        running = true
        if picked != nil, whileRolling {
            var known: [UUID: Bool] = [:]
            for tile in session.tiles { known[tile.id] = tile.recordingActive }
            takeAtPress = known
        }
        defer {
            asking = nil
            takeAtPress = nil
            running = false
            quietUntil = clock.now() + Self.doubleTap
        }
        report = cameras(session)
        var ending: CameraMatchSkip?
        for index in report.indices {
            guard let tile = session.tiles.first(where: { $0.id == report[index].id }) else {
                continue
            }
            var why = ending ?? .noControl
            if ending == nil {
                do {
                    try await copy(to: tile, at: index, in: session)
                } catch {
                    why = (error as? Interruption)?.why ?? .stopped
                    // A lost camera costs its own values; a take or the operator ends it for all.
                    if why != .noControl { ending = why }
                }
            }
            close(index, tile, because: why)
        }
        for camera in report {
            let confirmed = camera.steps.filter { $0.outcome?.isConfirmed == true }.count
            ControlLiveLog.line(
                "multiview: match \(camera.letter) confirmed \(confirmed) of \(camera.steps.count)")
        }
    }

    /// No value is left without its word, and none stays done that its camera no longer says.
    private func close(
        _ index: Int, _ tile: MultiviewSession.Tile, because why: CameraMatchSkip
    ) {
        for step in report[index].steps.indices {
            let reported = report[index].steps[step].value.isReported(by: tile.latestSettings)
            switch report[index].steps[step].outcome {
            case nil: report[index].steps[step].outcome = .skipped(why)
            case .done?, .already?:
                if !reported { report[index].steps[step].outcome = .unconfirmed }
            case .refused?, .unconfirmed?:
                if reported { report[index].steps[step].outcome = .done }
            case .skipped?: break
            }
        }
    }

    private func copy(
        to tile: MultiviewSession.Tile, at index: Int, in session: MultiviewSession
    ) async throws {
        if Task.isCancelled { throw Interruption(why: .stopped) }
        if takeMoved(session) { throw Interruption(why: .recording) }
        guard session.controlsAvailable(for: tile) else { throw Self.unreachable(session) }
        if report[index].steps.contains(where: { $0.id == .isoLimit }) {
            try await hearCeiling(of: tile, in: session)
        }
        let values = report[index].steps.map(\.value)
        let plan = CameraMatch.plan(values, on: tile.latestSettings, model: tile.camera?.model)
        guard plan.contains(where: { $0.verdict == .change }) else {
            // Nothing to send: its editor stays closed.
            for (step, planned) in plan.enumerated() {
                if case .blocked(let why) = planned.verdict {
                    report[index].steps[step].outcome = .skipped(why)
                } else {
                    report[index].steps[step].outcome = .already
                }
            }
            return
        }
        guard let editor = session.openCameraSettings(tile) else { throw Self.unreachable(session) }
        // Another editor opened meanwhile is the operator's: it stays.
        defer { if tile.controlsModel === editor { session.closeCameraSettings() } }
        let had = tile.latestSettings
        defer { noteMoved(index, from: had, tile) }
        let turn = Turn(session: session, tile: tile, editor: editor, index: index)
        var sent = false
        for step in values.indices {
            let outcome = try await ask(step, turn, afterChange: sent)
            report[index].steps[step].outcome = outcome
            switch outcome {
            case .done, .refused, .unconfirmed: sent = true
            case .already, .skipped: break
            }
        }
        guard sent else { return }
        // Some values move others after they are confirmed (a color can bring its own ISO, by the
        // camera or by the app's native ISO rule): look again, and once more if one had to be sent.
        for retries in [true, false] {
            try await pause(turn)
            let moved = values.indices.filter {
                report[index].steps[$0].outcome?.isConfirmed == true
                    && !values[$0].isReported(by: tile.latestSettings)
            }
            if moved.isEmpty { return }
            for step in moved {
                let before = report[index].steps[step].outcome
                var outcome = CameraMatchOutcome.unconfirmed
                if retries { outcome = try await ask(step, turn, afterChange: true) }
                // One that came back by itself is what it was: done stays done.
                report[index].steps[step].outcome = outcome == .already ? before : outcome
            }
        }
    }

    /// A camera never says its ISO ceiling by itself, and the last one heard may be older than a
    /// change made in its own settings: it is asked again before anything is believed. One that
    /// does not answer is not known to have any. No editor is open yet.
    private func hearCeiling(
        of tile: MultiviewSession.Tile, in session: MultiviewSession
    ) async throws {
        guard tile.latestSettings.movesISO == true else { return }
        let start = clock.now()
        var asked: [UInt16] = []
        var askAt = start
        while true {
            if Task.isCancelled { throw Interruption(why: .stopped) }
            // An editor open now is the operator's.
            if session.tiles.contains(where: { $0.controlsModel != nil }) {
                throw Interruption(why: .stopped)
            }
            if takeMoved(session) { throw Interruption(why: .recording) }
            guard session.controlsAvailable(for: tile) else { throw Self.unreachable(session) }
            if asked.contains(where: { Self.saidCeiling($0, tile) }) { return }
            let now = clock.now()
            if now - start >= Self.hearing { break }
            if now >= askAt {
                if let sequence = tile.askIsoLimit() { asked.append(sequence) }
                askAt = now + Self.firstReread
            }
            do { try await clock.sleep(Self.poll) } catch { throw Interruption(why: .stopped) }
            if clock.now() - now > Self.gap { throw Interruption(why: .stopped) }
        }
        tile.latestSettings.isoLimit = nil
    }

    /// The camera answered this reading of its ceiling, and with a value.
    private static func saidCeiling(_ sequence: UInt16, _ tile: MultiviewSession.Tile) -> Bool {
        guard let reply = tile.responses[sequence], reply.cmdSet == 2, reply.cmdId == 0x8E else {
            return false
        }
        return CameraParam.parseGetReply(reply.payload)?.pid == CameraParam.isoLimit.rawValue
    }

    /// A color can bring its own ISO and a format its own shutter. With the exposure ticked they are
    /// put back; left out, nobody asked for them to move, so the page says that they did.
    private func noteMoved(
        _ index: Int, from had: CameraStatus, _ tile: MultiviewSession.Tile
    ) {
        guard !groups.contains(.exposure),
            report[index].steps.contains(where: {
                ($0.id == .color || $0.id == .format) && $0.verdict == .change
            })
        else { return }
        for setting in [CameraMatchSetting.iso, .shutter] {
            guard let old = CameraMatchValue.current(setting, in: had),
                let new = CameraMatchValue.current(setting, in: tile.latestSettings), new != old
            else { continue }
            report[index].steps.append(
                Step(value: new, before: old, verdict: .change, outcome: .done))
        }
    }

    /// Sends one value, if the camera lacks it and can take it, and waits for the camera to say
    /// that it has it.
    private func ask(
        _ step: Int, _ turn: Turn, afterChange: Bool
    ) async throws -> CameraMatchOutcome {
        let tile = turn.tile
        let value = report[turn.index].steps[step].value
        let model = tile.camera?.model
        asking = Asking(camera: tile.id, setting: value.setting)
        defer { asking = nil }
        func judged() -> CameraMatchVerdict {
            CameraMatch.verdict(value, on: tile.latestSettings, model: model)
        }
        // A camera changing its format may keep quiet for a moment.
        guard try await wait(Self.window, turn, until: { turn.editor.session.controlLinkReady })
        else { throw Self.unreachable(turn.session) }
        if afterChange {
            // Its new lists may still be on their way.
            _ = try await wait(Self.settling, turn) {
                if case .blocked = judged() { return false }
                return true
            }
        }
        switch judged() {
        case .same: return .already
        case .blocked(let why): return .skipped(why)
        case .change: break
        }
        // Nothing is awaited between this look and the order.
        try holds(turn)
        let heard = Set(tile.responses.keys)
        let hadPicture = tile.previewFresh
        // From here on the camera has been asked: only it can say how this ends.
        report[turn.index].steps[step].outcome = .unconfirmed
        transmit(value.resolved(on: tile.latestSettings), turn.editor.session)
        var refusedAt: MonotonicInstant?
        // A ceiling is read back, and its readings travel under the number of its order: a no to
        // one of them, or to the picture's flip, is not a no to the ceiling. So a no only counts
        // once a reading asked after it still says another value.
        let isCeiling = value.setting == .isoLimit
        var readings: [UInt16] = []
        var afterNo: [UInt16] = []
        var readAt = clock.now() + Self.firstReread
        let answered = try await wait(Self.window, turn) {
            if value.isReported(by: tile.latestSettings) { return true }
            if refusedAt == nil, Self.refused(value, tile, heard: heard.union(readings)) {
                refusedAt = clock.now()
            }
            guard isCeiling else {
                return refusedAt.map { clock.now() - $0 >= Self.grace } ?? false
            }
            if afterNo.contains(where: { Self.saidCeiling($0, tile) }) { return true }
            if clock.now() >= readAt {
                if let sequence = tile.askIsoLimit() {
                    readings.append(sequence)
                    if refusedAt != nil { afterNo.append(sequence) }
                }
                readAt = clock.now() + Self.rereads
            }
            return false
        }
        guard value.isReported(by: tile.latestSettings) else {
            return answered ? .refused : .unconfirmed
        }
        switch value {
        case .format:
            report[turn.index].steps[step].outcome = .done
            try await pause(turn)
            // The encoder has started over: its picture comes back before anything else is asked.
            if hadPicture { _ = try await wait(Self.window, turn) { tile.previewFresh } }
        case .color:
            report[turn.index].steps[step].outcome = .done
            try await pause(turn)
        default: break
        }
        return .done
    }

    /// The camera answered this order with a no.
    private static func refused(
        _ value: CameraMatchValue, _ tile: MultiviewSession.Tile, heard: Set<UInt16>
    ) -> Bool {
        tile.responses.contains { sequence, reply in
            !heard.contains(sequence) && reply.cmdSet == 2 && reply.cmdId == value.command
                && !CameraReply.parse(reply.payload).isSuccess
        }
    }

    /// This camera takes no order now. With the app off the screen none does: that is not the
    /// camera's fault, and it ends the copy for all.
    private static func unreachable(_ session: MultiviewSession) -> Interruption {
        Interruption(why: session.applicationActive ? .noControl : .stopped)
    }

    /// Throws once this editor is no longer ours to use, or the take has changed.
    private func holds(_ turn: Turn) throws {
        try owns(turn)
        if takeMoved(turn.session) { throw Interruption(why: .recording) }
        if Task.isCancelled { throw Interruption(why: .stopped) }
    }

    private func owns(_ turn: Turn) throws {
        guard turn.tile.controlsModel !== turn.editor else { return }
        // Any other open editor is the operator's; none means that the camera was lost.
        let taken = turn.session.tiles.contains { $0.controlsModel != nil }
        throw Interruption(why: taken ? .stopped : .noControl)
    }

    /// Waits for `condition`, at most `limit`: false when the time ran out.
    private func wait(
        _ limit: Duration, _ turn: Turn, until condition: () -> Bool
    ) async throws -> Bool {
        let start = clock.now()
        while true {
            try owns(turn)
            if condition() { return true }
            try holds(turn)
            let now = clock.now()
            if now - start >= limit { return false }
            do { try await clock.sleep(Self.poll) } catch { throw Interruption(why: .stopped) }
            // The app slept: what the cameras said is old, and one may be recording since.
            if clock.now() - now > Self.gap { throw Interruption(why: .stopped) }
        }
    }

    private func pause(_ turn: Turn) async throws {
        _ = try await wait(Self.settling, turn) { false }
    }
}

extension MultiviewSession {
    /// The ready sheet offers the match page.
    var matchesCameras: Bool { true }
    /// A take asked for on the wrist cuts the copy, and the wrist says so.
    var copiesSettings: Bool { matcher.running }
}
