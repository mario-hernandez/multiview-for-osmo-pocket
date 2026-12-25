// Modified in 2026. See CHANGES.md at the top of the repository.
import MonitorPresentation
import MonitorUI
import OpenCineAppKit
import OpenCineCameraControls
import OpenPocketViewCore
import SwiftUI
import UIKit


enum OpenPocketCineLinks {
    /// This version's own page: the author of the original app does not support it.
    static let source = URL(string: "https://github.com/mario-hernandez/multiview-for-osmo-pocket")
    static let reportProblem = URL(string: "https://github.com/mario-hernandez/multiview-for-osmo-pocket/issues/new")
    static let featureRequest = reportProblem
    static let terms = URL(string: "https://github.com/mario-hernandez/multiview-for-osmo-pocket/blob/main/LICENSE")
}

extension OperatorHaptics {
    /// The operator's haptics switch, read at each tap.
    static let app = OperatorHaptics { OperatorPrefs.hapticsEnabled }
}
