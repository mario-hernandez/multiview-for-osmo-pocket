// Modified in 2026. See CHANGES.md at the top of the repository.
import OpenCineAppKitApple
import SwiftUI

/// The shared join-code sheet, fed from the live model so it dismisses when the network or live
/// state changes.
struct WatcherWiFiCodeSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        WatcherWiFiCodeView(
            appName: AppBrand.name, ssid: model.session.joinedSSID,
            joinCode: model.session.watcherWiFiJoinCode, isLive: model.isLive)
    }
}
