import MonitorUI
import OpenCineAppKit
import OpenPocketViewCore
import SwiftUI

/// The match page inside the ready sheet (block 6): which camera to copy, what differs, and the
/// operator's yes before anything is sent. `session.matcher` does the work.
struct MultiviewMatchPanel: View {
    let session: MultiviewSession
    /// Back to the ready page.
    let close: () -> Void

    private var matcher: MultiviewMatcher { session.matcher }

    var body: some View {
        NavigationStack {
            // What the cameras report is read again once a second; the copy redraws by itself.
            TimelineView(.periodic(from: .now, by: 1)) { second in
                MultiviewMatchForm(session: session, now: second.date)
            }
            .background(MonitorTheme.background)
            .navigationTitle(String(localized: "Match cameras"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Back"), action: close)
                        .disabled(matcher.running)
                        .accessibilityIdentifier("multiview.match.back")
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(matcher.running)
        .onAppear { matcher.forget() }
        // Nothing is sent to a camera from a page that nobody is looking at.
        .onDisappear { matcher.stop() }
    }
}

private struct MultiviewMatchForm: View {
    let session: MultiviewSession
    /// Only makes each second a new page: the reports it reads are not observed.
    let now: Date

    private var matcher: MultiviewMatcher { session.matcher }

    var body: some View {
        let source = matcher.sourceTile(session)
        let cameras = matcher.shown(session)
        let asking = matcher.asking
        Form {
            Section(String(localized: "Copy from")) { sourcePicker(source) }
            if let obstacle = matcher.obstacle(session), !matcher.running {
                Section {
                    Text(text(obstacle)).foregroundStyle(MonitorTheme.digitalCrop)
                        .accessibilityIdentifier("multiview.match.obstacle")
                }
            }
            ForEach(cameras) { camera in
                Section {
                    rows(camera, asking: asking)
                } header: {
                    Text(verbatim: "\(camera.letter) \u{00B7} \(camera.name)")
                }
            }
            Section(String(localized: "What to copy")) { choices }
            if let source, matcher.hasAutomatic(session) { automatic(letter(source)) }
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { action(source) }
    }

    // MARK: Pieces

    private func sourcePicker(_ source: MultiviewSession.Tile?) -> some View {
        Picker(
            String(localized: "Copy from"),
            selection: Binding(get: { source?.id }, set: { matcher.reference = $0 })
        ) {
            ForEach(MultiviewMatcher.tiles(session)) { tile in
                Text(letter(tile)).tag(Optional(tile.id))
            }
        }
        .pickerStyle(.segmented)
        .disabled(matcher.running)
        .accessibilityIdentifier("multiview.match.source")
    }

    @ViewBuilder
    private func rows(
        _ camera: MultiviewMatcher.Camera, asking: MultiviewMatcher.Asking?
    ) -> some View {
        let steps = camera.steps.filter(\.isWorthShowing)
        if let why = MultiviewMatchCopy.onlyReason(steps) {
            Text(MultiviewMatchCopy.text(why)).foregroundStyle(MonitorTheme.digitalCrop)
        } else if steps.isEmpty {
            Text("Already the same").foregroundStyle(MonitorTheme.secondary)
        } else {
            ForEach(steps) { step in
                let current = MultiviewMatcher.Asking(camera: camera.id, setting: step.id)
                row(step, asking: asking == current)
            }
        }
    }

    private func row(_ step: MultiviewMatcher.Step, asking: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(MultiviewMatchCopy.change(step))
                if !asking, let note = MultiviewMatchCopy.note(step) {
                    Text(note).font(.footnote)
                        .foregroundStyle(
                            step.outcome?.isConfirmed == true
                                ? MonitorTheme.secondary : MonitorTheme.digitalCrop)
                }
            }
            Spacer()
            if asking {
                ProgressView()
            } else if step.outcome?.isConfirmed == true {
                Image(systemName: "checkmark").foregroundStyle(.green)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var choices: some View {
        let values = matcher.wanted(session)
        return ForEach(CameraMatchGroup.allCases, id: \.self) { group in
            let labels = values.filter { CameraMatchGroup($0.setting) == group }
                .map(MultiviewMatchCopy.label)
            Toggle(
                isOn: Binding(
                    get: { matcher.groups.contains(group) },
                    set: { on in
                        var groups = matcher.groups
                        if on { groups.insert(group) } else { groups.remove(group) }
                        matcher.groups = groups
                    })
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MultiviewMatchCopy.title(group))
                    Text(
                        labels.isEmpty
                            ? String(localized: "Not reported yet")
                            : labels.joined(separator: " \u{00B7} ")
                    )
                    .font(.footnote).foregroundStyle(MonitorTheme.secondary)
                }
            }
            .disabled(matcher.running)
        }
    }

    private func automatic(_ letter: String) -> some View {
        Section {
            Toggle(
                String(localized: "Fix what \(letter) has on automatic"),
                isOn: Binding(
                    get: { matcher.fixesAutomatic }, set: { matcher.fixesAutomatic = $0 })
            )
            .disabled(matcher.running)
            .accessibilityIdentifier("multiview.match.fix")
        } footer: {
            Text(
                "\(letter) goes to manual with the values it has now, and the others copy them. On automatic, each camera decides for itself."
            )
        }
    }

    private func action(_ source: MultiviewSession.Tile?) -> some View {
        let letters = matcher.cameras(session).filter(\.hasChanges).map(\.letter)
        let others = matcher.otherLenses(session)
        let named = others.formatted(.list(type: .and))
        return VStack(spacing: 8) {
            if let source, !others.isEmpty {
                Text(
                    "\(named): not on the same lens as \(letter(source)). The numbers will match, but the picture will not look the same."
                )
                .font(.footnote).foregroundStyle(MonitorTheme.digitalCrop)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("multiview.match.lens")
            }
            Button {
                matcher.press(session)
            } label: {
                Text(title(letters)).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(matcher.running ? MonitorTheme.recording : MonitorTheme.accent)
            .disabled(
                !matcher.running && (letters.isEmpty || matcher.obstacle(session) != nil)
            )
            .accessibilityIdentifier("multiview.match.run")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(MonitorTheme.background)
    }

    private func title(_ letters: [String]) -> String {
        if matcher.running { return String(localized: "Stop") }
        if letters.isEmpty { return String(localized: "Nothing to match") }
        let named = letters.formatted(.list(type: .and))
        return String(localized: "Match \(named)")
    }

    private func letter(_ tile: MultiviewSession.Tile) -> String { tile.letter ?? "" }

    private func text(_ obstacle: MultiviewMatcher.Obstacle) -> String {
        let source = matcher.sourceTile(session).map(letter) ?? "A"
        return switch obstacle {
        case .recording:
            String(localized: "A camera is recording, or may still be. Nothing is sent until it stops.")
        case .silent: String(localized: "\(source) is not answering. Wait for it or copy another one.")
        case .notInVideo: String(localized: "\(source) is not in Video. Change its mode on the camera.")
        }
    }
}

extension MultiviewMatcher.Step {
    /// A value the camera already had is not news, before the copy or after it.
    fileprivate var isWorthShowing: Bool {
        guard let outcome else { return verdict != .same }
        return outcome != .already
    }
}

/// The page's words for what the copier knows.
enum MultiviewMatchCopy {
    static func title(_ group: CameraMatchGroup) -> String {
        switch group {
        case .format: String(localized: "Format")
        case .color: String(localized: "Color")
        case .exposure: String(localized: "Exposure")
        case .whiteBalance: String(localized: "White balance")
        case .focus: String(localized: "Focus")
        }
    }

    static func label(_ value: CameraMatchValue) -> String {
        switch value {
        case .format(let format): return format.chipLabel
        case .color(let mode): return mode.label
        case .exposure(let mode):
            return mode == .auto ? String(localized: "Auto exposure") : String(localized: "Manual")
        case .iso(let index): return "ISO \(index.label)"
        case .nativeISO: return String(localized: "Native ISO")
        case .isoLimit(let limit): return String(localized: "ISO up to \(String(limit.ceiling))")
        case .shutter(let denominator): return "1/\(denominator)"
        case .whiteBalance(let balance):
            if balance.mode == .auto { return String(localized: "Auto WB") }
            let kelvin = "\(balance.kelvin)K"
            guard balance.tint != 0 else { return kelvin }
            let tint = balance.tint > 0 ? "+\(balance.tint)" : "\(balance.tint)"
            return String(localized: "\(kelvin), tint \(tint)")
        case .focus(let mode): return mode == .single ? "AF-S" : "AF-C"
        }
    }

    /// «4K · 30p → 4K · 25p», or the new value alone where the camera had none to show.
    static func change(_ step: MultiviewMatcher.Step) -> String {
        guard let before = step.before, before != step.value else { return label(step.value) }
        return "\(label(before)) \u{2192} \(label(step.value))"
    }

    /// The word under one value; nil while it only is a difference to copy.
    static func note(_ step: MultiviewMatcher.Step) -> String? {
        switch step.outcome {
        case .done?: return String(localized: "Done")
        case .already?: return String(localized: "Already the same")
        case .refused?: return String(localized: "The camera refused it")
        case .unconfirmed?: return String(localized: "Not confirmed. Look at the camera")
        case .skipped(let why)?: return text(why)
        case nil:
            guard case .blocked(let why) = step.verdict else { return nil }
            return text(why)
        }
    }

    /// What leaves a whole camera out is said once, not once per value.
    static func onlyReason(_ steps: [MultiviewMatcher.Step]) -> CameraMatchSkip? {
        let reasons = steps.map { step -> CameraMatchSkip? in
            switch step.outcome {
            case .skipped(let why)?: return why
            case nil:
                guard case .blocked(let why) = step.verdict else { return nil }
                return why
            default: return nil
            }
        }
        guard let first = reasons.first ?? nil, reasons.allSatisfy({ $0 == first }) else {
            return nil
        }
        switch first {
        case .notInVideo, .noControl, .recording, .stopped: return first
        default: return nil
        }
    }

    static func text(_ why: CameraMatchSkip) -> String {
        switch why {
        case .notReported: String(localized: "The camera has not said what it has")
        case .notInVideo: String(localized: "It is not in Video. Change its mode on the camera")
        case .formatNotOffered: String(localized: "This camera does not offer that format")
        case .dLog2NeedsWide:
            String(localized: "D-Log2 only works at 1×. Set this camera to 1×, or use D-Log on all of them")
        case .notOffered: String(localized: "This camera does not offer that value")
        case .staysAutomatic: String(localized: "This camera is still on automatic exposure")
        case .isoIsFixed: String(localized: "Its ISO is fixed: it does not climb by itself")
        case .noNativeISO: String(localized: "This color has no published native ISO")
        case .recording: String(localized: "Not sent: a camera started recording")
        case .noControl: String(localized: "Not connected")
        case .stopped: String(localized: "Not sent: the copy was stopped")
        }
    }
}
