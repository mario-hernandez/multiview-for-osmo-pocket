#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI

    @MainActor
    extension TakeReadiness.Severity {
        fileprivate var color: Color {
            switch self {
            case .info: MonitorTheme.secondary
            case .unknown: MonitorTheme.muted
            case .amber:
                MonitorTheme.edrSRGB(
                    red: 0.914, green: 0.674, blue: 0.208, gain: MonitorTheme.hdrGain)
            case .red: MonitorTheme.recording
            }
        }
    }

    @MainActor
    extension Optional where Wrapped == TakeReadiness {
        /// Green only when every value is known and good.
        fileprivate var color: Color {
            guard let report = self else { return MonitorTheme.muted }
            return report.isReady
                ? MonitorTheme.linkHealthColor(.stable)
                : (report.findings.first?.severity ?? .unknown).color
        }

        fileprivate var icon: MonitorIcon {
            guard let report = self else { return .circleQuestionMark }
            if report.isReady { return .circleCheck }
            return (report.findings.first?.severity ?? .unknown) > .unknown
                ? .triangleAlert : .circleQuestionMark
        }

        fileprivate var sentence: String {
            map(MultiviewReadinessCopy.sentence) ?? localized("Checking the cameras…")
        }
    }

    /// The way into «Ready?», in the take's own place on the stage while nothing rolls. It fills a
    /// `size` by `size` square, like the stage's other buttons, and says the answer in one sentence
    /// beside it.
    public struct MultiviewReadinessButton<Link: MultiviewMemberLink>: View
    where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        let size: CGFloat
        let open: () -> Void

        public init(coordinator: MultiviewCoordinator<Link>, size: CGFloat, open: @escaping () -> Void) {
            self.coordinator = coordinator
            self.size = size
            self.open = open
        }

        public var body: some View {
            let report = coordinator.readiness.report
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            Button(action: open) {
                VStack(spacing: 3) {
                    report.icon.frame(width: size * 0.42, height: size * 0.42)
                    Text(localized("Ready?")).font(MonitorTheme.font(9, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(report.color)
                .padding(.horizontal, 2)
                .frame(width: size, height: size)
                .monitorGlass(in: shape)
                .overlay { shape.strokeBorder(report.color.opacity(0.75), lineWidth: 1.5) }
                .contentShape(Rectangle())
            }
            .buttonStyle(MonitorButtonStyle())
            .accessibilityLabel(localized("Ready?"))
            .accessibilityValue(report.sentence)
            .accessibilityIdentifier("multiview.ready")
            // After the accessibility modifiers: before them the sentence counts as part of the
            // button, whose frame for VoiceOver then reaches over DISP.
            .overlay { GeometryReader { caption(report, $0) }.allowsHitTesting(false) }
        }

        /// Portrait keeps the button in the bottom row (`takeTool`): one line above it, left of
        /// Record. Landscape keeps it at the top of the side column, clear of a cutout: a few short
        /// lines under it, on a dark backing, because it lies half on the picture's edge.
        private func caption(_ report: TakeReadiness?, _ proxy: GeometryProxy) -> some View {
            let bottomRow = proxy.frame(in: .global).minY > 400
            return Text(report.sentence)
                .font(MonitorTheme.font(bottomRow ? 11 : 9, weight: .semibold))
                .foregroundStyle(report.color)
                .multilineTextAlignment(bottomRow ? .leading : .center)
                .lineLimit(bottomRow ? 1 : 5).minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.9), radius: 2, y: 1)
                .background {
                    if !bottomRow {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(.black.opacity(0.72))
                            .padding(.horizontal, -3).padding(.vertical, -2)
                    }
                }
                .frame(
                    width: bottomRow ? size * 3.4 : size + 10, height: bottomRow ? 16 : 64,
                    alignment: bottomRow ? .leading : .top
                )
                .offset(x: bottomRow ? 0 : -5, y: bottomRow ? -20 : size + 4)
                .accessibilityHidden(true)
        }
    }

    /// The «Ready?» sheet: the answer, how long the take will last, what to look at, until what hour
    /// the cameras last, the names for the marks, and the cameras side by side.
    public struct MultiviewReadinessPanel<Link: MultiviewMemberLink>: View
    where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        /// Closes the sheet and opens that camera's settings.
        let openSettings: (_ slot: Int) -> Void
        /// Shows the app's own page that copies one camera's settings to the others, in this same
        /// sheet; nil where the app has none.
        let match: (() -> Void)?
        let close: () -> Void

        /// Minutes a take may be meant to last.
        private static var lengths: [Int] { [30, 60, 90, 120, 180] }

        public init(
            coordinator: MultiviewCoordinator<Link>, openSettings: @escaping (_ slot: Int) -> Void,
            match: (() -> Void)?, close: @escaping () -> Void
        ) {
            self.coordinator = coordinator
            self.openSettings = openSettings
            self.match = match
            self.close = close
        }

        public var body: some View {
            let state = coordinator.readiness
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        answer(state.report)
                        length
                        if let report = state.report { findings(report) }
                        if let match, state.columns.count > 1 { matchButton(match) }
                        if let line = coordinator.takeHours.line { hours(line) }
                        MultiviewRunSheetField(coordinator: coordinator)
                        table(state)
                        MultiviewPhoneNoticesHint(coordinator: coordinator)
                        Text(localized("Nothing here stops you: you can always record anyway."))
                            .font(MonitorTheme.font(12)).foregroundStyle(MonitorTheme.muted)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .frame(maxWidth: 640).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(MonitorTheme.background)
                .navigationTitle(localized("Ready?"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(localized("Done"), action: close)
                            .accessibilityIdentifier("multiview.ready.done")
                    }
                }
            }
            .foregroundStyle(MonitorTheme.text)
            .tint(MonitorTheme.accent)
            .preferredColorScheme(.dark)
            .accessibilityIdentifier("multiview.readiness")
        }

        private func answer(_ report: TakeReadiness?) -> some View {
            HStack(spacing: 12) {
                report.icon.frame(width: 28, height: 28)
                Text(report.sentence).font(MonitorTheme.font(19, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(report.color)
            .accessibilityElement(children: .combine)
        }

        private var length: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(localized("How long will the take be?"))
                    .font(MonitorTheme.font(13, weight: .medium))
                    .foregroundStyle(MonitorTheme.secondary)
                Picker(
                    localized("How long will the take be?"),
                    selection: Binding(
                        get: { coordinator.presentation.plannedMinutes },
                        set: { coordinator.planTake(minutes: $0) })
                ) {
                    ForEach(Self.lengths, id: \.self) { Text("\($0) min").tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("multiview.ready.length")
            }
        }

        /// Until what hour they last, on its own: it moves with the clock, and the answer does not.
        private func hours(_ line: MultiviewTakeHoursLine) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                if let text = line.text {
                    Text(text).font(MonitorTheme.font(15, weight: .semibold))
                        .foregroundStyle(
                            line.warning == nil
                                ? MonitorTheme.text : TakeReadiness.Severity.amber.color)
                }
                if let warning = line.warning {
                    Text(warning).font(MonitorTheme.font(15))
                        .foregroundStyle(TakeReadiness.Severity.amber.color)
                }
                ForEach(line.notes, id: \.self) {
                    Text($0).font(MonitorTheme.font(12)).foregroundStyle(MonitorTheme.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("multiview.ready.hours")
        }

        /// One line per thing to look at. A single line that no press can fix is already the
        /// answer above.
        @ViewBuilder
        private func findings(_ report: TakeReadiness) -> some View {
            let lines = MultiviewReadinessCopy.lines(report)
            if lines.count > 1 || lines.first?.settable == true {
                VStack(spacing: 6) { ForEach(lines, id: \.self) { row($0) } }
            }
        }

        @ViewBuilder
        private func row(_ line: MultiviewReadinessLine) -> some View {
            let slot = line.settable ? line.entries.compactMap { settingsSlot($0) }.first : nil
            let label = HStack(spacing: 10) {
                Circle().fill(line.severity.color).frame(width: 9, height: 9)
                Text(line.text).font(MonitorTheme.font(15))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if slot != nil {
                    MonitorIcon.chevronRight.frame(width: 14, height: 14)
                        .foregroundStyle(MonitorTheme.muted)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(MonitorTheme.raised, in: RoundedRectangle(cornerRadius: MonitorTheme.radius))
            if let slot {
                Button { openSettings(slot) } label: { label.contentShape(Rectangle()) }
                    .buttonStyle(MonitorButtonStyle())
                    .accessibilityHint(localized("Opens that camera's settings"))
            } else {
                label.accessibilityElement(children: .combine)
            }
        }

        private func matchButton(_ match: @escaping () -> Void) -> some View {
            Button(action: match) {
                Text(localized("Match the cameras")).font(MonitorTheme.font(15, weight: .semibold))
                    .foregroundStyle(MonitorTheme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(
                        MonitorTheme.accent, in: RoundedRectangle(cornerRadius: MonitorTheme.radius))
                    .contentShape(Rectangle())
            }
            .buttonStyle(MonitorButtonStyle())
            .accessibilityIdentifier("multiview.ready.match")
        }

        private func table(_ state: MultiviewReadinessState) -> some View {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 9) {
                GridRow {
                    Text("").accessibilityHidden(true)
                    ForEach(state.columns) { header($0) }
                }
                ForEach(Array(MultiviewReadinessCopy.rows.enumerated()), id: \.element) {
                    index, cause in
                    GridRow {
                        Text(MultiviewReadinessCopy.title(cause))
                            .foregroundStyle(MonitorTheme.muted)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        ForEach(state.columns) { column in
                            cell(
                                column.values[index],
                                state.report.flatMap {
                                    MultiviewReadinessCopy.severity(
                                        of: column.entry, row: cause, in: $0)
                                })
                        }
                    }
                }
            }
            .font(MonitorTheme.font(13)).monospacedDigit()
        }

        private func header(_ column: MultiviewReadinessColumn) -> some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(column.letter).font(MonitorTheme.font(17, weight: .bold))
                Text(column.name).font(MonitorTheme.font(10)).foregroundStyle(MonitorTheme.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }

        private func cell(_ value: String, _ severity: TakeReadiness.Severity?) -> some View {
            Text(value)
                .fontWeight(severity.map { $0 > .unknown } == true ? .semibold : .regular)
                .foregroundStyle(severity?.color ?? MonitorTheme.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        private func settingsSlot(_ entry: MonitorEntryID) -> Int? {
            coordinator.cameraSettingsSlots.first { coordinator.members[$0].entryID == entry }
        }
    }
#endif
