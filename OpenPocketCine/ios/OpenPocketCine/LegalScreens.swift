// Modified in 2026. See CHANGES.md at the top of the repository.
import MonitorPresentation
import MonitorUI
import OpenCineCameraControls
import SwiftUI

/// In-app legal pages. Privacy and terms are this app's own text; licenses and NOTICE are the repository's LICENSE,
/// THIRD-PARTY-NOTICES.md and NOTICE, copied into the bundle's Legal folder at build time (OpenCine
/// `scripts/stage-legal-resources.py`), with the platform's third-party notices.
extension MonitorLegalDocuments {
    static let app = MonitorLegalDocuments(
        wordmark: AppBrand.name, privacy: .text(appPrivacy), terms: .text(appTerms),
        licenses: bundledText([
            resource("LICENSE", extension: "txt", subdirectory: "Legal", in: .main),
            resource("THIRD-PARTY-NOTICES", extension: "txt", subdirectory: "Legal", in: .main),
            MonitorPlatformLegalNotices.text,
        ]),
        notice: bundledText([resource("NOTICE", extension: "txt", subdirectory: "Legal", in: .main)]))

    /// Settings shows the same set with the terms as the web page, like the other platforms.
    static let settings = MonitorLegalDocuments(
        wordmark: app.wordmark, privacy: app.privacy,
        terms: OpenPocketCineLinks.terms.map { .link($0) } ?? .unavailable, licenses: app.licenses, notice: app.notice)

    private static let appPrivacy = """
        \(AppBrand.name) talks to your cameras over Bluetooth and your local Wi-Fi. It has no account and no analytics, and it sends no reports of any kind. Nothing leaves your devices unless you share a file, start a live stream or sign in to Frame.io yourself.

        What stays on this phone
        • The names of your cameras and the last network, with its password in the iOS Keychain.
        • Your settings and the .cube files you import.
        • The shoot reports: what was recorded, when, and what went wrong. They are in the Files app and you can delete them.

        What you can send yourself
        • A clip, a shoot report or a diagnostics file, with the share sheet. Apple or the app you pick then handles it.
        • A live stream, to the address you type.
        • Frame.io is optional. If this build is configured for it and you sign in, the clips you pick go from the phone to Adobe. The token stays in the iOS Keychain.

        Face boxes are computed on this phone from the live picture and are not saved.

        Apple may process permission prompts and system diagnostics under its own policies.

        \(AppBrand.name) is a modified version of OpenPocketCine by Erik Sutton, who does not support it. Its code is at github.com/mario-hernandez/multiview-for-osmo-pocket.
        """

    private static let appTerms = """
        \(AppBrand.name) is free software under the Apache License 2.0. You may use, modify, and share it under that license. It is a modified version of OpenPocketCine by Erik Sutton.

        It is not affiliated with, endorsed by, or supported by DJI. "DJI", "Osmo", and "Osmo Pocket" are trademarks of SZ DJI Technology Co., Ltd., used only to identify the cameras the app can talk to.

        What the app knows about the cameras comes from watching how they talk, so it can be incomplete or wrong. Do not rely on this app as the only way to start or stop a take: look at the cameras too.

        The software is provided on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND. See LICENSE in the repository.
        """
}

/// One legal page in the shared legal screen.
struct LegalDocumentView: View {
    typealias Kind = MonitorLegalPage
    let kind: Kind
    let onClose: () -> Void

    var body: some View {
        MonitorLegalDocumentScreen(documents: .app, page: kind, onClose: onClose)
    }
}
