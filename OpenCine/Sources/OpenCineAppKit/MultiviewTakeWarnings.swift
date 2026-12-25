#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI

    /// The amber strip under the red alarm: `coordinator.takeWarnings`, one line per camera, and
    /// one tap on a line dismisses it. Between takes it also says that it sounds and nothing
    /// records (`coordinator.waiting`). It vibrates and never makes a sound, because the cameras are
    /// recording the room. It draws nothing while there is nothing to say.
    public struct MultiviewTakeWarnings<Link: MultiviewMemberLink>: View where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>

        public init(coordinator: MultiviewCoordinator<Link>) { self.coordinator = coordinator }

        public var body: some View {
            let state = coordinator.takeWarnings
            let sounds = coordinator.waiting.soundsUnrecorded
            if sounds || state.phoneTooHot || state.phoneBattery != nil || !state.warnings.isEmpty {
                MultiviewTakeWarningStrip(
                    state: state, sounds: sounds,
                    above: coordinator.recordWatch.alerts.map(\.entry),
                    dismiss: { $0.warnings.forEach { coordinator.acknowledgeTakeWarning($0) } },
                    dismissSounds: { coordinator.acknowledgeUnrecordedSound() },
                    dismissHeat: { coordinator.acknowledgePhoneHeat() },
                    dismissBattery: { coordinator.acknowledgePhoneBattery() })
            }
        }
    }

    private struct MultiviewTakeWarningStrip: View {
        let state: MultiviewTakeWarningsState
        /// It sounds like the last take and no camera records.
        let sounds: Bool
        /// The red alarm's cameras: when one goes, these lines move up.
        let above: [MonitorEntryID]
        let dismiss: (MultiviewTakeWarningsState.Line) -> Void
        let dismissSounds: () -> Void
        let dismissHeat: () -> Void
        let dismissBattery: () -> Void
        /// Counts what is new. The strip arrives together with its first warning, which is no
        /// change to `sensoryFeedback`: without this the first one would not be felt.
        @State private var news = 0
        /// When the lines last changed places. The next line takes the place of the one dismissed:
        /// the second tap of a double tap would take it unread.
        @State private var movedAt = Date.distantPast

        private static let settlesAfter: TimeInterval = 0.5
        private static let amber = Color(red: 0.98, green: 0.74, blue: 0.18)
        private static let ink = Color(red: 0.10, green: 0.08, blue: 0.02)

        var body: some View {
            VStack(spacing: 0) {
                if sounds {
                    row(
                        localized("It sounds like the last take, and no camera is recording"),
                        dismiss: dismissSounds)
                }
                ForEach(state.lines) { line in
                    row(line.text) { dismiss(line) }
                }
                if state.phoneTooHot {
                    row(
                        localized("This iPhone is too hot. Cool it: the cameras go on recording"),
                        dismiss: dismissHeat)
                }
                if let level = state.phoneBattery {
                    row(
                        localized(
                            "This iPhone is at \(level)% of battery or less. Look at its charger: the cameras go on recording"),
                        dismiss: dismissBattery)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Self.ink)
            .background(Self.amber, in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: 560)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("multiview.takeWarnings")
            .onAppear {
                news += 1
                movedAt = Date()
            }
            .onChange(of: state) { old, new in
                if new.hasNews(since: old) { news += 1 }
            }
            .onChange(of: sounds) { _, now in
                if now { news += 1 }
                movedAt = Date()
            }
            .onChange(of: state.phoneTooHot) { movedAt = Date() }
            .onChange(of: above) { movedAt = Date() }
            .onChange(of: state.lines.map(\.id)) { movedAt = Date() }
            .sensoryFeedback(.warning, trigger: news)
        }

        /// The whole line is the button: no small target to aim at.
        private func row(_ text: String, dismiss: @escaping () -> Void) -> some View {
            Button {
                guard Date().timeIntervalSince(movedAt) >= Self.settlesAfter else { return }
                dismiss()
            } label: {
                HStack(spacing: 10) {
                    Text(text)
                        .font(MonitorTheme.font(13, weight: .semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MonitorIcon.x.frame(width: 12, height: 12)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityHint(localized("Dismiss"))
            .accessibilityIdentifier("multiview.takeWarning.dismiss")
        }
    }
#endif
