#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI
    import UIKit

    /// How long nobody watched the cameras, on coming back to the app (`coordinator.away`), in the
    /// column of notices. It draws nothing while there is nothing to say.
    public struct MultiviewAwayNote<Link: MultiviewMemberLink>: View where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>

        public init(coordinator: MultiviewCoordinator<Link>) { self.coordinator = coordinator }

        public var body: some View {
            if let seconds = coordinator.away.seconds {
                Button { coordinator.dismissAwayNote() } label: {
                    HStack(spacing: 10) {
                        MonitorIcon.timer.frame(width: 18, height: 18).foregroundStyle(.orange)
                        Text(
                            localized(
                                "Nobody watched the cameras for \(MultiviewPhoneNoticePlan.length(seconds))")
                        )
                        .font(MonitorTheme.font(14, weight: .semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        MonitorIcon.x.frame(width: 14, height: 14)
                            .foregroundStyle(MonitorTheme.muted)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(MonitorTheme.raised, in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
                }
                .buttonStyle(MonitorButtonStyle())
                .foregroundStyle(MonitorTheme.text)
                .accessibilityHint(localized("Dismiss"))
                .accessibilityIdentifier("multiview.awayNote")
            }
        }
    }

    /// Inside the ready sheet: that iOS has to let the app's notices through, also with Do Not
    /// Disturb (`host.phoneNoticesAllowed`). It draws nothing while there is nothing to say.
    public struct MultiviewPhoneNoticesHint<Link: MultiviewMemberLink>: View
    where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        @Environment(\.openURL) private var openURL

        public init(coordinator: MultiviewCoordinator<Link>) { self.coordinator = coordinator }

        public var body: some View {
            switch coordinator.host?.phoneNoticesAllowed {
            case true?:
                hint(
                    localized(
                        "If you leave the app during a take, this iPhone tells you. With Do Not Disturb on, allow this app in the settings of that Focus: otherwise its notices do not arrive."))
            case false?:
                VStack(alignment: .leading, spacing: 4) {
                    hint(
                        localized(
                            "iOS does not let this app show notices: if you leave it during a take, nothing tells you."))
                    Button(localized("Open the settings")) {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .font(MonitorTheme.font(13, weight: .semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("multiview.ready.notices")
                }
            case nil: EmptyView()
            }
        }

        private func hint(_ text: String) -> some View {
            Text(text).font(MonitorTheme.font(12)).foregroundStyle(MonitorTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
#endif
