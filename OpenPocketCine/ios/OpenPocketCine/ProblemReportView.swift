// Modified in 2026. See CHANGES.md at the top of the repository.
import MonitorUI
import OpenCineAppKit
import OpenPocketViewCore
import SwiftUI
import UIKit

/// What to do when something fails. This version sends nothing by itself: whoever films writes an issue
/// and pastes the technical details if they want to.
struct ProblemReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var details = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Write the camera model, its firmware and what happened in an issue on GitHub. It needs a GitHub account and internet.")
                    if let issue = OpenPocketCineLinks.reportProblem {
                        Button("Open a GitHub issue") { openURL(issue) }
                            .accessibilityIdentifier("support.report.issue")
                    }
                }
                Section {
                    Button(copied ? "Copied" : "Copy the technical details") {
                        UIPasteboard.general.string = details
                        copied = true
                    }
                    .accessibilityIdentifier("support.report.copy")
                    DisclosureGroup("Read them first") {
                        Text(verbatim: details).font(.caption.monospaced()).textSelection(.enabled)
                    }
                } footer: {
                    Text("Connections, warnings and crashes. No name, location or Wi-Fi password. Anyone can read a GitHub issue.")
                }
            }
            .font(MonitorTheme.font(15, weight: .regular))
            .navigationTitle("Report a problem").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .tint(LiveDesign.accent)
        .onAppear { details = DiagnosticCenter.shared.manualReport(session: model.session) }
    }
}

/// The shared first-launch ask for automatic reports, in this app's name.
struct ReliabilityConsentPrompt: View {
    @Environment(AppModel.self) private var model
    let onChoice: (Bool) -> Void

    var body: some View {
        ReliabilityConsentSheet(
            productName: AppBrand.name, accent: LiveDesign.accent, onChoice: onChoice,
            privacy: { close in
                LegalDocumentView(kind: .privacy, onClose: close).environment(model)
            })
    }
}
