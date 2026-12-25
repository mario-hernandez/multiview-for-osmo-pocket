import Foundation
import MonitorUI
import OpenCineAppKit
import OpenCineMulticam
import OpenPocketViewCore
import SwiftUI

/// The light the operator wants on every camera: ISO, shutter and degrees. What is nil is left as
/// each camera has it. It keeps what he meant, not what was sent: «native» stays native when a
/// camera changes its color.
struct MultiviewAllChoice: Equatable {
    enum ISO: Equatable {
        /// Fixed at the native ISO of each camera's own color.
        case native
        /// Automatic, and never above this.
        case upTo(IsoLimit)
    }

    var iso: ISO?
    /// N of 1/N.
    var shutter: Int?
    var balance: WhiteBalance?

    static let ceilings: [IsoLimit] = [.max800, .max1600, .max3200, .max6400]
    /// The two that cover whole cycles of the lamps on a 50 Hz mains.
    static let shutters = [50, 100]
    static let kelvins = [3200, 4000, 4400, 5600]

    /// In the order they are sent, and only what a camera can be given.
    var values: [CameraMatchValue] {
        var values: [CameraMatchValue] = []
        switch iso {
        case .native?: values.append(.nativeISO)
        case .upTo(let limit)?: values.append(.isoLimit(limit))
        case nil: break
        }
        if let shutter { values.append(.shutter(shutter)) }
        if let balance = Self.valid(balance) { values.append(.whiteBalance(balance)) }
        return values
    }

    var ceiling: Int? {
        guard case .upTo(let limit)? = iso else { return nil }
        return limit.ceiling
    }

    /// Degrees chosen by hand carry no tint.
    static func byHand(_ kelvin: Int) -> WhiteBalance? { valid(.custom(kelvin: kelvin, tint: 0)) }

    /// The degrees and the tint a camera uses now. Nil while it does not say them: on automatic it
    /// reports none of its own, and what it measures may be missing or out of range.
    static func balance(like status: CameraStatus) -> WhiteBalance? {
        valid(WhiteBalance.lockingAuto(status) ?? status.whiteBalance)
    }

    private static func valid(_ balance: WhiteBalance?) -> WhiteBalance? {
        guard let balance, balance.mode == .custom,
            WhiteBalance.kelvinLadder.contains(balance.kelvin)
        else { return nil }
        return balance
    }

    // MARK: Between sessions

    private static let isoKey = "multiview.all.iso"
    private static let shutterKey = "multiview.all.shutter"
    private static let kelvinKey = "multiview.all.kelvin"
    private static let tintKey = "multiview.all.tint"

    /// A kept value that is no longer one of the choices is left out.
    static func load(_ defaults: UserDefaults?) -> Self {
        var choice = Self()
        guard let defaults else { return choice }
        let iso = defaults.string(forKey: isoKey)
        if iso == "native" {
            choice.iso = .native
        } else if let limit = ceilings.first(where: { String($0.ceiling) == iso }) {
            choice.iso = .upTo(limit)
        }
        choice.shutter = shutters.first { $0 == defaults.integer(forKey: shutterKey) }
        choice.balance = valid(
            .custom(
                kelvin: defaults.integer(forKey: kelvinKey),
                tint: defaults.integer(forKey: tintKey)))
        return choice
    }

    func save(_ defaults: UserDefaults?) {
        guard let defaults else { return }
        let iso: String? =
            switch self.iso {
            case .native?: "native"
            case .upTo(let limit)?: String(limit.ceiling)
            case nil: nil
            }
        let balance = Self.valid(self.balance)
        defaults.set(iso, forKey: Self.isoKey)
        defaults.set(shutter, forKey: Self.shutterKey)
        defaults.set(balance?.kelvin, forKey: Self.kelvinKey)
        defaults.set(balance?.tint, forKey: Self.tintKey)
    }
}

extension MultiviewSession {
    /// The settings popup offers «All».
    var setsAllCameras: Bool { true }
    /// Something is being sent to every camera: the wrist says that an order cut it short.
    var setsAllNow: Bool { forAll.running }
    /// «Ready?» judges the cameras' ceilings against it.
    var chosenISOCeiling: Int? { allChoice.ceiling }

    /// The page opens on what was last sent, and nothing goes out for that. Every camera is asked
    /// for its ceiling: the one it said may be older than a change made in its own settings.
    func openAll() -> MultiviewAllChoice {
        forAll.picked = allChoice.values
        for tile in MultiviewMatcher.tiles(self) { tile.forgetIsoLimit() }
        return allChoice
    }

    /// This is what the operator wants on all of them, from now on and at the next shoot.
    func keepAll(_ choice: MultiviewAllChoice) {
        guard choice != allChoice else { return }
        allChoice = choice
        choice.save(takeValues)
    }
}

/// What the page's one button does now.
enum MultiviewAllAction: Equatable {
    case stop
    /// Nothing is chosen yet.
    case choose
    /// Every camera says that it has all of it.
    case already
    /// They differ, but none can take it: each one says why.
    case nothing
    /// An order to record or to stop is on its way.
    case ordering
    /// Letters of the cameras that would change; `rolling` asks for a yes first.
    case send([String], rolling: Bool)

    @MainActor static func now(_ session: MultiviewSession) -> Self {
        let copier = session.forAll
        if copier.running { return .stop }
        guard copier.picked?.isEmpty == false else { return .choose }
        // Before the cameras: none of them takes a setting while an order is on its way.
        if copier.obstacle(session) != nil { return .ordering }
        let cameras = copier.cameras(session)
        let letters = cameras.filter(\.hasChanges).map(\.letter)
        guard !letters.isEmpty else {
            let verdicts = cameras.flatMap(\.steps).map(\.verdict)
            return !verdicts.isEmpty && verdicts.allSatisfy { $0 == .same } ? .already : .nothing
        }
        return .send(letters, rolling: copier.needsYes(session))
    }
}

/// Light for every camera at once: ISO, shutter and degrees (block A). The settings popup shows it
/// under its tab «All». `session.forAll` does the work.
struct MultiviewAllPanel: View {
    let session: MultiviewSession
    @State private var choice = MultiviewAllChoice()

    var body: some View {
        // What the cameras report is read again once a second; the sending redraws by itself.
        TimelineView(.periodic(from: .now, by: 1)) { second in
            MultiviewAllForm(session: session, now: second.date, choice: choice, choose: choose)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { choice = session.openAll() }
        // Nothing is sent to a camera from a page that nobody is looking at.
        .onDisappear { session.forAll.stop() }
    }

    private func choose(_ next: MultiviewAllChoice) {
        guard !session.forAll.running else { return }
        choice = next
        session.forAll.picked = next.values
    }
}

private struct MultiviewAllForm: View {
    let session: MultiviewSession
    let now: Date
    let choice: MultiviewAllChoice
    let choose: (MultiviewAllChoice) -> Void
    @State private var asksFirst = false

    private var copier: MultiviewMatcher { session.forAll }

    var body: some View {
        let tiles = MultiviewMatcher.tiles(session)
        let action = MultiviewAllAction.now(session)
        VStack(spacing: 8) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Group {
                        iso(tiles)
                        shutter
                        balance(tiles.first)
                    }
                    // What is on its way is what was chosen when he pressed.
                    .disabled(copier.running)
                    cards(tiles)
                }
                .padding(.vertical, 2)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Outside the scroll: «Stop» is always in sight.
            button(action)
        }
        // What the cameras already have is what he wants on them, though nothing was sent.
        .onChange(of: alreadyThere(action), initial: true) { _, had in
            if let had { session.keepAll(had) }
        }
    }

    /// The page's choice, once every camera says that it has it. Not before the page has opened:
    /// until then the copier still holds the last one.
    private func alreadyThere(_ action: MultiviewAllAction) -> MultiviewAllChoice? {
        action == .already && copier.picked == choice.values ? choice : nil
    }

    // MARK: What to choose

    private func iso(_ tiles: [MultiviewSession.Tile]) -> some View {
        let bases = Set(tiles.map { CamCapIso.baseISO(colorMode: $0.latestSettings.colorMode) })
        let base: Int? = bases.count == 1 ? (bases.first ?? nil) : nil
        return section("ISO") {
            HStack(spacing: 6) {
                leave(choice.iso == nil, "iso") { $0.iso = nil }
                chip(String(localized: "Native, fixed"), choice.iso == .native, "iso.native") {
                    $0.iso = .native
                }
            }
            caption(String(localized: "Automatic, up to"))
            HStack(spacing: 6) {
                ForEach(MultiviewAllChoice.ceilings, id: \.self) { limit in
                    chip(
                        String(limit.ceiling), choice.iso == .upTo(limit), "iso.\(limit.ceiling)",
                        detail: MultiviewAllCopy.over(limit.ceiling, base: base)
                    ) { $0.iso = .upTo(limit) }
                }
            }
            switch choice.iso {
            case .native?:
                caption(
                    String(localized:
                            "400 in D-Log and 1600 in D-Log2, where it gives the widest range. It never moves: if the lights go down, the picture goes dark."
                    ))
            case .upTo?:
                caption(
                    String(localized: "The camera keeps choosing its ISO and never goes above this."))
            case nil: EmptyView()
            }
        }
    }

    private var shutter: some View {
        section(String(localized: "Shutter")) {
            HStack(spacing: 6) {
                leave(choice.shutter == nil, "shutter") { $0.shutter = nil }
                ForEach(MultiviewAllChoice.shutters, id: \.self) { denominator in
                    chip("1/\(denominator)", choice.shutter == denominator, "shutter.\(denominator)") {
                        $0.shutter = denominator
                    }
                }
            }
            caption(String(localized: "Only for cameras on manual exposure."))
        }
    }

    private func balance(_ first: MultiviewSession.Tile?) -> some View {
        let kelvin = choice.balance?.kelvin
        let like = first.flatMap { answers($0) ? MultiviewAllChoice.balance(like: $0.latestSettings) : nil }
        let letter = first?.letter ?? "A"
        return section(String(localized: "Color temperature")) {
            HStack(spacing: 6) {
                leave(choice.balance == nil, "kelvin") { $0.balance = nil }
                ForEach(MultiviewAllChoice.kelvins, id: \.self) { value in
                    chip(String(value), choice.balance == MultiviewAllChoice.byHand(value), "kelvin.\(value)") {
                        $0.balance = MultiviewAllChoice.byHand(value)
                    }
                }
            }
            HStack(spacing: 6) {
                step(-100, from: kelvin, "minus", String(localized: "Lower"), "kelvin.less")
                Text(choice.balance.map(MultiviewAllCopy.balance) ?? "\u{2014}")
                    .font(MonitorTheme.font(13, weight: .semibold))
                    .foregroundStyle(MonitorTheme.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("multiview.all.kelvin.now")
                step(100, from: kelvin, "plus", String(localized: "Raise"), "kelvin.more")
                chip(
                    like.map {
                        String(localized: "Like \(letter) \u{00B7} \(MultiviewAllCopy.balance($0))")
                    } ?? String(localized: "\(letter) does not say its degrees"),
                    false, "kelvin.like"
                ) { if let like { $0.balance = like } }
                .disabled(like == nil)
            }
            if let balance = choice.balance {
                caption(
                    balance.tint == 0
                        ? String(localized: "The tint goes to 0 on all of them.")
                        : String(localized: "All of them take its tint too."))
            }
        }
    }

    private func step(
        _ change: Int, from kelvin: Int?, _ symbol: String, _ label: String, _ identifier: String
    ) -> some View {
        let next = kelvin.flatMap { MultiviewAllChoice.byHand($0 + change) }
        return Button {
            guard let next else { return }
            var changed = choice
            changed.balance = next
            choose(changed)
        } label: {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(next == nil ? MonitorTheme.faint : MonitorTheme.text)
        .disabled(next == nil)
        .accessibilityLabel(label)
        .accessibilityIdentifier("multiview.all.\(identifier)")
    }

    private func leave(
        _ selected: Bool, _ what: String, _ change: @escaping (inout MultiviewAllChoice) -> Void
    ) -> some View {
        chip(String(localized: "Leave it"), selected, "\(what).none", change: change)
    }

    private func chip(
        _ title: String, _ selected: Bool, _ identifier: String, detail: String? = nil,
        change: @escaping (inout MultiviewAllChoice) -> Void
    ) -> some View {
        MultiviewAllChip(title: title, detail: detail, selected: selected) {
            var next = choice
            change(&next)
            choose(next)
        }
        .accessibilityIdentifier("multiview.all.\(identifier)")
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(MonitorTheme.font(10, weight: .semibold))
                .foregroundStyle(MonitorTheme.muted).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(MonitorTheme.font(11)).foregroundStyle(MonitorTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: What each camera says

    /// The camera has spoken lately: its values are now's.
    private func answers(_ tile: MultiviewSession.Tile) -> Bool {
        guard let slot = session.tiles.firstIndex(where: { $0 === tile }),
            let facts = session.takeFacts(slot: slot)
        else { return false }
        return !facts.isStale(at: Date())
    }

    private func cards(_ tiles: [MultiviewSession.Tile]) -> some View {
        let shown = copier.shown(session)
        let asking = copier.asking
        return VStack(spacing: 8) {
            ForEach(tiles) { tile in
                card(tile, steps: shown.first { $0.id == tile.id }?.steps ?? [], asking: asking)
            }
        }
    }

    private func card(
        _ tile: MultiviewSession.Tile, steps: [MultiviewMatcher.Step],
        asking: MultiviewMatcher.Asking?
    ) -> some View {
        let status = tile.latestSettings
        let speaks = answers(tile)
        // What a camera that is not there would need is not known; how the last sending left it is.
        let rows = speaks ? steps : steps.filter { $0.outcome != nil }
        return VStack(alignment: .leading, spacing: 5) {
            Text(MultiviewAllCopy.title(tile.letter ?? "", speaks ? status.colorMode : nil))
                .font(MonitorTheme.font(12, weight: .semibold)).foregroundStyle(MonitorTheme.text)
            if speaks {
                caption(MultiviewAllCopy.now(status))
                if MultiviewAllCopy.isAtCeiling(status) {
                    warning(String(localized: "It is already at its ceiling"))
                }
            } else {
                warning(String(localized: "Not answering"))
            }
            if let why = MultiviewMatchCopy.onlyReason(rows) {
                // One that is there and takes nothing for a moment, because an order is on its way
                // to it, has not been lost.
                let gone = !speaks || copier.obstacle(session) != nil
                if why != .noControl || !gone { warning(MultiviewAllCopy.text(why)) }
            } else {
                ForEach(rows) { step in
                    let current = MultiviewMatcher.Asking(camera: tile.id, setting: step.id)
                    row(step, status: status, asking: asking == current)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multiview.all.camera.\(tile.letter ?? "")")
    }

    private func row(
        _ step: MultiviewMatcher.Step, status: CameraStatus, asking: Bool
    ) -> some View {
        let has = step.outcome?.isConfirmed ?? (step.verdict == .same)
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(MultiviewAllCopy.change(step, on: status))
                    .font(MonitorTheme.font(13)).foregroundStyle(MonitorTheme.text)
                if !asking, !has, let note = MultiviewAllCopy.note(step) { warning(note) }
            }
            Spacer(minLength: 0)
            if asking {
                ProgressView()
            } else if has {
                Image(systemName: "checkmark").foregroundStyle(.green)
                    .accessibilityLabel(String(localized: "Confirmed by the camera"))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(MonitorTheme.font(11)).foregroundStyle(MonitorTheme.digitalCrop)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The button

    private func button(_ action: MultiviewAllAction) -> some View {
        let others = choice.balance == nil ? [] : copier.otherLenses(session)
        let named = others.formatted(.list(type: .and))
        let source = MultiviewMatcher.tiles(session).first?.letter ?? "A"
        var sends = false
        var rolling = false
        if case .send(_, rolling: let films) = action { (sends, rolling) = (true, films) }
        return VStack(spacing: 6) {
            if !others.isEmpty {
                warning(
                    String(localized:
                            "\(named): not on the same lens as \(source). The numbers will match, but the picture will not look the same."
                    ))
            }
            if action == .ordering {
                warning(
                    String(localized:
                            "An order to record or stop is on its way. Try again in a moment."))
            }
            Button {
                press(action)
            } label: {
                Text(MultiviewAllCopy.title(action)).frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.borderedProminent)
            // Never red while it sends: red, it would read as the button that stops the take.
            .tint(rolling ? MonitorTheme.recording : MonitorTheme.accent)
            .disabled(!sends && action != .stop)
            .accessibilityIdentifier("multiview.all.run")
            .confirmationDialog(
                String(localized: "Change them while they record?"), isPresented: $asksFirst,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Change now"), role: .destructive) { send(whileRolling: true) }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: {
                Text(question)
            }
        }
        // The question was about these cameras in this take.
        .onChange(of: action) { _, _ in asksFirst = false }
    }

    private func press(_ action: MultiviewAllAction) {
        switch action {
        case .stop: copier.press(session)
        case .send:
            // Asked again now: a camera may have started within this second.
            if copier.needsYes(session) { asksFirst = true } else { send(whileRolling: false) }
        case .choose, .already, .nothing, .ordering: break
        }
    }

    private func send(whileRolling: Bool) {
        guard !copier.running, copier.press(session, whileRolling: whileRolling) else { return }
        session.keepAll(choice)
    }

    private var question: String {
        let jumps = copier.cameras(session).compactMap { camera -> String? in
            guard let tile = session.tiles.first(where: { $0.id == camera.id }) else { return nil }
            return MultiviewAllCopy.jump(
                camera.letter, MultiviewAllCopy.stops(camera.steps, on: tile.latestSettings))
        }
        let seen = String(localized:
                "It will be seen in the clips, first on one camera and then on the next. Better between two songs or during applause."
        )
        return ([seen] + jumps).joined(separator: "\n")
    }
}

private struct MultiviewAllChip: View {
    let title: String
    let detail: String?
    let selected: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(title).font(MonitorTheme.font(13, weight: .semibold))
                if let detail { Text(detail).font(MonitorTheme.font(9)) }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? MonitorTheme.onAccent : MonitorTheme.text)
            .background(
                selected ? MonitorTheme.accent : MonitorTheme.raised,
                in: RoundedRectangle(cornerRadius: 10)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The page's words.
enum MultiviewAllCopy {
    static func title(_ action: MultiviewAllAction) -> String {
        switch action {
        case .stop: String(localized: "Stop sending")
        case .choose: String(localized: "Choose an ISO, a shutter or a temperature")
        case .already: String(localized: "They are already like this")
        case .nothing: String(localized: "Nothing to send")
        case .send(_, rolling: true): String(localized: "Send while they record")
        case .send(let letters, rolling: false):
            String(localized: "Send to \(letters.formatted(.list(type: .and)))")
        case .ordering: String(localized: "Wait a moment")
        }
    }

    /// «A · D-Log · native 400 ★». No star where no native ISO is published.
    static func title(_ letter: String, _ color: ColorMode?) -> String {
        var parts = [letter]
        if let color { parts.append(color.label) }
        if let base = CamCapIso.baseISO(colorMode: color) {
            parts.append(String(localized: "native \(String(base))") + " \u{2605}")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// What the camera has now, in one line.
    static func now(_ status: CameraStatus) -> String {
        var parts: [String] = []
        if status.iso > 0 { parts.append("ISO \(status.iso)") }
        if status.movesISO == true {
            parts.append(
                status.isoLimit.map { String(localized: "up to \(String($0.ceiling))") }
                    ?? String(localized: "ceiling not known yet"))
        }
        if status.shutterDenom > 0 { parts.append("1/\(status.shutterDenom)") }
        if let balance = status.whiteBalance { parts.append(self.balance(balance, status)) }
        guard !parts.isEmpty else { return String(localized: "The camera has not said what it has") }
        return String(localized: "Now: \(parts.joined(separator: " \u{00B7} "))")
    }

    static func balance(_ balance: WhiteBalance) -> String {
        MultiviewMatchCopy.label(.whiteBalance(balance))
    }

    private static func balance(_ balance: WhiteBalance, _ status: CameraStatus) -> String {
        guard balance.mode == .auto, status.autoWhiteBalanceKelvin > 0 else {
            return self.balance(balance)
        }
        return String(localized: "automatic (\(String(status.autoWhiteBalanceKelvin))K)")
    }

    /// Its automatic ISO has nowhere left to climb.
    static func isAtCeiling(_ status: CameraStatus) -> Bool {
        guard status.movesISO == true, let limit = status.isoLimit else { return false }
        return status.iso >= limit.ceiling
    }

    /// How far a ceiling is above the native ISO, where every camera shares one.
    static func over(_ ceiling: Int, base: Int?) -> String? {
        guard let base, let stops = drop(iso: ceiling, ceiling: base) else { return nil }
        return stops == 1
            ? String(localized: "+1 stop") : String(localized: "+\(String(stops)) stops")
    }

    /// Whole stops that the picture loses at once when an ISO comes down to `ceiling`; nil when it
    /// loses less than one.
    static func drop(iso: Int, ceiling: Int) -> Int? {
        guard ceiling > 0, iso > ceiling else { return nil }
        let stops = Int(log2(Double(iso) / Double(ceiling)))
        return stops >= 1 ? stops : nil
    }

    /// Whole stops that these changes move the picture at once: below zero, darker. Only what
    /// nothing in the camera makes up for: with an automatic exposure the meter follows, except
    /// for the ISO that no longer fits under its ceiling.
    static func stops(_ steps: [MultiviewMatcher.Step], on status: CameraStatus) -> Int {
        guard status.iso > 0 else { return 0 }
        let iso = Double(status.iso)
        let manual = status.expoMode == .manual
        var holdsISO = status.movesISO == false
        var light = 0.0
        var shutter = 0.0
        for step in steps where step.verdict == .change {
            switch step.value {
            case .isoLimit(let limit): light += min(0, log2(Double(limit.ceiling) / iso))
            case .nativeISO:
                holdsISO = true
                if manual, let base = CamCapIso.baseISO(colorMode: status.colorMode) {
                    light += log2(Double(base) / iso)
                }
            case .shutter(let denominator) where manual && status.shutterDenom > 0:
                shutter = log2(Double(status.shutterDenom) / Double(denominator))
            default: break
            }
        }
        return Int(light + (holdsISO ? shutter : 0))
    }

    static func jump(_ letter: String, _ stops: Int) -> String? {
        switch stops {
        case 0: nil
        case -1: String(localized: "\(letter) will go 1 stop darker at once.")
        case 1: String(localized: "\(letter) will go 1 stop brighter at once.")
        case ..<0: String(localized: "\(letter) will go \(String(-stops)) stops darker at once.")
        default: String(localized: "\(letter) will go \(String(stops)) stops brighter at once.")
        }
    }

    /// «ISO up to 6400 → ISO up to 1600». A native ISO is said with this camera's own number.
    static func change(_ step: MultiviewMatcher.Step, on status: CameraStatus) -> String {
        let after = step.value.resolved(on: status)
        guard let before = step.before, before != after else { return MultiviewMatchCopy.label(after) }
        return "\(MultiviewMatchCopy.label(before)) \u{2192} \(MultiviewMatchCopy.label(after))"
    }

    /// The word under one value that its camera does not have; nil while it only is a difference.
    static func note(_ step: MultiviewMatcher.Step) -> String? {
        let why: CameraMatchSkip
        switch (step.outcome, step.verdict) {
        case (.skipped(let skipped)?, _): why = skipped
        case (nil, .blocked(let blocked)): why = blocked
        default: return MultiviewMatchCopy.note(step)
        }
        guard why == .staysAutomatic else { return text(why) }
        return step.id == .shutter
            ? String(localized: "Its shutter is on automatic: not sent")
            : String(localized:
                    "Its exposure is automatic: the ISO cannot be fixed. Choose a ceiling instead")
    }

    static func text(_ why: CameraMatchSkip) -> String {
        switch why {
        case .recording: String(localized: "Not sent: the take changed")
        case .stopped: String(localized: "Not sent: it was stopped")
        default: MultiviewMatchCopy.text(why)
        }
    }
}
