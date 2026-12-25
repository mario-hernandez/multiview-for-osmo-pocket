// Modified in 2026. See CHANGES.md at the top of the repository.
import MonitorUI
import SwiftUI

/// This app's identity: its name wherever somebody reads it, and Sky Blue on black at launch. What is
/// stored on the phone keeps the `OpenPocketCine` prefix, so nobody loses cameras or settings.
enum AppBrand {
    static let name = "Multiview"

    static var identity: MonitorBrandIdentity {
        MonitorBrandIdentity(
            name: name, monogram: "MV", accent: { Color(red: 0, green: 163 / 255, blue: 230 / 255) },
            glow: Color(red: 45 / 255, green: 111 / 255, blue: 160 / 255))
    }
}

struct LaunchSplashOverlay: View {
    @Binding var isVisible: Bool

    var body: some View {
        MonitorLaunchSplashOverlay(isVisible: $isVisible) {
            MonitorBrandLaunchSplash(AppBrand.identity)
        }
    }
}
