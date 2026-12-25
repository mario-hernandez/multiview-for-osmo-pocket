#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import OpenCineMulticam
    import SwiftUI

    /// «Go on as last time»: the last shoot's network and cameras, in place of the network wizard.
    /// The screen shows it over the stage while `coordinator.offersLastShoot`.
    public struct MultiviewLastShootCard<Link: MultiviewMemberLink>: View
    where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        /// Takes the card away and opens the network wizard.
        let changeNetwork: () -> Void
        /// Takes the card away: the network is ready and the stage goes on with the cameras it has.
        let finish: () -> Void
        /// Leaves Multiview, as the wizard's cancel does.
        let close: () -> Void
        /// Read once: it comes from the app's store.
        @State private var network: MultiviewSavedNetwork?

        public init(
            coordinator: MultiviewCoordinator<Link>, changeNetwork: @escaping () -> Void,
            finish: @escaping () -> Void, close: @escaping () -> Void
        ) {
            self.coordinator = coordinator
            self.changeNetwork = changeNetwork
            self.finish = finish
            self.close = close
        }

        public var body: some View {
            let cameras = coordinator.lastShootCameras
            let allBack = !cameras.isEmpty && cameras.allSatisfy { $0.status == .back }
            GeometryReader { geometry in
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    // A phone on its side is short: the card scrolls only when it does not fit.
                    ViewThatFits(in: .vertical) {
                        card(cameras).monitorGlass(in: Self.shape)
                        ScrollView { card(cameras) }.monitorGlass(in: Self.shape)
                    }
                    .frame(width: min(460, max(0, geometry.size.width - 32)))
                    .frame(maxHeight: max(0, geometry.size.height - 24))
                    .environment(\.colorScheme, .dark)
                    .shadow(radius: 24)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("multiview.lastShoot")
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .font(MonitorTheme.font(16)).foregroundStyle(MonitorTheme.text)
            .tint(MonitorTheme.accent).buttonStyle(MultiviewPressStyle())
            .onAppear { network = coordinator.lastShootNetwork }
            // Every camera is here: there is nothing left to read or press.
            .onChange(of: allBack) { _, back in if back { goOn() } }
        }

        private static var shape: RoundedRectangle {
            RoundedRectangle(cornerRadius: MonitorTheme.radius)
        }

        private func card(_ cameras: [MultiviewLastShootState.Camera]) -> some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(MultiviewLastShootCopy.title).font(MonitorTheme.font(20, weight: .semibold))
                    Spacer()
                    Button(localized("Close"), action: close)
                        .frame(minWidth: 64, minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("multiview.lastShoot.close")
                }
                if let network {
                    Text(
                        network.hotspot
                            ? localized("This iPhone’s hotspot · \(network.ssid)")
                            : localized("Wi-Fi “\(network.ssid)”")
                    )
                    .foregroundStyle(MonitorTheme.muted)
                }
                VStack(spacing: 6) { ForEach(cameras) { row($0) } }
                note
                buttons(cameras)
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
        }

        private func row(_ camera: MultiviewLastShootState.Camera) -> some View {
            HStack(spacing: 12) {
                Text(camera.letter)
                    .font(MonitorTheme.font(18, weight: .bold))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(camera.name).font(MonitorTheme.font(14)).lineLimit(1)
                    if let text = caption(camera) {
                        Text(text)
                            .font(MonitorTheme.font(12))
                            .foregroundStyle(needsLook(camera) ? .orange : MonitorTheme.muted)
                    }
                }
                Spacer(minLength: 8)
                if camera.status == .connecting {
                    ProgressView().controlSize(.small)
                } else if camera.status == .back {
                    Image(systemName: "checkmark").foregroundStyle(MonitorTheme.accent)
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(
                MonitorTheme.raised, in: RoundedRectangle(cornerRadius: MonitorTheme.radius)
            )
            .accessibilityElement(children: .combine)
        }

        private func caption(_ camera: MultiviewLastShootState.Camera) -> String? {
            switch camera.status {
            case .waiting:
                coordinator.lastShoot.step == .looking ? localized("Looking for it…") : nil
            case .connecting: camera.detail
            case .back: localized("Connected")
            case .failed: MultiviewCopy.couldNotConnect
            case .missing: localized("Not showing up")
            case .unanswered: localized("Not answering")
            }
        }

        private func needsLook(_ camera: MultiviewLastShootState.Camera) -> Bool {
            switch camera.status {
            case .failed, .missing, .unanswered: true
            case .waiting, .connecting, .back: false
            }
        }

        /// One thing to know at a time: before the press, how not to cut a clip; then what fails.
        @ViewBuilder
        private var note: some View {
            if coordinator.lastShoot.step == .offered {
                Text(
                    coordinator.lastShootMayBeRecording
                        ? MultiviewLastShootCopy.overWiFiFirst : MultiviewLastShootCopy.stopFirst
                )
                .font(MonitorTheme.font(13)).foregroundStyle(MonitorTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            } else if let problem = coordinator.lastShootProblem {
                Text(problem)
                    .font(MonitorTheme.font(14)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("multiview.lastShoot.problem")
            } else if coordinator.lastShoot.step == .joining {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(localized("Joining the Wi-Fi…"))
                }
                .font(MonitorTheme.font(14)).foregroundStyle(MonitorTheme.muted)
            }
        }

        @ViewBuilder
        private func buttons(_ cameras: [MultiviewLastShootState.Camera]) -> some View {
            let step = coordinator.lastShoot.step
            let back = cameras.filter { $0.status == .back }.map(\.letter)
            let settled = !cameras.contains { $0.status == .connecting }
            let unanswered = cameras.filter { $0.status == .unanswered }.count
            VStack(spacing: 8) {
                if step == .offered {
                    button(localized("Go on"), id: "go", main: true) {
                        coordinator.resumeLastShoot()
                    }
                } else if step == .ended, settled {
                    button(localized("Try again"), id: "tryAgain", main: true) {
                        coordinator.resumeLastShoot()
                    }
                }
                // The operator's word, after looking at the camera: only then over Bluetooth.
                if unanswered > 0, settled {
                    button(
                        unanswered == 1
                            ? localized("It is not recording: connect it")
                            : localized("They are not recording: connect them"), id: "connect"
                    ) {
                        coordinator.connectUnansweredCameras()
                    }
                }
                if !back.isEmpty {
                    button(MultiviewLastShootCopy.goOnWith(back), id: "goOn") { goOn() }
                } else if step == .ended, settled, coordinator.networkConfigured {
                    button(localized("Add cameras by hand"), id: "byHand") { goOn() }
                }
                if coordinator.canChangeLastShootNetwork {
                    button(localized("Change network"), id: "changeNetwork") {
                        coordinator.giveUpLastShoot()
                        changeNetwork()
                    }
                }
            }
        }

        private func button(
            _ title: String, id: String, main: Bool = false, action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                Text(title)
                    .font(MonitorTheme.font(16, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(main ? MonitorTheme.onAccent : MonitorTheme.text)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(
                        main ? MonitorTheme.accent : MonitorTheme.raised,
                        in: RoundedRectangle(cornerRadius: MonitorTheme.radius)
                    )
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("multiview.lastShoot.\(id)")
        }

        private func goOn() {
            coordinator.leaveLastShoot()
            finish()
        }
    }
#endif
