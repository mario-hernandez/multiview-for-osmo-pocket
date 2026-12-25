#if canImport(UIKit)
    import MonitorUI
    import OpenCineMulticam
    import SwiftUI

    /// The take's alarm, over every other part of the stage: which camera stopped rolling, one
    /// press to start the missing ones, and Dismiss. It vibrates and never makes a sound, because
    /// the cameras are recording the room.
    public struct MultiviewRecordAlerts: View {
        let alerts: [MultiviewRecordAlert]
        let canRecordMissing: Bool
        let recordMissing: () async -> Void
        let dismiss: (MultiviewRecordAlert) -> Void
        /// Counts what is new: the strip arrives together with its first alert, which is no change
        /// to `sensoryFeedback`.
        @State private var news = 0
        /// When the alerts last changed places: a double tap must not take the next one unread.
        @State private var movedAt = Date.distantPast

        public init(
            alerts: [MultiviewRecordAlert], canRecordMissing: Bool,
            recordMissing: @escaping () async -> Void,
            dismiss: @escaping (MultiviewRecordAlert) -> Void
        ) {
            self.alerts = alerts
            self.canRecordMissing = canRecordMissing
            self.recordMissing = recordMissing
            self.dismiss = dismiss
        }

        public var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(alerts) { alert in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(alert.text)
                            .font(MonitorTheme.font(15, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(localized("Dismiss")) {
                            if Date().timeIntervalSince(movedAt) >= 0.5 { dismiss(alert) }
                        }
                            .font(MonitorTheme.font(14, weight: .semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .accessibilityIdentifier("multiview.recordAlert.dismiss")
                    }
                }
                if canRecordMissing {
                    Button {
                        Task { await recordMissing() }
                    } label: {
                        Text(localized("Record the missing cameras"))
                            .font(MonitorTheme.font(16, weight: .bold))
                            .foregroundStyle(Color(red: 0.62, green: 0.05, blue: 0.07))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(.white, in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("multiview.recordMissing")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(
                Color(red: 0.62, green: 0.05, blue: 0.07), in: RoundedRectangle(cornerRadius: 18))
            .frame(maxWidth: 560)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("multiview.recordAlerts")
            .onAppear {
                news += 1
                movedAt = Date()
            }
            .onChange(of: alerts) { old, new in
                movedAt = Date()
                let isNew = new.contains { alert in
                    !old.contains { $0.entry == alert.entry && $0.problem == alert.problem }
                }
                if isNew { news += 1 }
            }
            .sensoryFeedback(.error, trigger: news)
        }
    }
#endif
