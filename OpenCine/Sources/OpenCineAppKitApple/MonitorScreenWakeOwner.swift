// Modified in 2026. See CHANGES.md at the top of the repository.
#if os(iOS)
import OpenCineAppKit
import SwiftUI
import UIKit

/// One root owns native wake requests across changes of foreground surface.
@MainActor public final class MonitorScreenWakeOwner {
    private let apply: @MainActor (Bool) -> Void
    private var applied: Bool?

    public init(apply: @escaping @MainActor (Bool) -> Void = {
        UIApplication.shared.isIdleTimerDisabled = $0
    }) {
        self.apply = apply
    }

    public func update(enabled: Bool, sceneActive: Bool) {
        set(MonitorScreenWakePolicy.keepAwake(enabled: enabled, sceneActive: sceneActive))
    }

    public func retire() {
        set(false)
    }

    private func set(_ value: Bool) {
        guard applied != value else { return }
        applied = value
        apply(value)
    }
}

extension View {
    /// Install once at the app root, above monitor, playback and settings surfaces.
    /// - Parameter whileInactive: keeps it also under a system alert (a call, a warning), when
    ///   nobody may be near the phone to close it.
    @MainActor public func monitorScreenWake(enabled: Bool, whileInactive: Bool = false) -> some View {
        modifier(MonitorScreenWakeModifier(enabled: enabled, whileInactive: whileInactive))
    }
}

@MainActor private struct MonitorScreenWakeModifier: ViewModifier {
    let enabled: Bool
    let whileInactive: Bool
    @Environment(\.scenePhase) private var phase
    @State private var owner = MonitorScreenWakeOwner()

    private var sceneUp: Bool { phase == .active || (whileInactive && phase == .inactive) }

    func body(content: Content) -> some View {
        content
            .onAppear { owner.update(enabled: enabled, sceneActive: sceneUp) }
            .onChange(of: enabled) { _, value in
                owner.update(enabled: value, sceneActive: sceneUp)
            }
            .onChange(of: sceneUp) { _, value in
                owner.update(enabled: enabled, sceneActive: value)
            }
            .onDisappear { owner.retire() }
    }
}
#endif
