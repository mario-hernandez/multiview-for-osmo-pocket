import Foundation
import OpenCineAppKit

/// Multiview sends reports to nobody: this stands in for the Sentry adapter of the original app. The
/// local diagnostics (sharing the report by hand) still work, because they do not go through here.
final class SilentReliabilitySink: ReliabilityReportingSink {
    var isEnabled: Bool { false }
    func start(dsn: String, cacheRoot: URL) {}
    func close() {}
    func flush(timeout: TimeInterval) {}
    func addBreadcrumb(category: String, message: String, data: [String: String]?) {}
    func setTags(_ tags: [String: String]) {}
    func capture(_ event: ReliabilityEvent, attachment: Data, attachmentName: String) {}
}
