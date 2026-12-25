import Foundation
import OpenCineCore
import OpenCineMulticam

// «Ready?»: whether the cameras on the stage can start this take together, and what the last press
// on Record did (block 1).

/// What the last press on Record did. It is always said: a press that sent nothing looks the same
/// as one that worked until the operator is back at the phone.
public struct MultiviewRecordNotice: Hashable, Sendable {
    /// Its count and its letters follow the cameras while it is on screen.
    public internal(set) var text: String
    /// Everything asked for happened: it leaves by itself. Anything else stays until it is touched
    /// or stops being true.
    public let complete: Bool
    /// What was asked for; nil when nothing was sent.
    public let direction: RecordDirection?
    /// Counts the notices, so the same words twice are still two.
    public let revision: Int
    let at: Date
    /// The cameras its count says did as asked.
    var counted: Set<MonitorEntryID> = []
    /// The cameras its count leaves out: idle when last heard, and never asked for anything.
    var aside: Set<MonitorEntryID> = []
    /// Whether something was recording when it was written.
    var rolling = false
}

/// Some cameras roll and these do not, and nobody has asked about them.
public struct MultiviewRecordOffer: Hashable, Sendable {
    public let entries: [MonitorEntryID]
    /// "Record B and C too".
    public let title: String
}

/// One camera in the sheet's table, a value per `MultiviewReadinessCopy.rows`.
public struct MultiviewReadinessColumn: Hashable, Sendable, Identifiable {
    public let entry: MonitorEntryID
    public let letter: String
    public let name: String
    public let values: [String]
    public var id: MonitorEntryID { entry }
}

/// What the ready button, its sheet and the record press show. Written only when it changes.
public struct MultiviewReadinessState: Hashable, Sendable {
    /// Nil while the cameras are not heard.
    public internal(set) var report: TakeReadiness?
    public internal(set) var columns: [MultiviewReadinessColumn] = []
    public internal(set) var notice: MultiviewRecordNotice?
    public internal(set) var offer: MultiviewRecordOffer?
    /// The revision of the notice whose cameras the red alarm already names.
    var alarmed: Int?

    public init() {}

    /// The notice to put on screen: the same trouble is not told twice.
    public var shownNotice: MultiviewRecordNotice? {
        guard let notice, notice.revision != alarmed else { return nil }
        return notice
    }
}

/// What the rule remembers between pulses. No view reads it.
struct MultiviewReadinessMemory {
    var listening = TakeReadiness.Listening()
    var pace = TakeReadiness.CardPace()
    /// The cameras the operator said no to: not offered again while they are the same ones.
    var declined: [MonitorEntryID] = []
    /// The cameras last told to stop, and not to record since: one that goes on, or comes back
    /// recording, is no reason to start them again.
    var stopped: Set<MonitorEntryID> = []
    /// The cameras that could join the running take, and since when they are those.
    var out: (entries: [MonitorEntryID], since: Date)?
    var notices = 0

    init() {}
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// Compares the cameras once a second. It never sends anything to them.
    func readinessTick(_ pulse: MultiviewTakePulse) {
        var next = readiness
        if pulse.hearing {
            readinessMemory.listening.observe(pulse.facts, at: pulse.at)
            readinessMemory.pace.observe(pulse.facts, at: pulse.at)
            judge(pulse, into: &next)
            // Every camera says that the take is over: the next one is another matter. One that is
            // switched off said it with its last word.
            if pulse.facts.allSatisfy({
                $0.isStale(at: pulse.at)
                    ? retryMemory.take.lastHeardIdle($0.entry) : $0.recording == false
            }) {
                readinessMemory.stopped = []
            }
        } else {
            // Just back, or off screen: what was true before is not known to be true now.
            next.report = nil
            next.columns = pulse.facts.map { column($0, known: false) }
        }
        settleNotice(pulse, in: &next)
        next.alarmed = alarmNames(next.notice, pulse) ? next.notice?.revision : nil
        next.offer = recordOffer(at: pulse.at)
        if next != readiness { readiness = next }
    }

    /// The stage stopped.
    func readinessStopped() {
        readinessMemory = MultiviewReadinessMemory()
        if readiness != MultiviewReadinessState() { readiness = MultiviewReadinessState() }
    }

    /// How long the next take is meant to last. Judged at once, not at the next second.
    public func planTake(minutes: Int) {
        presentation.plannedMinutes = minutes
        guard let pulse = lastTakePulse, pulse.hearing else { return }
        var next = readiness
        judge(pulse, into: &next)
        if next != readiness { readiness = next }
        judgeHours(pulse)
    }

    private func judge(_ pulse: MultiviewTakePulse, into state: inout MultiviewReadinessState) {
        let report = readinessReport(pulse.facts, at: pulse.at)
        state.report = pulse.facts.isEmpty ? nil : report
        state.columns = pulse.facts.map { column($0, known: !$0.isStale(at: pulse.at)) }
    }

    /// One camera's values; dashes while none of them can be shown as current.
    private func column(_ facts: TakeFacts, known: Bool) -> MultiviewReadinessColumn {
        MultiviewReadinessColumn(
            entry: facts.entry, letter: facts.letter, name: facts.name,
            values: MultiviewReadinessCopy.rows.map { cause in
                known
                    ? MultiviewReadinessCopy.cell(
                        cause, facts, sound: readinessMemory.listening.state(facts.entry),
                        pace: readinessMemory.pace.seconds(for: facts))
                    : MultiviewTally.unavailable
            })
    }

    private func readinessReport(_ facts: [TakeFacts], at now: Date) -> TakeReadiness {
        TakeReadiness(
            facts, at: now, plannedMinutes: presentation.plannedMinutes,
            listening: readinessMemory.listening, pace: readinessMemory.pace,
            battery: takeHoursMemory.hours.batterySeconds(facts, keys: batteryKeys(), at: now),
            chosenCeiling: host?.chosenISOCeiling)
    }

    // MARK: The press on Record

    /// What a press on Record reads at that moment. One camera's own press asks nothing new.
    /// - Parameter asked: what that press would do.
    func recordPress(together: Bool, asked: RecordDirection) -> MultiviewRecordPress {
        let dropped: @MainActor @Sendable () -> Void = { [weak self] in self?.recordDropped(asked) }
        guard together else { return MultiviewRecordPress(dropped: dropped) }
        return MultiviewRecordPress(
            warnings: { [weak self] plan in
                self?.retryYields()
                return self?.startWarnings(plan) ?? []
            },
            missing: { [weak self] in
                self?.retryYields()
                return self?.missingCameras()
            }, dropped: dropped)
    }

    /// Why starting `plan` now would spoil the edit, one line each.
    func startWarnings(_ plan: RecordPlan) -> [String] {
        let (report, red) = startFindings(plan)
        return red.map { MultiviewReadinessCopy.text($0, in: report) }
    }

    /// What the phone asks about before a start and the wrist mentions after it: only what is red,
    /// and only about the cameras `plan` starts or what they are compared with. A camera left out
    /// on purpose is not news, and must not hide what is.
    func startFindings(_ plan: RecordPlan) -> (report: TakeReadiness, red: [TakeReadiness.Finding]) {
        let now = clock.date()
        guard plan.direction == .start else { return (readinessReport([], at: now), []) }
        // Back on screen a moment ago every report is old, and that is no camera's fault.
        let hearing = !inBackground && now.timeIntervalSince(foregroundAt) > 3
        let started = Set(plan.targets.flatMap(\.entries))
        let asked = started.union(plan.satisfied.flatMap(\.entries))
        let report = readinessReport(takeFacts().filter { asked.contains($0.entry) }, at: now)
        let red = report.findings.filter { finding in
            guard finding.severity == .red, hearing || finding.cause != .answer else { return false }
            let named = finding.entries + finding.groups.flatMap(\.entries)
            return named.contains(where: started.contains)
        }
        return (report, red)
    }

    /// The cameras that could join the ones already rolling, which are never commanded; nil when
    /// there is none to start.
    public func missingCameras() -> MultiviewMissingCameras? {
        guard canRecordMissing else { return nil }
        let plan = recordMissingPlan
        let entries = plan.targets.flatMap(\.entries)
        return MultiviewMissingCameras(
            plan: plan, entries: entries, title: joinTitle(entries), warnings: startWarnings(plan))
    }

    /// Starts the cameras the operator was asked about, and no others.
    public func recordMissing(_ asked: MultiviewMissingCameras) async {
        guard let now = missingCameras(), now.entries == asked.entries else {
            recordDropped(.start)
            return
        }
        await record(now.plan, together: true)
    }

    private func joinTitle(_ entries: [MonitorEntryID]) -> String {
        let letters = operatorSlots.filter { entries.contains(members[$0].entryID) }
            .map(presentation.letter)
        return localized("Record \(MultiviewReadinessCopy.list(letters)) too")
    }

    /// Slots with a camera, in the operator's order.
    private var operatorSlots: [Int] { presentation.order.filter { members[$0].camera != nil } }

    /// The offer to start the others, while nothing asks for it more loudly: the red alarm has the
    /// same button. It waits three seconds, so it does not flash by before that alarm, nor change
    /// under the finger while the cameras are started one by one.
    private func recordOffer(at now: Date) -> MultiviewRecordOffer? {
        guard recordWatch.alerts.isEmpty, canRecordMissing else {
            readinessMemory.out = nil
            if !anyRecording { readinessMemory.declined = [] }
            return nil
        }
        let entries = recordMissingPlan.targets.flatMap(\.entries)
        var since = now
        if let out = readinessMemory.out, out.entries == entries { since = out.since }
        readinessMemory.out = (entries: entries, since: since)
        guard entries != readinessMemory.declined, now.timeIntervalSince(since) >= 3,
            !entries.allSatisfy(readinessMemory.stopped.contains)
        else { return nil }
        return MultiviewRecordOffer(entries: entries, title: joinTitle(entries))
    }

    /// The operator wants these cameras to stay as they are.
    public func declineRecordOffer() {
        guard let offer = readiness.offer else { return }
        readinessMemory.declined = offer.entries
        readiness.offer = nil
    }

    // MARK: What the press did

    /// A group press goes out: what the last one did is over.
    func recordNoticeStarts() {
        guard readiness.notice != nil || readiness.offer != nil else { return }
        var next = readiness
        next.notice = nil
        next.offer = nil
        readiness = next
    }

    /// A press ended without sending anything: a camera changed under it, or its question closed by
    /// itself. A press already on its way answers for itself.
    /// - Parameter asked: what the press would have done. "Press again" is said only while the red
    ///   button still does that: it stops as soon as something records.
    public func recordDropped(_ asked: RecordDirection? = nil) {
        guard !groupRecordingBusy, !operatorSlots.isEmpty else { return }
        let button: RecordDirection = anyRecording ? .stop : .start
        readiness.notice = notice(
            asked == button
                ? localized("Nothing was sent · press again")
                : localized("Nothing was sent · look at the cameras"),
            complete: false, direction: nil)
    }

    /// Every camera answered, or its time ran out. A camera counts when it confirmed, was already
    /// so, or says so itself.
    func recordFinished(_ plan: RecordPlan, _ result: RecordResult) {
        let start = plan.direction == .start
        let slots = operatorSlots
        guard !slots.isEmpty else { return }
        let group = multicamGroup()
        let already = Set(plan.satisfied.flatMap(\.entries))
        let asked = already.union(plan.targets.flatMap(\.entries))
        // Left out of a stop, and idle when it last spoke: there was nothing to stop. One that
        // never said it stays in the count.
        let aside: Set<MonitorEntryID> =
            start
            ? []
            : Set(
                slots.map { members[$0].entryID }.filter {
                    !asked.contains($0) && retryMemory.take.lastHeardIdle($0)
                })
        let counted = slots.filter { !aside.contains(members[$0].entryID) }
        let missing = counted.filter { slot in
            let entry = members[slot].entryID
            return !already.contains(entry) && result.outcome(for: entry, in: group) != .confirmed
                && !(members[slot].recordingAvailable && recordingActive(slot: slot) == start)
        }
        readiness.notice = notice(
            MultiviewReadinessCopy.outcome(
                plan.direction, of: counted.count, missing: missing.map(presentation.letter)),
            complete: missing.isEmpty, direction: plan.direction,
            counted: Set(counted.filter { !missing.contains($0) }.map { members[$0].entryID }),
            aside: aside)
    }

    /// The operator has read it.
    public func dismissRecordNotice() { readiness.notice = nil }

    /// Whether the red alarm names every camera that an unfinished start is waiting for.
    private func alarmNames(_ notice: MultiviewRecordNotice?, _ pulse: MultiviewTakePulse) -> Bool {
        guard let notice, !notice.complete, notice.direction == .start else { return false }
        let alarmed = Set(recordWatch.alerts.map(\.entry))
        let out = pulse.facts.filter { $0.recording != true || $0.isStale(at: pulse.at) }
        return !alarmed.isEmpty && out.allSatisfy { alarmed.contains($0.entry) }
    }

    /// The operator has read the alarm: what it was covering said the same.
    func recordAlarmRead() {
        guard let notice = readiness.notice, notice.revision == readiness.alarmed else { return }
        readiness.notice = nil
    }

    private func notice(
        _ text: String, complete: Bool, direction: RecordDirection?,
        counted: Set<MonitorEntryID> = [], aside: Set<MonitorEntryID> = []
    ) -> MultiviewRecordNotice {
        readinessMemory.notices += 1
        return MultiviewRecordNotice(
            text: text, complete: complete, direction: direction,
            revision: readinessMemory.notices, at: clock.date(), counted: counted, aside: aside,
            rolling: anyRecording)
    }

    /// Good news leaves after three seconds. The rest waits for the operator, but never says what is
    /// no longer so: it turns good once every camera did as asked, its count and its letters follow
    /// them meanwhile, and it goes when the cameras it counted were told otherwise since, or, when
    /// nothing was sent, once the red button does something else.
    private func settleNotice(_ pulse: MultiviewTakePulse, in state: inout MultiviewReadinessState) {
        guard var shown = state.notice else { return }
        let age = pulse.at.timeIntervalSince(shown.at)
        if shown.complete {
            if age >= 3 { state.notice = nil }
            return
        }
        // One left aside is counted again as soon as it speaks.
        let facts = pulse.facts.filter { !shown.aside.contains($0.entry) || !$0.isStale(at: pulse.at) }
        guard !facts.isEmpty, shown.direction != nil || shown.rolling == anyRecording else {
            state.notice = nil
            return
        }
        guard pulse.hearing, let direction = shown.direction else { return }
        let start = direction == .start
        let total = facts.count
        let fresh = facts.filter { !$0.isStale(at: pulse.at) }
        let saying = Set(fresh.filter { $0.recording == start }.map(\.entry))
        let counted = shown.counted.intersection(facts.map(\.entry))
        // A camera that stopped and is then switched off did stop. One that rolls has to say so.
        let done = start ? saying : saying.union(counted)
        // A report a second behind the confirmation contradicts nothing.
        let otherwise: Set<MonitorEntryID> =
            age >= 2 ? Set(fresh.filter { $0.recording == !start }.map(\.entry)) : []
        // A start is over once every camera it counted has stopped; a stop, once one rolls again.
        let over =
            start
            ? !counted.isEmpty && counted.isSubset(of: otherwise)
            : !counted.isDisjoint(with: otherwise)
        if over {
            state.notice = nil
        } else if done.count == total {
            state.notice = notice(
                MultiviewReadinessCopy.outcome(direction, of: total, missing: []), complete: true,
                direction: direction, counted: done)
        } else if age >= 2 {
            shown.text = MultiviewReadinessCopy.outcome(
                direction, of: total,
                missing: facts.filter { !done.contains($0.entry) }.map(\.letter))
            shown.counted = counted.union(saying)
            state.notice = shown
        }
    }
}

/// One line of the sheet: what is wrong, or not known, in the operator's words.
public struct MultiviewReadinessLine: Hashable, Sendable {
    public let severity: TakeReadiness.Severity
    public let text: String
    /// The cameras to look at.
    public let entries: [MonitorEntryID]
    /// Camera settings can put it right.
    public let settable: Bool
}

/// «Ready?» in the operator's words. Only letters and the values a camera prints, never a minute or
/// a percentage that moves by itself: a sentence changes only when something did.
public enum MultiviewReadinessCopy {
    /// The table's rows, in the order a camera is set up.
    public static let rows: [TakeReadiness.Cause] = [
        .mode, .frameRate, .resolution, .orientation, .color, .balance, .exposure, .iso, .shutter,
        .lens, .battery, .card, .sound,
    ]

    /// Everything in one sentence: ready, or the first thing to look at.
    public static func sentence(_ report: TakeReadiness) -> String {
        if let first = lines(report, brief: true).first, first.severity > .info { return first.text }
        let count = report.cameras.count
        return count == 1
            ? localized("Ready for \(report.plannedMinutes) min")
            : localized("All \(count) ready for \(report.plannedMinutes) min")
    }

    /// The findings, worst first. What the same cameras have not said goes in one line.
    /// - Parameter brief: in the few words that fit beside the button.
    public static func lines(_ report: TakeReadiness, brief: Bool = false)
        -> [MultiviewReadinessLine]
    {
        var lines: [MultiviewReadinessLine] = []
        var quiet: [(entries: [MonitorEntryID], causes: [TakeReadiness.Cause])] = []
        for finding in report.findings {
            if finding.severity == .unknown, finding.cause != .sound {
                if let index = quiet.firstIndex(where: { $0.entries == finding.entries }) {
                    quiet[index].causes.append(finding.cause)
                } else {
                    quiet.append((finding.entries, [finding.cause]))
                }
                continue
            }
            lines.append(
                MultiviewReadinessLine(
                    severity: finding.severity, text: text(finding, in: report, brief: brief),
                    entries: finding.entries,
                    settable: finding.severity != .unknown && settable(finding.cause)))
        }
        let unknown = quiet.map { silent in
            MultiviewReadinessLine(
                severity: .unknown,
                text: noData(names(silent.entries, in: report), silent.causes),
                entries: silent.entries, settable: false)
        }
        let below = lines.firstIndex { $0.severity <= .unknown } ?? lines.endIndex
        lines.insert(contentsOf: unknown, at: below)
        return lines
    }

    public static func text(
        _ finding: TakeReadiness.Finding, in report: TakeReadiness, brief: Bool = false
    ) -> String {
        let who = names(finding.entries, in: report)
        if finding.severity == .unknown {
            return finding.cause == .sound
                ? localized("\(who): not heard yet, say something")
                : noData(who, [finding.cause])
        }
        let says = finding.groups.map { "\(names($0.entries, in: report)) \(value($0.value))" }
            .joined(separator: ", ")
        switch finding.cause {
        case .answer: return localized("\(who): not answering")
        case .playback: return localized("\(who): showing its clips")
        case .mode: return "\(who): \(finding.groups.first.map { value($0.value) } ?? "")"
        case .frameRate, .orientation, .resolution: return says
        case .color: return localized("Color: \(says)")
        case .card: return localized("\(who): card for less than \(report.plannedMinutes) min")
        case .balance: return localized("White balance: \(says)")
        case .exposure:
            if case .ceiling(let ceiling)? = finding.hint {
                return localized("Automatic exposure, ISO up to \(String(ceiling)) on all of them")
            }
            return localized("Exposure: \(says)")
        case .iso: return "ISO: \(says)"
        case .isoCeiling: return localized("ISO ceiling: \(says)")
        case .shutter: return localized("Shutter: \(says)")
        case .flicker:
            guard case .shutter(let steady)? = finding.hint else { return says }
            let wanted = "1/\(steady)"
            return brief
                ? localized("\(says): it may flicker, set \(wanted)")
                : localized(
                    "\(says): it may flicker under these lights. Set \(wanted) and record ten seconds to check: screens and LED lights go their own way"
                )
        case .battery:
            return finding.hint == .tooShort
                ? localized("\(who): battery for less than \(report.plannedMinutes) min")
                : localized("\(who): low battery")
        case .sound: return localized("\(who): no sound")
        case .lens: return localized("Lens: \(says)")
        }
    }

    /// What a group press did: how many cameras of the stage are now as asked, and which to look at.
    public static func outcome(_ direction: RecordDirection, of total: Int, missing: [String])
        -> String
    {
        let done = total - missing.count
        let start = direction == .start
        if missing.isEmpty {
            guard total > 1 else {
                return start ? localized("Recording") : localized("Recording stopped")
            }
            return start ? localized("All \(total) are recording") : localized("All \(total) stopped")
        }
        guard total > 1 else { return localized("The camera did not confirm · look at it") }
        guard done > 0 else {
            return start
                ? localized("No camera confirmed · look at them")
                : localized("No camera confirmed that it stopped · look at them")
        }
        // One key for one camera and another for several: their sentences are not the same.
        let who = list(missing)
        if missing.count == 1 {
            return start
                ? localized("\(done) of \(total) are recording · look at \(who)")
                : localized("\(done) of \(total) stopped · \(who) may still be recording")
        }
        return start
            ? localized("\(done) of \(total) are recording · check \(who)")
            : localized("\(done) of \(total) stopped · check \(who), they may still be recording")
    }

    /// "A", "A and B", "A, B and C".
    public static func list(_ words: [String]) -> String {
        guard let last = words.last, words.count > 1 else { return words.first ?? "" }
        return localized("\(words.dropLast().joined(separator: ", ")) and \(last)")
    }

    static func names(_ entries: [MonitorEntryID], in report: TakeReadiness) -> String {
        list(report.cameras.filter { entries.contains($0.entry) }.map(\.letter))
    }

    private static func noData(_ who: String, _ causes: [TakeReadiness.Cause]) -> String {
        localized("\(who): no data on \(list(causes.map(name)))")
    }

    /// Camera settings has a control for it.
    private static func settable(_ cause: TakeReadiness.Cause) -> Bool {
        switch cause {
        case .mode, .frameRate, .color, .resolution, .balance, .exposure, .iso, .isoCeiling,
            .shutter, .flicker:
            true
        case .answer, .playback, .orientation, .card, .battery, .sound, .lens: false
        }
    }

    /// The thing itself, inside a sentence.
    public static func name(_ cause: TakeReadiness.Cause) -> String {
        switch cause {
        case .answer: localized("answer")
        case .playback: localized("clips")
        case .mode: localized("mode")
        case .frameRate: localized("frame rate")
        case .orientation: localized("orientation")
        case .color: localized("color")
        case .card: localized("card")
        case .resolution: localized("resolution")
        case .balance: localized("white balance")
        case .exposure: localized("exposure")
        case .iso: "ISO"
        case .isoCeiling: localized("ISO ceiling")
        case .shutter: localized("shutter")
        case .flicker: localized("flicker")
        case .battery: localized("battery")
        case .sound: localized("sound")
        case .lens: localized("lens")
        }
    }

    /// The same at the head of a row.
    public static func title(_ cause: TakeReadiness.Cause) -> String {
        let name = name(cause)
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    private static func value(_ value: TakeReadiness.Value) -> String {
        switch value {
        case .mode(let mode): self.mode(mode)
        case .framesPerSecond(let fps): "\(fps)p"
        case .vertical(let vertical): vertical ? localized("vertical") : localized("horizontal")
        case .name(let name): name
        case .balance(let balance): self.balance(balance)
        case .exposure(let exposure):
            exposure == .auto ? localized("automatic") : localized("manual")
        case .iso(let iso): "\(iso)"
        case .shutter(let shutter): "1/\(shutter)"
        }
    }

    private static func mode(_ mode: TakeFacts.Mode) -> String {
        switch mode {
        case .video: localized("video")
        case .slowMotion: localized("slow motion")
        case .timelapse: localized("timelapse")
        case .hyperlapse: localized("hyperlapse")
        case .photo: localized("photo")
        case .other: localized("not in normal video")
        }
    }

    private static func balance(_ balance: TakeFacts.Balance) -> String {
        switch balance {
        case .auto: return localized("automatic")
        case .kelvin(let kelvin, let tint):
            guard let tint, tint != 0 else { return "\(kelvin)K" }
            return "\(kelvin)K \(tint > 0 ? "+" : "")\(tint)"
        }
    }

    /// The worst thing said of one camera in a row of the table: its ISO row also has the ceiling,
    /// and its shutter row the flicker.
    public static func severity(
        of entry: MonitorEntryID, row: TakeReadiness.Cause, in report: TakeReadiness
    ) -> TakeReadiness.Severity? {
        let also: TakeReadiness.Cause? =
            row == .iso ? .isoCeiling : row == .shutter ? .flicker : nil
        return [row, also].compactMap { $0 }.compactMap { report.severity(of: entry, $0) }.max()
    }

    /// One camera's value in the table; a dash while it has not said it.
    static func cell(
        _ cause: TakeReadiness.Cause, _ facts: TakeFacts, sound: TakeReadiness.Listening.State,
        pace: Int?
    ) -> String {
        let unknown = MultiviewTally.unavailable
        switch cause {
        case .answer: return unknown
        case .playback, .mode:
            if facts.playingBack == true { return localized("clips") }
            return facts.mode.map(mode) ?? unknown
        case .frameRate: return facts.fps.map { "\($0)p" } ?? unknown
        case .orientation: return facts.vertical.map { value(.vertical($0)) } ?? unknown
        case .color: return facts.color ?? unknown
        case .resolution: return facts.resolution ?? unknown
        case .balance: return facts.balance.map(balance) ?? unknown
        case .exposure: return facts.exposure.map { value(.exposure($0)) } ?? unknown
        case .iso:
            // Like the shutter below: an automatic one moves by itself.
            if facts.exposure == .auto {
                return facts.isoCeiling.map { localized("up to \(String($0))") }
                    ?? localized("automatic")
            }
            return facts.iso.map { "\($0)" } ?? unknown
        case .shutter:
            // An automatic shutter moves by itself: it would rewrite the table all the time.
            if facts.exposure == .auto { return localized("automatic") }
            return facts.shutter.map { "1/\($0)" } ?? unknown
        case .isoCeiling: return facts.isoCeiling.map { "\($0)" } ?? unknown
        case .flicker: return unknown
        case .lens: return facts.lens ?? unknown
        case .battery: return facts.batteryPercent.map { "\($0)%" } ?? unknown
        case .card:
            if let seconds = facts.cardSeconds { return "\(seconds / 60) min" }
            if let pace { return "≈ \(pace / 60) min" }
            return facts.freeBytes.map { "\($0 / 1_000_000_000) GB" } ?? unknown
        case .sound:
            switch sound {
            case .heard: return localized("heard")
            case .silent: return localized("no sound")
            case .unknown: return unknown
            }
        }
    }
}
