import Foundation
import OpenCineAppKit
import OpenCineMulticam

/// Keeps the shoot's report on this phone (block 4): one file per shoot, written off the main
/// actor after each change.
@MainActor
final class ShootLogStore {
    private let files: ShootLogFiles
    private var askedForTheLast = false

    init(files: ShootLogFiles = .shared) { self.files = files }

    /// `session`'s report changed.
    func changed(_ session: MultiviewSession) {
        if let report = session.coordinator.shootReport {
            files.save(report)
        } else if !askedForTheLast {
            // The stage has just opened: leaving Multiview, or the app closing, does not end a
            // shoot. The report goes on in the same file if it is still the same one.
            askedForTheLast = true
            Task { [files, weak session] in
                guard let last = await files.latest() else { return }
                session?.coordinator.resumeShootReport(last)
            }
        }
    }
}

extension MultiviewSession {
    func shootLogChanged() { shootLogStore.changed(self) }
}

/// The reports on disk: `Documents/Partes`, which the Files app and the Mac also see. Everything
/// happens on its own queue, in the order it was asked for.
final class ShootLogFiles: @unchecked Sendable {
    static let shared: ShootLogFiles = {
        #if DEBUG
            // The UI walk's sample, away from the real reports.
            if let sample = ProcessInfo.processInfo.environment["OPV_UI_REVIEW_TAKE_LOG"] {
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("Partes-de-muestra", isDirectory: true)
                try? FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try? Data(sample.utf8).write(to: folder.appendingPathComponent("muestra.json"))
                return ShootLogFiles(folder: folder)
            }
            // A demonstration writes its takes apart, and never goes on with the ones of the time before.
            if ProcessInfo.processInfo.environment["OPV_UI_REVIEW_MULTIVIEW"] == "1" {
                return ShootLogFiles(
                    folder: FileManager.default.temporaryDirectory
                        .appendingPathComponent("Partes-de-muestra-\(UUID().uuidString)", isDirectory: true))
            }
        #endif
        return ShootLogFiles(
            folder: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Partes", isDirectory: true))
    }()

    /// The UI walk's shortcut to the list of reports, without looking for its row in Settings.
    static var opensAtOnce: Bool {
        #if DEBUG
            return ProcessInfo.processInfo.environment["OPV_UI_REVIEW_TAKE_LOGS"] == "1"
        #else
            return false
        #endif
    }

    private let folder: URL?
    private let queue = DispatchQueue(label: "multiview.takelogs", qos: .utility)
    private let retryAfter: TimeInterval
    /// What the disk has not taken yet, by its file's name: a phone may be full just when a shoot's
    /// last change comes, and nobody would save it again. Only on the queue, like `retrying`.
    private var unsaved: [String: ShootReport] = [:]
    private var retrying = false
    /// The names the operator gave to the marks here, by report. A stage that is still open keeps its
    /// own copy of the report, and what it writes next must not bring the old ones back.
    private var given: [UUID: [ShootReport.MarkID: String]] = [:]

    init(folder: URL?, retryAfter: TimeInterval = 20) {
        self.folder = folder
        self.retryAfter = retryAfter
    }

    /// The file is replaced whole: a phone that dies meanwhile keeps the one before.
    func save(_ report: ShootReport) {
        queue.async { [self] in write(report) }
    }

    /// Keeps the names `report`'s marks have now. Whatever else changed in it stays as it was last
    /// written.
    func renameMarks(_ report: ShootReport) {
        queue.async { [self] in
            given[report.id, default: [:]].merge(report.markNames) { _, new in new }
            write(kept(report) ?? report)
        }
    }

    /// The latest version of that report here, only on the queue.
    private func kept(_ report: ShootReport) -> ShootReport? {
        let name = report.fileName + ".json"
        guard let folder else { return nil }
        return File(url: folder.appendingPathComponent(name), unsaved: unsaved[name]).report
    }

    private func write(_ report: ShootReport) {
        guard let folder else { return }
        var report = report
        if let names = given[report.id] { report.nameMarks(names) }
        let name = report.fileName + ".json"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try report.json().write(to: folder.appendingPathComponent(name), options: .atomic)
            unsaved[name] = nil
        } catch {
            let reason = error as NSError
            ControlLiveLog.line("shoot report: not saved error=\(reason.domain)/\(reason.code)")
            unsaved[name] = report
            guard !retrying else { return }
            retrying = true
            queue.asyncAfter(deadline: .now() + retryAfter) { [weak self] in self?.retry() }
        }
    }

    private func retry() {
        retrying = false
        for report in Array(unsaved.values) { write(report) }
    }

    /// The newest first, each as it is now, also what the disk has not taken yet. A file that is not
    /// a report, or not this version's, is left out.
    func all() async -> [ShootReport] {
        await onQueue { files in files.names().compactMap { $0.report } }
    }

    func latest() async -> ShootReport? {
        await onQueue { files -> ShootReport? in
            for file in files.names() {
                if let report = file.report { return report }
            }
            return nil
        }
    }

    /// What the share sheet takes: the report as the Mac's tool reads it, and `text` for a person.
    func shared(_ report: ShootReport, text: String) async -> [URL] {
        await onQueue { files in
            let place = FileManager.default.temporaryDirectory
                .appendingPathComponent("Partes", isDirectory: true)
            let json = place.appendingPathComponent(report.fileName + ".json")
            let plain = place.appendingPathComponent(report.fileName + ".txt")
            do {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                try report.json().write(to: json, options: .atomic)
                try Data(text.utf8).write(to: plain, options: .atomic)
                return [json, plain]
            } catch {
                return []
            }
        }
    }

    private struct File {
        let url: URL
        let unsaved: ShootReport?
        var report: ShootReport? {
            unsaved ?? (try? Data(contentsOf: url)).flatMap { try? ShootReport(json: $0) }
        }
    }

    /// Their names begin with the date.
    private func names() -> [File] {
        guard let folder else { return [] }
        let urls = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)
        let written = (urls ?? []).filter { $0.pathExtension == "json" }.map(\.lastPathComponent)
        return Set(written).union(unsaved.keys).sorted(by: >).map {
            File(url: folder.appendingPathComponent($0), unsaved: unsaved[$0])
        }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable (ShootLogFiles) -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: work(self)) }
        }
    }
}
