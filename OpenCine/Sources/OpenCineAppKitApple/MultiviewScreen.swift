// Modified in 2026. See CHANGES.md at the top of the repository.
#if os(iOS)
    import MonitorPresentation
    import MonitorUI
    import OpenCineAppKit
    import OpenCineCore
    import SwiftUI

    /// What the shared Multiview screen needs from the app as views, beside `MultiviewHost`'s
    /// values: each member's picture, the stage's video backdrop, the settings popup's preview and
    /// controls, the borrowed Live View and the network wizard's app values. Kotlin twin:
    /// `MultiviewScreenHost`.
    @MainActor
    public protocol MultiviewScreenHost: MultiviewHost {
        associatedtype Picture: View
        associatedtype Backdrop: ViewModifier
        associatedtype SettingsPreview: View
        associatedtype SettingsControls: View
        associatedtype LiveView: View
        associatedtype MatchPanel: View = EmptyView
        associatedtype AllPanel: View = EmptyView

        /// `slot`'s picture inside its tile (the app's decoder surface), Fit or Fill.
        @ViewBuilder func picture(slot: Int, fill: Bool) -> Picture
        /// Wraps the stage under its popups (a video backdrop reads `geometry`); `enabled` is
        /// false while Live View, the wizard, the Add list or a close covers the stage.
        func backdrop(
            layout: MultiviewPresentationLayout, geometry: MultiviewStageGeometry, enabled: Bool
        ) -> Backdrop
        /// The settings popup's live preview of `slot`'s picture.
        @ViewBuilder func settingsPreview(slot: Int) -> SettingsPreview
        /// The open editor's controls for `category` on `slot`. `enabled` is false while the stage
        /// admits no change or the category is locked; `presented` is false once the popup shows
        /// another camera.
        @ViewBuilder func settingsControls(
            slot: Int, category: MultiviewSettingsCategory, enabled: Bool,
            presented: @escaping () -> Bool, close: @escaping () -> Void
        ) -> SettingsControls
        /// The borrowed Live View for `slot` (`openLiveView(slot:)` lent it); `exit` returns to
        /// the stage.
        @ViewBuilder func liveView(slot: Int, exit: @escaping () -> Void) -> LiveView
        /// The network wizard's app name and camera wording.
        var stationBrand: StationNetworkBrand { get }
        /// The network wizard's platform services (saved networks, the current network).
        var stationServices: StationNetworkServices { get }
        /// Networks the app's saved cameras host (the wizard never offers them as shared).
        var cameraSSIDs: Set<String> { get }
        /// The settings popup's accessibility value while it shows `slot` (nil: no camera
        /// selected yet), a test probe; nil (the default) sets none.
        func settingsAccessibilityValue(slot: Int?) -> String?
        /// The page that copies one camera's settings to the others, shown inside the ready sheet
        /// while `matchesCameras`; `close` returns to the ready page.
        @ViewBuilder func matchPanel(close: @escaping () -> Void) -> MatchPanel
        /// The page that sets a value on every camera at once, under the settings popup's tab
        /// «All» while `setsAllCameras`.
        @ViewBuilder func allPanel() -> AllPanel
    }

    extension MultiviewScreenHost where MatchPanel == EmptyView {
        public func matchPanel(close: @escaping () -> Void) -> EmptyView { EmptyView() }
    }

    extension MultiviewScreenHost where AllPanel == EmptyView {
        public func allPanel() -> EmptyView { EmptyView() }
    }

    extension MultiviewScreenHost {
        public var cameraSSIDs: Set<String> { [] }
        public func settingsAccessibilityValue(slot: Int?) -> String? { nil }
    }

    /// The borrowed Live View's slot, identified by its member.
    private struct MultiviewLiveSlot: Identifiable {
        let slot: Int
        let id: UUID
    }

    /// The shared Multiview screen over a coordinator and its app's host: the stage with its tools,
    /// tiles and record, the Add list, the network wizard (locked while cameras use the network),
    /// the camera settings popup, Live View, the close and cleanup prompts and the foreground
    /// rules. Present it full screen; it dismisses itself when the stage closes. Kotlin twin:
    /// `MultiviewScreen`.
    public struct MultiviewScreen<Link: MultiviewMemberLink, Host: MultiviewScreenHost>: View
    where Link.Camera: Sendable {
        @Environment(\.dismiss) private var dismiss
        @Environment(\.scenePhase) private var scenePhase
        private let coordinator: MultiviewCoordinator<Link>
        private let host: Host
        private let startsSession: Bool
        @State private var adding: Int?
        @State private var showNetwork = false
        @State private var showLeave = false
        @State private var liveSlot: MultiviewLiveSlot?
        @State private var settingsSlot: Int?
        /// The Timecode Jam panel is open (the TC tool, #454).
        @State private var showTimecode = false
        /// The ready sheet is open, and on which of its two pages.
        @State private var showReadiness = false
        @State private var showMatch = false
        /// The last shoot's card stands in for the network wizard.
        @State private var showLastShoot = false
        /// One of the stage's own popups is over it.
        @State private var stagePopup = false
        @State private var stageGeometry = MultiviewStageGeometry()

        /// - Parameter startsSession: false for a review fixture: the stage is not started, and
        ///   neither the foreground nor the network button reach it.
        public init(coordinator: MultiviewCoordinator<Link>, host: Host, startsSession: Bool = true) {
            self.coordinator = coordinator
            self.host = host
            self.startsSession = startsSession
        }

        public var body: some View {
            NavigationStack {
                MultiviewStageSurface(
                    arrangement: coordinator.presentation.layout.arrangement,
                    selected: coordinator.presentation.selected,
                    slots: coordinator.members.count, order: coordinator.presentation.order
                ) { viewport in
                    stageContent(viewport: viewport)
                        .toolbar(.hidden, for: .navigationBar)
                        .statusBarHidden(true)

                        .allowsHitTesting(!covered && !coordinator.closing)
                        .overlay {
                            if coordinator.closing {
                                ProgressView(coordinator.networkRestore.closingProgress).padding()
                                    .background(
                                        .ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                            }
                        }
                        .accessibilityHidden(covered)
                        .overlay {
                            if let slot = adding {
                                cameraPicker(slot)
                            }
                        }
                        .overlay { if showLastShoot { lastShootCard } }
                        .onChange(of: adding != nil) { _, open in coordinator.addListOpen = open }
                        .fullScreenCover(item: $liveSlot, onDismiss: { coordinator.closeLiveView() }) {
                            live in
                            host.liveView(slot: live.slot) { liveSlot = nil }
                        }
                        .alert(
                            localized("Multiview"),
                            isPresented: Binding(
                                get: { coordinator.error != nil },
                                set: { if !$0 { coordinator.error = nil } })
                        ) {
                            Button(localized("OK")) { coordinator.error = nil }
                            if coordinator.hasPendingCleanup {
                                Button(localized("Close anyway")) { dismiss() }
                            }
                        } message: {
                            Text(coordinator.error ?? "")
                        }
                        .confirmationDialog(
                            coordinator.networkRestore.closeQuestion,
                            isPresented: $showLeave, titleVisibility: .visible
                        ) {
                            Button(MultiviewNetworkRestore.closeAction) { leaveStage() }
                        }
                        .onChange(of: scenePhase) { _, phase in
                            if startsSession {
                                coordinator.setInBackground(phase == .background)
                                coordinator.setApplicationActive(phase == .active)
                            }
                        }
                        .onReceive(
                            NotificationCenter.default.publisher(
                                for: UIApplication.willResignActiveNotification)
                        ) { _ in
                            if startsSession { coordinator.setApplicationActive(false) }
                        }
                        .onReceive(
                            NotificationCenter.default.publisher(
                                for: UIApplication.didBecomeActiveNotification)
                        ) { _ in
                            if startsSession { coordinator.setApplicationActive(true) }
                        }
                        .onChange(of: coordinator.presentation.layout) { _, _ in
                            coordinator.persistStage()
                        }
                        .onChange(of: coordinator.presentation.selected) { _, _ in
                            coordinator.persistStage()
                        }
                        .onAppear {
                            let asks = coordinator.screenAppeared(startsSession: startsSession)
                            // The last shoot's card first; the wizard is one press away in it.
                            let lastShoot = asks && !showNetwork && coordinator.offersLastShoot
                            showLastShoot = lastShoot
                            showNetwork = asks && !lastShoot
                        }
                }
                .ignoresSafeArea(.container)
            }
            .interactiveDismissDisabled()
            .sheet(isPresented: $showNetwork) {
                MultiviewNetworkSheet(
                    coordinator: coordinator, host: host,
                    cancel: {
                        showNetwork = false
                        leaveStage()
                    }, complete: { showNetwork = false }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(MonitorTheme.background)
                .interactiveDismissDisabled()
            }
            .sheet(isPresented: $showTimecode) {
                if let jam = host.timecodeJam {
                    MultiviewTimecodeJamPanel(jam: jam, close: { showTimecode = false })
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                        .presentationBackground(MonitorTheme.background)
                }
            }
            .sheet(isPresented: $showReadiness, onDismiss: { showMatch = false }) {
                readinessSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(MonitorTheme.background)
            }
            // A take may start from the wrist or on the cameras: the red alarm, «Mark» and the stop
            // button are on the stage, under the sheet.
            .onChange(of: coordinator.anyRecording) { _, rolling in
                if rolling { showReadiness = false }
            }
        }

        /// The wizard, the last shoot's card or the Add list is over the stage.
        private var covered: Bool { showNetwork || showLastShoot || adding != nil }

        private var lastShootCard: some View {
            MultiviewLastShootCard(
                coordinator: coordinator,
                changeNetwork: {
                    showLastShoot = false
                    showNetwork = true
                },
                finish: { showLastShoot = false },
                close: {
                    showLastShoot = false
                    leaveStage()
                })
        }

        /// The ready page, or the app's match page in its place.
        @ViewBuilder
        private var readinessSheet: some View {
            if showMatch {
                host.matchPanel(close: { showMatch = false })
            } else {
                MultiviewReadinessPanel(
                    coordinator: coordinator,
                    openSettings: { slot in
                        showReadiness = false
                        settingsSlot = slot
                    }, match: openMatch, close: { showReadiness = false })
            }
        }

        private var openMatch: (() -> Void)? {
            guard host.matchesCameras else { return nil }
            return { showMatch = true }
        }

        /// Closes the stage and leaves; it stays while a camera's cleanup is unfinished.
        private func leaveStage() {
            Task { if await coordinator.closeStage() { dismiss() } }
        }

        private func stageContent(viewport: MultiviewStageViewport) -> some View {
            let safe = viewport.safeArea
            let layout = viewport.layout
            let presentation = coordinator.presentation
            let backdropOn =
                liveSlot == nil && !covered && !coordinator.closing && !coordinator.darkRoom.isOn
            return MultiviewStage(
                tiles: coordinator.members.indices.map(coordinator.stageTile), layout: layout,
                viewport: viewport.size, safeArea: safe,
                arrangement: Binding(
                    get: { presentation.layout.arrangement },
                    set: { presentation.layout = MultiviewStageLayout(arrangement: $0) }),
                selected: Binding(get: { presentation.selected }, set: { presentation.selected = $0 }),
                fill: Binding(
                    get: { presentation.fill },
                    set: {
                        presentation.fill = $0
                        coordinator.persistStage()
                    }),
                tools: MultiviewTool.screen,
                readouts: coordinator.programReadouts,
                lut: coordinator.lutOn,
                recording: coordinator.anyRecording, busy: coordinator.busy,
                groupBusy: coordinator.groupRecordingBusy,
                confirmsRecord: host.confirmsRecord,
                // Only a stage that chose its network offers the Shared Wi-Fi page.
                network: coordinator.choosesNetwork
                    ? MultiviewStageButton(
                        title: localized("Shared Wi-Fi"), value: coordinator.ssid, icon: .wifi,
                        enabled: !(coordinator.busy || coordinator.connectingCameras),
                        identifier: "multiview.network", action: { if startsSession { showNetwork = true } }
                    ) : nil,
                // One tap reopens the remembered cameras discovery finds now (none: hidden).
                reconnectLast: coordinator.lastCamerasFound > 0
                    ? MultiviewStageButton(
                        title: MultiviewCopy.reconnectLast,
                        value: MultiviewCopy.lastCamerasFound(coordinator.lastCamerasFound),
                        icon: .refreshCw, identifier: "multiview.reconnectLast",
                        // A camera that may still be recording is looked for over the network.
                        action: { coordinator.resumeLastShoot() }
                    ) : nil,
                geometry: stageGeometry,
                actions: MultiviewStageActions(
                    openLiveView: openLiveView, add: add, perform: perform,
                    toggleLUT: { coordinator.toggleLUT() },
                    openSettings: { settingsSlot = $0 }, close: close,
                    recordContext: coordinator.recordContext(slot:),
                    record: { plan, slot in await coordinator.record(plan, together: slot == nil) },
                    popupsClosed: closePopups,
                    toggleFalseColor: { coordinator.toggleFalseColor() },
                    popupChanged: { stagePopup = $0 }, holdDisplay: holdDisplay),
                picture: { host.picture(slot: $0, fill: presentation.fill) },
                backdrop: host.backdrop(
                    layout: layout, geometry: stageGeometry, enabled: backdropOn)
            )
            .multiviewStageState(presentation)
            .multiviewStageServices(
                MultiviewStageServices(
                    availability: coordinator.toolAvailability, automaticLUT: true,
                    openTimecodeJam: openTimecodeJam))
            .multiviewStageVisible(liveSlot == nil)
            .overlay(alignment: .topLeading) {
                MultiviewTakeTool(
                    coordinator: coordinator, place: layout.takeTool,
                    openReadiness: {
                        showReadiness = true
                        coordinator.readinessOpened()
                    })
                    // It is drawn over the stage's popups: under one it dims, and a press goes to them.
                    .opacity(stagePopup ? 0.4 : 1).allowsHitTesting(!stagePopup)
            }
            .overlay { settingsPanel(viewport: viewport.size, safe: safe) }
            // Over the stage and all its tools, and under every notice.
            .overlay { MultiviewDarkRoom(coordinator: coordinator) }
            .overlay(alignment: .top) {
                MultiviewTakeNotices(coordinator: coordinator)
                    .padding(.horizontal, 16)
                    .padding(.top, safe.top + 8)
            }
        }

        /// Holding DISP: the veil for a dark room, where the stage offers it.
        private var holdDisplay: (() -> Void)? {
            guard coordinator.offersDarkRoom else { return nil }
            return { coordinator.enterDarkRoom() }
        }

        /// The TC tool's action: opens the Timecode Jam panel; nil while the app jams no camera.
        private var openTimecodeJam: (@MainActor @Sendable () -> Void)? {
            guard host.timecodeJam != nil else { return nil }
            let open = $showTimecode
            return { open.wrappedValue = true }
        }

        private func closePopups() {
            settingsSlot = nil
            coordinator.closeEditors()
        }

        @ViewBuilder
        private func settingsPanel(viewport: CGSize, safe: EdgeInsets) -> some View {
            if let slot = settingsSlot {
                // Same trailing side panel as Live View's gimbal controls.
                MultiviewCameraSettingsPanel(
                    coordinator: coordinator, host: host, initialSlot: slot, viewport: viewport,
                    safeArea: safe, close: closePopups
                )
                .accessibilityAddTraits(.isModal)
                .preferredColorScheme(.dark)
            }
        }

        private func add(_ slot: Int) {
            if coordinator.networkConfigured {
                adding = slot
            } else if coordinator.choosesNetwork {
                showNetwork = true
            }
        }

        private func perform(_ action: String, _ slot: Int) {
            switch action {
            case MultiviewCameraAction.lut: coordinator.toggleLUT(slot: slot)
            case MultiviewCameraAction.reconnect: Task { await coordinator.reconnect(slot: slot) }
            case MultiviewCameraAction.experimental:
                Task { await coordinator.tryExperimentalNetwork(slot: slot) }
            // A removed camera's options close with it.
            case MultiviewCameraAction.remove:
                Task {
                    coordinator.leaveLastShoot()
                    _ = coordinator.remove(slot: slot)
                }
            default: break
            }
        }

        private func openLiveView(_ slot: Int) {
            let member = coordinator.members[slot]
            guard member.controlHost != nil, !member.recovering else { return }
            if coordinator.openLiveView(slot: slot) {
                liveSlot = MultiviewLiveSlot(slot: slot, id: member.id)
            }
        }

        private func close() {
            if coordinator.members.contains(where: { $0.camera != nil }) {
                showLeave = true
            } else {
                leaveStage()
            }
        }

        private func cameraPicker(_ slot: Int) -> some View {
            let rows = coordinator.pickerRows()
            return MultiviewCameraPicker(
                rows: rows, footer: coordinator.pickerFooter,
                cancel: { adding = nil }
            ) { id in
                guard rows.contains(where: { $0.id == id }) else { return }
                adding = nil
                Task { coordinator.enqueueAdd(pickerRow: id, slot: slot) }
            }
        }
    }

    /// Every notice of the take, in one column over the stage: the red alarm always first, then
    /// the amber warnings, then what the last press did, what the take left on the cards, how long
    /// nobody watched and since when nothing records. Its own view, so a notice redraws neither the
    /// stage nor its pictures.
    private struct MultiviewTakeNotices<Link: MultiviewMemberLink>: View
    where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>

        var body: some View {
            let alerts = coordinator.recordAlerts
            VStack(spacing: 8) {
                if !alerts.isEmpty {
                    MultiviewRecordAlerts(
                        alerts: alerts, canRecordMissing: coordinator.canRecordMissing,
                        recordMissing: {
                            await coordinator.record(coordinator.recordMissingPlan, together: true)
                        },
                        dismiss: { coordinator.acknowledgeRecordAlert($0.entry) })
                }
                MultiviewTakeWarnings(coordinator: coordinator)
                MultiviewRecordNote(coordinator: coordinator)
                MultiviewTakeReceipt(coordinator: coordinator)
                MultiviewAwayNote(coordinator: coordinator)
                MultiviewPauseNote(coordinator: coordinator)
            }
        }
    }

    /// The take's own button at `MultiviewPresentationLayout.takeTool`: «Mark» while a take runs
    /// (`takeToolMarks`), also on a clean screen; «Ready?» otherwise, with the rest of the tools.
    private struct MultiviewTakeTool<Link: MultiviewMemberLink>: View
    where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        let place: MonitorRect
        let openReadiness: () -> Void

        var body: some View {
            Group {
                if coordinator.takeToolMarks {
                    MultiviewMarkButton(coordinator: coordinator, size: place.width)
                } else if !coordinator.presentation.clean, !coordinator.memberSlots.isEmpty {
                    MultiviewReadinessButton(
                        coordinator: coordinator, size: place.width, open: openReadiness)
                }
            }
            .frame(width: place.width, height: place.height)
            .position(x: place.midX, y: place.midY)
        }
    }

    /// The stage's network wizard: the shared one, locked while cameras use the network.
    struct MultiviewNetworkSheet<Link: MultiviewMemberLink, Host: MultiviewScreenHost>: View
    where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        let host: Host
        var cancel: () -> Void
        var complete: () -> Void

        /// The scan through a camera, when the commissioner can scan.
        private var scan: (@MainActor (@escaping @MainActor (String) -> Void) async throws -> Void)? {
            guard coordinator.scansNetworks else { return nil }
            let coordinator = coordinator
            return { @MainActor onFound in try await coordinator.scanNetworks(onFound: onFound) }
        }

        var body: some View {
            wizard
                .font(MonitorTheme.font(15))
                .foregroundStyle(MonitorTheme.text)
                .tint(MonitorTheme.accent)
                .preferredColorScheme(.dark)
                .accessibilityIdentifier("multiview.networkSetup")
        }

        /// The shared wizard over the coordinator: its scan through a camera, and the "can't list
        /// networks" copy for a commissioner that cannot scan.
        var wizard: StationNetworkSetupView {
            StationNetworkSetupView(
                context: .multiview, brand: host.stationBrand, services: host.stationServices,
                cameraSSIDs: host.cameraSSIDs,
                scan: scan, cameraScansNetworks: coordinator.scansNetworks,
                save: { network in
                    coordinator.selectNetworkSource(hotspot: network.hotspot)
                    coordinator.selectNetwork(network.ssid)
                    coordinator.password = network.password
                    return await coordinator.configureNetwork()
                }, errorMessage: coordinator.networkSetupError,
                close: { if coordinator.networkConfigured { complete() } else { cancel() } },
                lockedNetwork: coordinator.members.contains(where: { $0.camera != nil })
                    ? StationNetwork(
                        ssid: coordinator.ssid, password: coordinator.password,
                        hotspot: coordinator.usePhoneHotspot)
                    : nil,
                complete: complete
            )
        }
    }
#endif
