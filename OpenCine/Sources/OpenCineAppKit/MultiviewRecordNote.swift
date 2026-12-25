#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI

    /// What the last group press did ("All 3 are recording", "Nothing was sent"), last in the column
    /// of notices, and the way to start the cameras that stayed out of a take. Good news leaves by
    /// itself; the rest stays until it is touched. It vibrates and never makes a sound, because the
    /// cameras are recording the room. It draws nothing while there is nothing to say.
    public struct MultiviewRecordNote<Link: MultiviewMemberLink>: View where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        /// Cameras with something red: the operator is asked before they start.
        @State private var asking: MultiviewMissingCameras?
        /// When the notice above the offer changed: without it the offer moves up, and the second
        /// tap of a double one must not start cameras unread.
        @State private var movedAt = Date.distantPast

        public init(coordinator: MultiviewCoordinator<Link>) { self.coordinator = coordinator }

        public var body: some View {
            let notice = coordinator.readiness.shownNotice
            let offer = coordinator.readiness.offer
            // A count that follows the cameras is still the same notice: it is felt once.
            let unread = notice.flatMap { $0.complete ? nil : $0.revision }
            VStack(spacing: 8) {
                if let notice { pill(notice) }
                if let offer { pill(offer) }
            }
            .onChange(of: notice?.revision) { _, _ in movedAt = Date() }
            .sensoryFeedback(.warning, trigger: unread) { _, now in now != nil }
            .alert(
                localized("Record like this?"),
                isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                presenting: asking
            ) { cameras in
                Button(localized("Record anyway")) { start(cameras) }
                Button(localized("Cancel"), role: .cancel) {}
            } message: { cameras in
                Text(cameras.warnings.joined(separator: "\n"))
            }
        }

        private func pill(_ notice: MultiviewRecordNotice) -> some View {
            Button { coordinator.dismissRecordNotice() } label: {
                HStack(spacing: 10) {
                    (notice.complete ? MonitorIcon.circleCheck : MonitorIcon.triangleAlert)
                        .frame(width: 18, height: 18)
                        .foregroundStyle(notice.complete ? MonitorTheme.text : .orange)
                    Text(notice.text).font(MonitorTheme.font(15, weight: .semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if !notice.complete {
                        MonitorIcon.x.frame(width: 14, height: 14)
                            .foregroundStyle(MonitorTheme.muted)
                    }
                }
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(MonitorTheme.raised, in: RoundedRectangle(cornerRadius: 18))
                .contentShape(Rectangle())
            }
            .buttonStyle(MonitorButtonStyle())
            .foregroundStyle(MonitorTheme.text)
            // Good news covers nothing: a press goes to the stage under it.
            .allowsHitTesting(!notice.complete)
            .accessibilityHint(notice.complete ? "" : localized("Dismiss"))
            .accessibilityIdentifier("multiview.recordNote")
        }

        private func pill(_ offer: MultiviewRecordOffer) -> some View {
            HStack(spacing: 0) {
                Button { if Date().timeIntervalSince(movedAt) >= 0.5 { join() } } label: {
                    Text(offer.title).font(MonitorTheme.font(15, weight: .semibold))
                        .padding(.leading, 18).padding(.trailing, 6)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("multiview.recordOthers")
                Button { coordinator.declineRecordOffer() } label: {
                    MonitorIcon.x.frame(width: 14, height: 14)
                        .foregroundStyle(MonitorTheme.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(localized("Dismiss"))
            }
            .buttonStyle(MonitorButtonStyle())
            .foregroundStyle(MonitorTheme.text)
            .background(MonitorTheme.raised, in: Capsule())
            .overlay { Capsule().strokeBorder(MonitorTheme.recording.opacity(0.8), lineWidth: 1.5) }
        }

        /// One press, unless something about those cameras is red.
        private func join() {
            guard let cameras = coordinator.missingCameras() else {
                coordinator.recordDropped(.start)
                return
            }
            if cameras.warnings.isEmpty { start(cameras) } else { asking = cameras }
        }

        private func start(_ cameras: MultiviewMissingCameras) {
            Task { await coordinator.recordMissing(cameras) }
        }
    }
#endif
