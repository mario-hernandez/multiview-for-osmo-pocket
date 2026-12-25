// Modified in 2026. See CHANGES.md at the top of the repository.
import OpenCineRelay
import OpenCineWatch
import OpenPocketViewCore
import SwiftUI

/// Multiview on the wrist. With several cameras (the iPhone's Multiview): one button for all of
/// them, which ones roll, and an alert when one stops. With one camera it mirrors the iPhone
/// monitor: a 16:9 preview feed, Record / shutter, timecode, and storage. The iPhone owns the
/// camera radio; this app is a WatchConnectivity remote.
@main
struct OpenPocketCineWatchApp: App {
    var body: some Scene {
        WatchCompanionScene(openOnIPhone: WatchGroupCopy.openPhone)
    }
}
