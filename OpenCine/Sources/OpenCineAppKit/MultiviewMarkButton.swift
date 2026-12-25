#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI

    /// Marks this moment of the take (`coordinator.mark`). The screen shows it only while a take runs
    /// (`takeToolMarks`), away from the record button. It fills a `size` by `size` square, like the
    /// stage's other buttons. A press answers on the button itself, with the mark's number and its
    /// time in the take, and with a vibration; never with a sound, because the cameras record the
    /// room.
    ///
    /// With a run sheet the name the next mark takes is read beside it, and holding the button down
    /// opens two arrows that skip a name or go back one. They leave by themselves.
    public struct MultiviewMarkButton<Link: MultiviewMemberLink>: View where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        let size: CGFloat
        /// The mark just made, for as long as the button says so.
        @State private var told: MultiviewShootMark?
        @State private var refusals = 0
        /// The button is being held down: letting it go is not a mark.
        @State private var held = false
        /// Goes up with every touch of the arrows; nil while they are closed.
        @State private var arrows: Int?

        public init(coordinator: MultiviewCoordinator<Link>, size: CGFloat) {
            self.coordinator = coordinator
            self.size = size
        }

        public var body: some View {
            let sheet = coordinator.runSheet
            Button(action: press) {
                label
                    .frame(width: size, height: size)
                    .background(
                        told == nil ? Color.clear : MonitorTheme.accent,
                        in: RoundedRectangle(cornerRadius: 14))
                    .monitorGlass(in: RoundedRectangle(cornerRadius: 14), density: .compact)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.6)
                    // The finger goes down: whatever the last press was is over.
                    .onChanged { _ in held = false }
                    .onEnded { _ in
                        held = true
                        arrows = 0
                    },
                including: sheet.names.isEmpty ? .subviews : .all
            )
            .sensoryFeedback(.success, trigger: told) { _, mark in mark != nil }
            .sensoryFeedback(.error, trigger: refusals)
            .sensoryFeedback(.selection, trigger: arrows) { _, now in now != nil }
            .task(id: told) {
                guard told != nil else { return }
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled { told = nil }
            }
            .task(id: arrows) {
                guard arrows != nil else { return }
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { arrows = nil }
            }
            .accessibilityLabel(localized("Mark this moment"))
            .accessibilityValue(told == nil ? sheet.nextName ?? "" : answer)
            .accessibilityActions {
                if !sheet.names.isEmpty {
                    Button(localized("Skip this name")) { move(by: 1) }
                    Button(localized("Go back one name")) { move(by: -1) }
                }
            }
            .accessibilityIdentifier("multiview.mark")
            // After the accessibility modifiers, as «Ready?» does: the button's own frame stays small.
            .overlay {
                GeometryReader { proxy in
                    // Portrait keeps the button in the bottom row, landscape at the top of the side.
                    let bottomRow = proxy.frame(in: .global).minY > 400
                    if arrows != nil {
                        chooser(sheet, bottomRow)
                    } else if let name = caption(sheet) {
                        caption(name, bottomRow).allowsHitTesting(false)
                    }
                }
            }
        }

        @ViewBuilder private var label: some View {
            if let told {
                VStack(spacing: 1) {
                    Text(name(of: told)).font(MonitorTheme.font(10, weight: .semibold))
                    Text(told.time).font(MonitorTheme.font(15, weight: .bold)).monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 3)
                .foregroundStyle(MonitorTheme.onAccent)
            } else {
                VStack(spacing: 3) {
                    MonitorIcon.star.frame(width: size * 0.38, height: size * 0.38)
                    Text(localized("Mark")).font(MonitorTheme.font(11, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(MonitorTheme.text)
            }
        }

        // MARK: The run sheet

        /// The name the mark just made took, or the one the next takes; nil without a sheet.
        private func caption(_ sheet: MultiviewRunSheetState) -> String? {
            if let told { return told.name.isEmpty ? nil : told.name }
            return sheet.nextName.map { localized("Next: \($0)") }
        }

        /// In the place of the sentence of «Ready?»: one line above the button in the bottom row, a
        /// few short ones under it on the side, on a dark backing over the picture.
        private func caption(_ name: String, _ bottomRow: Bool) -> some View {
            Text(name)
                .font(MonitorTheme.font(bottomRow ? 12 : 10, weight: .semibold))
                .foregroundStyle(told == nil ? MonitorTheme.text : MonitorTheme.accent)
                .multilineTextAlignment(bottomRow ? .leading : .center)
                .lineLimit(bottomRow ? 1 : 5).minimumScaleFactor(0.7)
                .padding(.horizontal, 3).padding(.vertical, 1)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 5))
                .frame(
                    width: bottomRow ? size * 3.4 : size + 10, height: bottomRow ? 18 : 64,
                    alignment: bottomRow ? .leading : .top
                )
                .offset(x: bottomRow ? 0 : -5, y: bottomRow ? -22 : size + 4)
                .accessibilityHidden(true)
        }

        /// Two arrows and the name between presses. It is as wide as this button and DISP together,
        /// so it never lies on the record button, and the notices are drawn over it.
        private func chooser(_ sheet: MultiviewRunSheetState, _ bottomRow: Bool) -> some View {
            let width = size * 2 + 8
            let height: CGFloat = 96
            return VStack(spacing: 4) {
                Text(sheet.nextName ?? localized("No more names"))
                    .font(MonitorTheme.font(13, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 4) {
                    arrow(.chevronLeft, by: -1, enabled: sheet.next > 0)
                    arrow(.chevronRight, by: 1, enabled: sheet.nextName != nil)
                }
            }
            .padding(4)
            .foregroundStyle(MonitorTheme.text)
            .frame(width: width, height: height)
            .background(MonitorTheme.raised, in: RoundedRectangle(cornerRadius: 14))
            .offset(x: bottomRow ? 0 : size + 8, y: bottomRow ? -(height + 8) : 0)
            // VoiceOver has both as actions of the button.
            .accessibilityHidden(true)
        }

        private func arrow(_ icon: MonitorIcon, by steps: Int, enabled: Bool) -> some View {
            Button { move(by: steps) } label: {
                icon.frame(width: 22, height: 22)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(MonitorButtonStyle())
            .opacity(enabled ? 1 : 0.35).disabled(!enabled)
        }

        private func move(by steps: Int) {
            coordinator.moveRunSheet(by: steps)
            if let touches = arrows { arrows = touches + 1 }
        }

        // MARK: The mark

        /// What the button says after a press, for VoiceOver.
        private var answer: String {
            guard let told else { return "" }
            return [name(of: told), told.time, told.name].filter { !$0.isEmpty }
                .joined(separator: " · ")
        }

        private func name(of mark: MultiviewShootMark) -> String {
            localized("Mark \(String(mark.number))")
        }

        private func press() {
            guard !held else {
                held = false
                return
            }
            guard coordinator.mark(from: .phone, at: coordinator.clock.date()) else {
                refusals += 1
                return
            }
            arrows = nil
            told = coordinator.shootLog.lastMark
        }
    }
#endif
