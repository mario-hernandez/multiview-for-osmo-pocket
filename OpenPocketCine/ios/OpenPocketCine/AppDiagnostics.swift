// Modified in 2026. See CHANGES.md at the top of the repository.
import Foundation
import OpenCineAppKit
import OpenCineCameraControls
import OpenPocketViewCore
import UIKit

/// The app's diagnostics: OpenCine's reporting runtime with this app's names, destination,
/// camera network and a silent sink (Multiview sends no reports).
enum AppDiagnostics {
    static let host = DiagnosticsHost(
        product: AppBrand.name, listingName: AppBrand.name,
        releasePackage: "com.opencapture.openpocketcine",
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "unknown",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
        environment: environment,
        sourceRevision: Bundle.main.object(forInfoDictionaryKey: "OPCSourceRevision") as? String
            ?? "unknown",
        supportEmail: DiagnosticsSendCopy.issues,
        redact: { DJICameraNetwork.redact($0) })
    static let consent = ReliabilityReportingConsent()
    static let dsn = ReliabilityReportingDSN {
        [
            Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String,
            Bundle.main.object(forInfoDictionaryKey: "SENTRY_DSN") as? String,
            ProcessInfo.processInfo.environment["SENTRY_DSN"],
        ]
    }
    /// The camera network this app's cameras serve.
    static let gate = ReliabilityReportingGate(cameraIPv4Prefix: "192.168.2.")
    static let origin: FeedIncidentOrigin = {
        #if DEBUG
            let verification = ReliabilityReportingVerification.mode != nil
            let derives = true
        #else
            let verification = false
            let derives = false
        #endif
        return FeedIncidentOrigin(
            derivesTestSource: derives, verification: verification,
            buildIdentity: Bundle.main.object(forInfoDictionaryKey: "OPCBuildIdentity") as? String,
            injectionActivated: { FeedStressAutomation.injectionDidActivate })
    }()
    static let reporting = ReliabilityReporting(
        host: host, consent: consent, dsn: dsn, gate: gate, origin: origin,
        sink: SilentReliabilitySink())
    /// The SDK transport's forwarding session over this runtime (`AppReliabilityURLProtocol`).
    static let forwarder = ReliabilityReportingForwarder(reporting: reporting)
    #if DEBUG
        static let verification = ReliabilityReportingVerification(
            reporting: reporting, sdkEnabled: { false }, crash: {},
            isActive: { UIApplication.shared.applicationState == .active })
    #endif
    static let incidents = FeedIncidentRuntime(
        reporting: reporting,
        directory: DiagnosticCenter.diagnosticsDirectory?
            .appendingPathComponent("incidents", isDirectory: true))
    @MainActor static let problemReporting = ProblemReporting(
        host: host, gate: gate, dsnProvider: dsn.configured,
        isForeground: { UIApplication.shared.applicationState == .active })

    /// Only store builds report `production`; Xcode and ad hoc release installs are `local`.
    private static var environment: String {
        #if DEBUG
            ReliabilityEnvironment.apple(
                debug: true, verification: ReliabilityReportingVerification.mode != nil
            ).rawValue
        #else
            ReliabilityEnvironment.apple(debug: false, verification: false).rawValue
        #endif
    }
}

/// Where an operator sends copied or shared diagnostics. Only a TestFlight build has TestFlight
/// feedback; every other build names this version's GitHub issues.
enum DiagnosticsSendCopy {
    /// Where the shared texts expect a support address.
    static let issues = "github.com/mario-hernandez/multiview-for-osmo-pocket/issues"

    static func isTestFlight(_ environment: String) -> Bool {
        environment == ReliabilityEnvironment.testflight.rawValue
    }

    /// The control note after the compact summary is copied (Share Diagnostics or a screenshot).
    static func copiedNote(environment: String = AppDiagnostics.host.environment) -> String {
        isTestFlight(environment)
            ? "Diagnostics copied. Paste into TestFlight feedback"
            : "Diagnostics copied. Paste them into a GitHub issue"
    }

    /// The Share Diagnostics help on the Settings Support card.
    static func shareHelp(environment: String = AppDiagnostics.host.environment) -> String {
        isTestFlight(environment)
            ? MonitorSettingsCopy.shareDiagnostics
            : "Saves a report with connection events, warnings, and crashes. No name, location, or "
                + "Wi-Fi password. Attach it to a GitHub issue."
    }
}

/// The phone could not write the report somebody asked for.
struct DiagnosticsNotSaved: LocalizedError {
    var errorDescription: String? { "This phone couldn't save the report. Free some space and try again." }
}

/// The Sentry SDK's URL protocol over this app's reporting runtime.
final class AppReliabilityURLProtocol: ReliabilityReportingURLProtocol, @unchecked Sendable {
    override class var forwarder: ReliabilityReportingForwarder { AppDiagnostics.forwarder }
}
