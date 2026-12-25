#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI

    /// "Saved: A 49 GB · B 49 GB", a few seconds after the stop (`coordinator.receipt`), in the
    /// column of notices. It leaves by itself and takes no press. If a camera saved far less than
    /// the others it is amber, vibrates once and stays until it is touched, out of the way while a
    /// take runs. It never makes a sound, and draws nothing while there is nothing to say.
    public struct MultiviewTakeReceipt<Link: MultiviewMemberLink>: View where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        /// When the column last moved: the second tap of a double one is not for this notice.
        @State private var movedAt = Date.distantPast

        public init(coordinator: MultiviewCoordinator<Link>) { self.coordinator = coordinator }

        public var body: some View {
            let state = coordinator.receipt
            let short = coordinator.anyRecording ? nil : state.short
            VStack(spacing: 8) {
                if let short {
                    Button {
                        if Date().timeIntervalSince(movedAt) >= 0.5 { coordinator.dismissReceipt() }
                    } label: {
                        pill(short.text, short: true)
                    }
                        .buttonStyle(MonitorButtonStyle())
                        .accessibilityHint(localized("Dismiss"))
                        .accessibilityIdentifier("multiview.receipt.short")
                }
                if let saved = state.saved {
                    pill(saved.text, short: false)
                        // Good news covers nothing: a press goes to the stage under it.
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("multiview.receipt")
                }
            }
            .foregroundStyle(MonitorTheme.text)
            .onChange(of: coordinator.noticeColumn) { movedAt = Date() }
            .sensoryFeedback(.warning, trigger: state.short) { _, now in now != nil }
        }

        private func pill(_ text: String, short: Bool) -> some View {
            HStack(spacing: 10) {
                (short ? MonitorIcon.triangleAlert : MonitorIcon.circleCheck)
                    .frame(width: 18, height: 18)
                    .foregroundStyle(short ? .orange : MonitorTheme.text)
                Text(text).font(MonitorTheme.font(15, weight: .semibold)).monospacedDigit()
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if short {
                    MonitorIcon.x.frame(width: 14, height: 14)
                        .foregroundStyle(MonitorTheme.muted)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 44)
            .background(MonitorTheme.raised, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
    }
#endif
