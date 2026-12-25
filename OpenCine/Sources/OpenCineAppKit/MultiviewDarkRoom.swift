#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI

    /// The veil itself (`coordinator.darkRoom`): over the whole stage and its tools, under every
    /// notice. It fills the screen and takes the touches only while it is on.
    public struct MultiviewDarkRoom<Link: MultiviewMemberLink>: View where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>

        public init(coordinator: MultiviewCoordinator<Link>) { self.coordinator = coordinator }

        public var body: some View {
            let state = coordinator.darkRoom
            ZStack {
                if state.isOn {
                    MultiviewDarkRoomVeil(state: state, leave: { coordinator.leaveDarkRoom() })
                } else if state.settles {
                    Color.clear.contentShape(Rectangle()).ignoresSafeArea().onTapGesture {}
                        .accessibilityHidden(true)
                }
            }
            .task(id: state.settles) {
                guard state.settles else { return }
                try? await Task.sleep(for: .milliseconds(700))
                coordinator.settleDarkRoom()
            }
            // The hold has been taken: the finger may let go.
            .sensoryFeedback(.impact, trigger: state.isOn) { _, on in on }
        }
    }

    private struct MultiviewDarkRoomVeil: View {
        let state: MultiviewDarkRoomState
        let leave: () -> Void

        /// A brush does not reach this far.
        private static let slide: CGFloat = 120
        private static let red = Color(red: 0.62, green: 0.04, blue: 0.04)

        var body: some View {
            ZStack {
                Color.black
                VStack(spacing: 16) {
                    clock.font(MonitorTheme.font(44, weight: .light)).monospacedDigit()
                        .multilineTextAlignment(.center)
                    HStack(spacing: 26) { ForEach(state.cameras) { letter($0) } }
                        .font(MonitorTheme.font(26, weight: .semibold))
                    Text(localized("Slide to see the cameras")).font(MonitorTheme.font(12))
                        .opacity(0.7)
                }
                .foregroundStyle(Self.red)
                .padding(24)
            }
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {}
            .gesture(
                DragGesture(minimumDistance: 20).onEnded { drag in
                    if hypot(drag.translation.width, drag.translation.height) >= Self.slide {
                        leave()
                    }
                }
            )
            // A brush on the edge does not take the app off the screen: it takes two.
            .defersSystemGestures(on: .all)
            .persistentSystemOverlays(.hidden)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(localized("Dark screen"))
            .accessibilityValue(spoken)
            .accessibilityHint(localized("Shows the cameras again"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { leave() }
            .accessibilityIdentifier("multiview.darkRoom")
        }

        /// The system counts the seconds: no timer of the app's runs for it.
        @ViewBuilder private var clock: some View {
            if let since = state.since {
                Text(since, style: .timer)
            } else if state.nothingRecords {
                Text(localized("Nothing records")).minimumScaleFactor(0.5).lineLimit(1)
            } else {
                Text(verbatim: MultiviewTally.unavailable)
            }
        }

        /// Red says that it records. One that does not is grey and struck through; one that does
        /// not say, a question.
        private func letter(_ camera: MultiviewDarkRoomState.Camera) -> some View {
            Text(verbatim: camera.recording == nil ? "\(camera.letter)?" : camera.letter)
                .strikethrough(camera.recording == false)
                .foregroundStyle(camera.recording == false ? Color(white: 0.3) : Self.red)
        }

        private var spoken: String {
            let rolling = state.cameras.filter { $0.recording == true }.map(\.letter)
            if !rolling.isEmpty {
                return localized("Recording: \(rolling.joined(separator: ", "))")
            }
            return state.nothingRecords ? localized("Nothing records") : ""
        }
    }
#endif
