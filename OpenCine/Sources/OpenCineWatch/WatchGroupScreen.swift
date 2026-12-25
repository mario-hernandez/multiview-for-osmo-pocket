#if os(watchOS)
import OpenCineCore
import OpenCineRelay
import SwiftUI
import WatchKit

/// Several cameras on the wrist: which ones roll, how long, one button for all of them and, at the
/// other end of the screen, one to mark a moment of the take.
public struct WatchGroupScreen: View {
    @Environment(WatchSessionController.self) private var controller
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.scenePhase) private var scenePhase
    @State private var asksPartialStart = false
    private let group: WatchGroup
    private let keeper: WatchGroupKeeper

    public init(group: WatchGroup, keeper: WatchGroupKeeper) {
        self.group = group
        self.keeper = keeper
    }

    private var interactive: Bool { scenePhase == .active && !isLuminanceReduced }
    private var linked: Bool { controller.isReachable }
    private var isLost: Bool { keeper.monitor.isLost }
    private var sending: Bool { keeper.isSending(controller, group) }

    public var body: some View {
        GeometryReader { space in
            if keeper.isCurrent || keeper.monitor.isWatching {
                stage(space.size)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "iphone").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text(WatchGroupCopy.openPhone).font(.system(size: 15, weight: .medium))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, WatchGroupLayout.margin)
                .frame(width: space.size.width, height: space.size.height)
            }
        }
        .background(.black)
        .ignoresSafeArea(edges: .bottom)
        .confirmationDialog(
            WatchGroupCopy.blocks(group.cameras), isPresented: $asksPartialStart, titleVisibility: .visible
        ) {
            Button(WatchGroupCopy.startReady(group.ready)) { send(.startReady) }
            Button("Cancelar", role: .cancel) {}
        }
        #if DEBUG
            .task { await playScript() }
        #endif
    }

    private func stage(_ size: CGSize) -> some View {
        let asked = isLuminanceReduced || isLost ? nil : keeper.quiet.step
        // The question takes the place of the cameras, never the record button's.
        let words = asked == nil ? notice : nil
        let full = self.layout(size, words)
        // On a small watch, words that only repeat a camera's own line must not cover the others.
        let repeated = full.noticeCovers && keeper.messageIsOnItsLine && words == keeper.message
        let shown = repeated ? nil : words
        let layout = repeated ? self.layout(size, nil) : full
        return VStack(spacing: 0) {
            header(layout, width: size.width).frame(minHeight: layout.header)
            if let asked {
                question(asked).padding(.top, WatchGroupLayout.gap)
            } else {
                VStack(spacing: layout.rowGap) { ForEach(group.cameras) { row($0, layout) } }
                    .frame(height: layout.rows)
                    .overlay { if layout.noticeCovers, let shown { covering(shown) } }
                    // Nothing to touch here; the mark button's reach comes a little way down.
                    .allowsHitTesting(false)
                    .padding(.top, WatchGroupLayout.gap)
            }
            if !layout.noticeCovers, let shown {
                Text(shown).font(.system(size: 12, weight: .medium)).foregroundStyle(.orange)
                    .multilineTextAlignment(.center).lineLimit(max(1, layout.noticeLines))
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity).padding(.top, WatchGroupLayout.gap)
            }
            Spacer(minLength: WatchGroupLayout.gap)
            if !isLuminanceReduced, !group.cameras.isEmpty { controls(layout) }
        }
        .padding(.horizontal, WatchGroupLayout.margin).padding(.bottom, WatchGroupLayout.bottom)
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    private func layout(_ size: CGSize, _ words: String?) -> WatchGroupLayout {
        WatchGroupLayout(
            width: size.width, height: size.height, cameras: group.cameras.count,
            marks: group.marks != nil, notice: words?.count ?? 0, buttons: !isLuminanceReduced)
    }

    // MARK: What the cameras do

    private func header(_ layout: WatchGroupLayout, width: Double) -> some View {
        HStack(spacing: WatchGroupLayout.headerGap) {
            Group {
                if let since = group.rollingSince {
                    if isLuminanceReduced {
                        // A dimmed watch may not redraw: a counter running over old dots would lie.
                        Text(Duration.seconds(max(0, group.sentAt.timeIntervalSince(since)))
                            .formatted(.time(pattern: .minuteSecond)))
                            .monospacedDigit().foregroundStyle(.red)
                    } else {
                        Text(timerInterval: since...since.addingTimeInterval(24 * 3600), countsDown: false)
                            .monospacedDigit().foregroundStyle(.red)
                    }
                } else {
                    Text(group.cameras.isEmpty ? WatchGroupCopy.noCameras : WatchGroupCopy.count(group.cameras.count))
                }
            }
            .font(.system(size: group.cameras.isEmpty ? 15 : clock(width), weight: .semibold, design: .rounded))
            // The time keeps its size; "3 cameras" beside the mark button has to give way.
            .lineLimit(group.cameras.isEmpty ? 3 : 1)
            .minimumScaleFactor(group.cameras.isEmpty ? 0.8 : group.rollingSince == nil ? 0.6 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !group.cameras.isEmpty {
                let guarded = keeper.awake.isArmed && keeper.isCurrent && !isLost
                Image(systemName: guarded ? "bell.fill" : "bell.slash")
                    .font(.system(size: WatchGroupLayout.bell))
                    .foregroundStyle(guarded ? Color.secondary : .orange)
                    .accessibilityLabel(guarded
                        ? OperatorWords.say("Alerts on with your wrist down", "Avisos activos con la muñeca bajada") : WatchGroupCopy.unguarded)
            }
            // Only during a take, and as far from stop as the screen allows.
            if group.marks != nil, !isLuminanceReduced { markButton(layout) }
        }
    }

    private func clock(_ width: Double) -> Double {
        guard group.marks != nil, let since = group.rollingSince else { return 22 }
        return WatchGroupLayout.clock(width: width, hours: group.sentAt.timeIntervalSince(since) > 3590)
    }

    /// It never waits for the link: the keeper holds the tap and its moment until the phone has it.
    private func markButton(_ layout: WatchGroupLayout) -> some View {
        Button { keeper.mark(through: controller) } label: {
            Text(keeper.noted.map(WatchGroupCopy.marked) ?? WatchGroupCopy.mark)
                .font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(keeper.noted == nil ? Color.white : .black)
                .opacity(keeper.marks.isWaiting ? 0.5 : 1)
                .padding(.horizontal, 6)
                .frame(width: WatchGroupLayout.markWidth, height: layout.header)
                .background(Capsule().fill(keeper.noted == nil ? Color.white.opacity(0.2) : .green))
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain).disabled(!interactive)
        .accessibilityLabel(OperatorWords.say("Mark this moment", "Marcar este momento"))
    }

    private func row(_ camera: WatchGroup.Camera, _ layout: WatchGroupLayout) -> some View {
        let trouble = camera.problem.map(WatchGroupCopy.problem) ?? camera.block.flatMap {
            // A camera that is only finishing an order is not news.
            $0 == .busy ? nil : WatchGroupCopy.block($0)
        }
        let amber = camera.warnings?.joined(separator: " · ")
        let spoken: [String?] = [
            camera.id, camera.name, trouble
                ?? (camera.recording == true
                    ? OperatorWords.say("recording", "grabando") : OperatorWords.say("stopped", "parada")), amber,
            camera.batteryPercent.map { OperatorWords.say("battery \($0) percent", "batería \($0) por ciento") },
        ]
        return HStack(spacing: 6) {
            Circle().fill(camera.recording == true ? Color.red : .clear)
                .overlay { Circle().strokeBorder(camera.recording == true ? Color.red : .gray, lineWidth: 1.5) }
                .frame(width: 11, height: 11)
            Text(camera.id).font(.system(size: layout.font(15), weight: .bold, design: .rounded))
            if let trouble {
                Text(trouble).font(.system(size: layout.font(13), weight: .medium)).foregroundStyle(.orange)
                    .lineLimit(1).minimumScaleFactor(0.7)
            } else if let amber {
                Text(amber).font(.system(size: layout.font(13), weight: .medium)).foregroundStyle(.yellow)
                    .lineLimit(1).minimumScaleFactor(0.65)
            } else {
                // Two Osmos share the start of their name; the end tells them apart.
                Text(camera.name).font(.system(size: layout.font(13))).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 2)
            if let battery = camera.batteryPercent {
                Text("\(battery)%").font(.system(size: layout.font(12), weight: .medium)).monospacedDigit()
                    .foregroundStyle(battery <= 20 ? .red : battery <= 40 ? .orange : .secondary)
            }
        }
        .padding(.horizontal, 8).frame(height: layout.row)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(camera.problem == nil ? Color.white.opacity(0.09) : .orange.opacity(0.22)))
        .opacity(isLost ? 0.45 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken.compactMap { $0 }.joined(separator: ", "))
    }

    private var notice: String? {
        if isLost { return WatchGroupCopy.lost }
        if isLuminanceReduced {
            let hour = group.sentAt.formatted(date: .omitted, time: .shortened)
            return OperatorWords.say("As of \(hour)", "Datos de las \(hour)")
        }
        if let message = keeper.message { return message }
        guard controller.isReachable else { return WatchGroupCopy.openPhone }
        // It stays while it is true: whoever felt the touch may look a good while later.
        return group.soundsUnrecorded == true ? WatchGroupCopy.soundsUnrecorded : nil
    }

    /// Every touch beeps unless the watch is in silent mode, and only the operator can hear it.
    private func question(_ step: WatchSilenceCheck.Step) -> some View {
        VStack(spacing: WatchGroupLayout.gap) {
            Text(step == .asking ? WatchGroupCopy.didItSound : WatchGroupCopy.howToSilence)
                .font(.system(size: 13, weight: .medium)).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                switch step {
                case .asking:
                    answer(WatchGroupCopy.itSounded) { keeper.answerSilence(sounded: true) }
                    answer(WatchGroupCopy.itDidNot) { keeper.answerSilence(sounded: false) }
                case .explaining:
                    answer(WatchGroupCopy.tryAgain) { keeper.repeatSilence() }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func answer(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity).frame(height: WatchGroupLayout.answer)
                .background(Capsule().fill(.white.opacity(0.2))).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!interactive)
    }

    /// Words that do not fit under the cameras take their place while they last.
    private func covering(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(.orange)
            .multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
    }

    // MARK: Orders

    private func controls(_ layout: WatchGroupLayout) -> some View {
        HStack(spacing: layout.button < 52 ? 6 : 8) {
            recordButton(layout.button)
            if !group.missing.isEmpty {
                Button { tap { send(.startMissing) } } label: {
                    Text(WatchGroupCopy.startMissing(group.missing))
                        .font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(.black).padding(.horizontal, 10).frame(height: 36)
                        .background(Capsule().fill(.orange))
                }.buttonStyle(.plain).disabled(!linked || sending || !interactive)
            }
            if !group.alerts.isEmpty || group.soundsUnrecorded == true {
                Button { send(.dismissAlerts) } label: {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                        .frame(width: 36, height: 36).background(Circle().fill(.white.opacity(0.16)))
                }.buttonStyle(.plain).disabled(!linked || sending || !interactive)
                    .accessibilityLabel(OperatorWords.say("Seen", "Visto"))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func recordButton(_ side: Double) -> some View {
        Button { tap(press) } label: {
            ZStack {
                Circle().stroke(group.stops ? .red : .white.opacity(0.6), lineWidth: 3)
                    .frame(width: side - 6, height: side - 6)
                if sending {
                    ProgressView().frame(width: 26, height: 26)
                } else {
                    RoundedRectangle(cornerRadius: group.stops ? 4 : 17, style: .continuous).fill(.red)
                        .frame(width: group.stops ? 19 : side - 18, height: group.stops ? 19 : side - 18)
                }
            }
            // A smaller circle on a small watch, never a smaller target.
            .frame(width: side, height: side).contentShape(Rectangle().inset(by: (side - 52) / 2))
        }
        .buttonStyle(.plain)
        .disabled(!linked || sending || !interactive || group.cameras.isEmpty)
        .opacity(linked && (group.press != .none || isLost) ? 1 : 0.4)
        .accessibilityLabel(
            group.stops ? OperatorWords.say("Stop all", "Parar todas") : OperatorWords.say("Record all", "Grabar con todas"))
    }

    /// The button turns from stop into record under the finger: a tap that late is not for it.
    private func tap(_ action: () -> Void) {
        if keeper.acceptsTap { action() }
    }

    private func press() {
        // Without news from the phone the order itself finds out whether it still listens.
        if isLost {
            send(group.stops ? .stopReady : .startAll)
            return
        }
        switch (group.press, group.stops) {
        case (.waiting, _): return
        case (.none, _): keeper.say(WatchGroupCopy.blocks(group.cameras))
        case (.all, true): send(.stopAll)
        case (.all, false): send(.startAll)
        // Stopping the ones that answer is always right; starting without one is the operator's call.
        case (.some, true): send(.stopReady)
        case (.some, false): asksPartialStart = true
        }
    }

    private func send(_ command: WatchGroupCommand) { keeper.send(command, through: controller) }

    #if DEBUG
        /// Development only, where nobody can tap a simulated wrist: `MULTIVIEW_WRIST_SCRIPT`
        /// holds orders and seconds, such as "startAll@3,mark@8,startMissing@16,stopAll@20".
        private func playScript() async {
            let script = ProcessInfo.processInfo.environment["MULTIVIEW_WRIST_SCRIPT"] ?? ""
            let began = Date()
            for step in script.split(separator: ",") {
                let parts = step.split(separator: "@")
                guard parts.count == 2,
                    let command = WatchGroupCommand.allCases.first(where: { $0.name == parts[0] }),
                    let second = Double(parts[1])
                else { continue }
                try? await Task.sleep(for: .seconds(max(0, second - Date().timeIntervalSince(began))))
                if command.isMark { keeper.mark(through: controller) } else { send(command) }
            }
        }
    #endif
}
#endif
