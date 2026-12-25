import MonitorUI
import OpenCineAppKit
import OpenCineMulticam
import SwiftUI

private func localized(_ key: String.LocalizationValue) -> String { String(localized: key) }

/// The reports kept on this phone, to read and share (block 4). Settings opens it.
struct ShootLogView: View {
    var files = ShootLogFiles.shared
    @Environment(\.dismiss) private var dismiss
    @State private var reports: [ShootReport]? = nil

    /// The row that opens it, in Settings.
    static func settingsGroup(open: @escaping () -> Void) -> MonitorSettingsSourceGroup {
        MonitorSettingsSourceGroup(
            id: "shootReports", title: localized("Shoot reports"),
            properties: [
                MonitorSettingsSourceProperty(
                    id: "shootReports.open", title: localized("Reports on this phone"),
                    help: localized(
                        "Every take filmed in Multiview: when each camera recorded, what went wrong and your marks. They are written by themselves."),
                    value: .native(
                        AnyView(
                            MonitorSettingsActionPill(title: localized("Open"), action: open)
                                .accessibilityLabel(localized("Shoot reports"))
                                .accessibilityIdentifier("settings.shootReports"))))
            ])
    }

    var body: some View {
        NavigationStack {
            Group {
                if let reports, reports.isEmpty {
                    Text(localized("No reports yet. The first one is written when you record in Multiview."))
                        .font(MonitorTheme.font(15)).foregroundStyle(MonitorTheme.muted)
                        .multilineTextAlignment(.center).padding(32)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(reports ?? []) { report in
                        NavigationLink(value: report) { row(report) }
                            .listRowBackground(MonitorTheme.surface)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(MonitorTheme.background)
            .navigationTitle(localized("Shoot reports"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ShootReport.self) { report in
                ShootReportView(report: report, files: files) { renamed in
                    guard let index = reports?.firstIndex(where: { $0.id == renamed.id }) else { return }
                    reports?[index] = renamed
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("Close")) { dismiss() }
                }
            }
        }
        .tint(MonitorTheme.accent)
        .preferredColorScheme(.dark)
        .task { reports = await files.all() }
        .accessibilityIdentifier("shootReports")
    }

    private func row(_ report: ShootReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(report.title).font(MonitorTheme.font(16, weight: .semibold))
                .foregroundStyle(MonitorTheme.text)
            Text(report.summary).font(MonitorTheme.font(13)).foregroundStyle(MonitorTheme.muted)
        }
        .padding(.vertical, 4)
    }
}

/// One shoot: its takes, how long each camera recorded, what went wrong and the marks.
private struct ShootReportView: View {
    @State private var report: ShootReport
    let files: ShootLogFiles
    /// The operator gave the marks other names.
    let renamed: (ShootReport) -> Void
    private struct Named: Identifiable {
        let id: ShootReport.MarkID
        let title: String
        let name: String
    }
    @State private var naming: Named? = nil
    private struct Shared: Identifiable {
        let id = UUID()
        let items: [URL]
    }
    @State private var shared: Shared? = nil
    @State private var preparing = false
    @State private var failed = false

    init(report: ShootReport, files: ShootLogFiles, renamed: @escaping (ShootReport) -> Void) {
        _report = State(initialValue: report)
        self.files = files
        self.renamed = renamed
    }

    var body: some View {
        List {
            ForEach(report.takes, id: \.number) { take in
                Section {
                    ForEach(take.cameras, id: \.self) { camera($0) }
                    ForEach(take.incidents, id: \.self) { incident in
                        line(incident.at.clock, incident.text, color: MonitorTheme.recording)
                    }
                    ForEach(Array(take.marks.enumerated()), id: \.offset) { index, mark in
                        Button { rename(mark, take.words(mark, index, named: false), in: take) } label: {
                            HStack(spacing: 8) {
                                line(mark.at.clock, take.words(mark, index).inWholePieces, color: MonitorTheme.accent)
                                Spacer(minLength: 0)
                                MonitorIcon.pencil.frame(width: 14, height: 14)
                                    .foregroundStyle(MonitorTheme.muted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(localized("Changes its name"))
                        .accessibilityIdentifier("shootReports.mark")
                    }
                } header: {
                    Text(take.title).font(MonitorTheme.font(14, weight: .semibold))
                        .foregroundStyle(MonitorTheme.text).textCase(nil)
                } footer: {
                    if !take.closed { Text(ShootReport.unfinished).font(MonitorTheme.font(12)) }
                }
                .listRowBackground(MonitorTheme.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(MonitorTheme.background)
        .navigationTitle(report.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(localized("Share"), action: share).disabled(preparing)
                    .accessibilityIdentifier("shootReports.share")
            }
        }
        .sheet(item: $shared) { MonitorActivityShareSheet(items: $0.items) }
        .sheet(item: $naming) { mark in
            ShootMarkNameView(title: mark.title, name: mark.name) { change in
                switch change {
                case .name(let name): report.nameMarks([mark.id: RunSheet.clean(name)])
                case .push: report.pushMarkNames(from: mark.id)
                case .pull: report.pullMarkNames(from: mark.id)
                }
                files.renameMarks(report)
                renamed(report)
            }
        }
        .alert(localized("The report could not be prepared."), isPresented: $failed) {
            Button(localized("OK"), role: .cancel) {}
        }
    }

    private func rename(_ mark: ShootReport.Mark, _ title: String, in take: ShootReport.Take) {
        naming = Named(
            id: ShootReport.MarkID(take: take.number, at: mark.at, origin: mark.origin),
            title: title, name: mark.note)
    }

    private func share() {
        preparing = true
        Task {
            let items = await files.shared(report, text: report.text)
            preparing = false
            if items.isEmpty { failed = true } else { shared = Shared(items: items) }
        }
    }

    private func camera(_ camera: ShootReport.Camera) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(camera.title).font(MonitorTheme.font(15, weight: .semibold))
                Spacer(minLength: 8)
                Text(camera.length).font(MonitorTheme.font(14)).monospacedDigit()
            }
            .foregroundStyle(MonitorTheme.text)
            if !camera.settings.isEmpty {
                Text(camera.settings.inWholePieces).font(MonitorTheme.font(12)).foregroundStyle(MonitorTheme.muted)
            }
        }
    }

    private func line(_ clock: String, _ text: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(clock).font(MonitorTheme.font(13)).monospacedDigit().foregroundStyle(color)
            Text(text).font(MonitorTheme.font(14)).foregroundStyle(MonitorTheme.text)
        }
    }
}

/// One mark's name, and the two ways to put right a list that has slipped by one.
private struct ShootMarkNameView: View {
    enum Change {
        case name(String), push, pull
    }

    let title: String
    @State var name: String
    let change: (Change) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(localized("Name"), text: $name)
                        .submitLabel(.done).onSubmit { apply(.name(name)) }
                        .accessibilityIdentifier("shootReports.mark.name")
                }
                .listRowBackground(MonitorTheme.surface)
                Section {
                    Button(localized("This mark was one too many")) { apply(.push) }
                } footer: {
                    Text(localized("It is left without a name, and from here on every name moves to the mark after."))
                }
                .listRowBackground(MonitorTheme.surface)
                Section {
                    Button(localized("This name was skipped")) { apply(.pull) }
                } footer: {
                    Text(localized("It goes away, and from here on every name moves to the mark before."))
                }
                .listRowBackground(MonitorTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(MonitorTheme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("Save")) { apply(.name(name)) }
                        .accessibilityIdentifier("shootReports.mark.save")
                }
            }
        }
        .tint(MonitorTheme.accent)
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }

    private func apply(_ made: Change) {
        change(made)
        dismiss()
    }
}

// MARK: The report in words: the same ones on screen and in the shared text.

extension ShootReport {
    static var unfinished: String {
        localized("Without an end: it is still recording, or the app stopped looking.")
    }

    /// The day and the hour of the place where it was filmed.
    var title: String {
        created.date.formatted(
            Date.FormatStyle(
                date: .abbreviated, time: .shortened, timeZone: TimeZone(identifier: zone) ?? .current))
    }

    /// `2 takes · 1 incident · 3 marks`.
    var summary: String {
        let incidents = takes.reduce(0) { $0 + $1.incidents.count }
        let marks = takes.reduce(0) { $0 + $1.marks.count }
        var parts = [takes.count == 1 ? localized("1 take") : localized("\(String(takes.count)) takes")]
        if incidents > 0 {
            parts.append(
                incidents == 1 ? localized("1 incident") : localized("\(String(incidents)) incidents"))
        }
        if marks > 0 {
            parts.append(marks == 1 ? localized("1 mark") : localized("\(String(marks)) marks"))
        }
        return parts.joined(separator: " · ")
    }

    /// What a person reads on paper.
    var text: String {
        var lines = ["\(localized("Shoot report")) · \(title)", summary]
        for take in takes {
            lines += ["", take.title]
            for camera in take.cameras {
                lines.append("  \(camera.title) · \(camera.length)")
                if !camera.settings.isEmpty { lines.append("      \(camera.settings)") }
            }
            if !take.incidents.isEmpty {
                lines.append("  \(localized("What went wrong"))")
                lines += take.incidents.map { "      \($0.at.clock)  \($0.text)" }
            }
            if !take.marks.isEmpty {
                lines.append("  \(localized("Marks"))")
                lines += take.marks.enumerated().map { "      \($1.at.clock)  \(take.words($1, $0))" }
            }
            if !take.closed { lines.append("  \(Self.unfinished)") }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension String {
    /// `a · b c · d` on screen: a line ends after a dot, never before it nor inside a short piece
    /// («battery 98 → 84 %»). A long one, such as the name of a song, may still be split.
    var inWholePieces: String {
        components(separatedBy: " · ")
            .map { $0.count > 24 ? $0 : $0.replacingOccurrences(of: " ", with: "\u{A0}") }
            .joined(separator: "\u{A0}· ")
    }
}

extension ShootReport.Take {
    /// `Take 1 · 18:40:12 to 19:31:41 · 51:28`.
    var title: String {
        let name = localized("Take \(String(number))")
        guard let end, let seconds else { return "\(name) · \(start.clock)" }
        return "\(name) · \(start.clock) – \(end.clock) · \(ShootReport.length(seconds))"
    }

    /// `Mark 2 · 12:41 · Ana García`: its place and its time in the take, and its name.
    func words(_ mark: ShootReport.Mark, _ index: Int, named: Bool = true) -> String {
        let into = TimeInterval(mark.at.milliseconds - start.milliseconds) / 1000
        var parts = [localized("Mark \(String(index + 1))"), ShootReport.length(into)]
        if let large = mark.largeCamera { parts.append(localized("main view \(large)")) }
        if named, !mark.note.isEmpty { parts.append(mark.note) }
        return parts.joined(separator: " · ")
    }
}

extension ShootReport.Camera {
    var title: String { "\(letter) · \(name)" }

    /// How long it recorded, in how many pieces, and what they took from its card.
    var length: String {
        guard !stretches.isEmpty else { return localized("did not record") }
        var parts = [seconds.map { ShootReport.length($0) } ?? localized("length not known")]
        if seconds != nil, stretches.count > 1 {
            parts.append(localized("\(String(stretches.count)) clips"))
        }
        if let savedBytes { parts.append(ShootReport.size(savedBytes)) }
        return parts.joined(separator: " · ")
    }

    /// `4K · 25 fps · D-Log M · 5600K · battery 87 → 61 %`.
    var settings: String {
        guard let sheet = startSheet else { return "" }
        var parts = [sheet.resolution, sheet.fps.map { "\($0) fps" }, sheet.color, sheet.balance]
        parts += [sheet.iso.map { "ISO \($0)" }, sheet.shutter.map { "1/\($0)" }, sheet.lens]
        if let before = sheet.battery {
            let level = endSheet?.battery.map { "\(before) → \($0) %" } ?? "\(before) %"
            parts.append(localized("battery \(level)"))
        }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}
