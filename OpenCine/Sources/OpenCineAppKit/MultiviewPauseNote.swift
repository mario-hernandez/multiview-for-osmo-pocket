#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI

    /// "Nothing records · 12 min" and, for a moment after a long take, the offer of a notice
    /// (`coordinator.takePause`). Last in the column of notices. It draws nothing during a take.
    public struct MultiviewPauseNote<Link: MultiviewMemberLink>: View where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        /// When the column last moved: the second tap of a double one is not for this notice.
        @State private var movedAt = Date.distantPast

        public init(coordinator: MultiviewCoordinator<Link>) { self.coordinator = coordinator }

        public var body: some View {
            VStack(spacing: 0) { note }
                .onChange(of: coordinator.noticeColumn) { movedAt = Date() }
        }

        @ViewBuilder private var note: some View {
            let pause = coordinator.takePause
            if pause.offers {
                offer(usual: pause.usual)
            } else if let hour = pause.noticeHour {
                // It takes the place of the choice: the press that chose must not cancel it too.
                Button {
                    if Date().timeIntervalSince(movedAt) >= 0.5 { coordinator.cancelPauseNotice() }
                } label: {
                    pill(line(pause.minutes, hour: hour), closes: true).frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MonitorButtonStyle())
                .accessibilityHint(localized("Cancels the notice"))
                .accessibilityIdentifier("multiview.pauseNote")
            } else if pause.minutes != nil {
                // It covers nothing: a press goes to the stage under it.
                pill(line(pause.minutes, hour: nil), closes: false).allowsHitTesting(false)
                    .accessibilityIdentifier("multiview.pauseNote")
            }
        }

        private func line(_ minutes: Int?, hour: String?) -> String {
            [
                minutes.map {
                    localized("Nothing records · \(MultiviewPhoneNoticePlan.length($0 * 60))")
                },
                hour.map { localized("notice at \($0)") },
            ].compactMap { $0 }.joined(separator: " · ")
        }

        private func pill(_ text: String, closes: Bool) -> some View {
            HStack(spacing: 8) {
                Text(text).font(MonitorTheme.font(12, weight: .semibold)).monospacedDigit()
                    .lineLimit(1)
                if closes {
                    MonitorIcon.x.frame(width: 11, height: 11).foregroundStyle(MonitorTheme.muted)
                }
            }
            .foregroundStyle(MonitorTheme.text)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(MonitorTheme.raised, in: Capsule())
        }

        /// One press chooses. It leaves by itself: there is nothing to dismiss.
        private func offer(usual: Int?) -> some View {
            HStack(spacing: 4) {
                Text(localized("Tell me if nothing records (min):"))
                    .font(MonitorTheme.font(13, weight: .semibold))
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .padding(.trailing, 4)
                ForEach(MultiviewPhoneNoticePlan.pauseMinutes, id: \.self) { minutes in
                    Button { coordinator.remindAfterPause(minutes: minutes) } label: {
                        Text(String(minutes)).font(MonitorTheme.font(15, weight: .bold))
                            .frame(minWidth: 44, minHeight: 44)
                            .background(
                                minutes == usual ? MonitorTheme.accent.opacity(0.35) : .clear,
                                in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(MonitorButtonStyle())
                    .accessibilityLabel(localized("Tell me in \(minutes) min if nothing records"))
                    .accessibilityIdentifier("multiview.pause.\(minutes)")
                }
            }
            .foregroundStyle(MonitorTheme.text)
            .padding(.leading, 16).padding(.trailing, 6)
            .background(MonitorTheme.raised, in: Capsule())
        }
    }
#endif
