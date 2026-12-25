import Foundation
import OpenCineCore
import OpenCineMulticam

// The run sheet: the names the next marks take, in order (block D). The ready sheet writes it, the
// marks read it.

/// The sheet and how far it has gone. Written only when it changes.
public struct MultiviewRunSheetState: Hashable, Sendable {
    /// One per song or speaker, in order; empty without a sheet.
    public var names: [String] = []
    /// The place in `names` the next mark takes; past the last one, marks have no name.
    public var next = 0

    public init() {}

    public var nextName: String? { names.indices.contains(next) ? names[next] : nil }
}

/// What it remembers between pulses. No view reads it.
struct MultiviewRunSheetMemory {
    init() {}
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// The operator has written or pasted the sheet: one name per line. Empty takes it away. A
    /// correction goes on where the sheet was; another list begins at its first name.
    public func setRunSheet(_ text: String) {
        let names = RunSheet.names(text)
        writeRunSheet(names, next: RunSheet.place(of: runSheet.next, in: runSheet.names, now: names))
    }

    /// The next mark takes the name `steps` further on, or back. Past the last name marks have none.
    public func moveRunSheet(by steps: Int) {
        writeRunSheet(
            runSheet.names, next: min(max(0, runSheet.next + steps), runSheet.names.count))
    }

    private func writeRunSheet(_ names: [String], next: Int) {
        var sheet = MultiviewRunSheetState()
        sheet.names = names
        sheet.next = next
        guard sheet != runSheet else { return }
        runSheet = sheet
        guard !names.isEmpty else {
            host?.keepTakeValue(nil, .runSheet)
            return
        }
        let kept = RunSheet.Kept(names: names, next: next, at: clock.date())
        guard let data = try? JSONEncoder().encode(kept) else { return }
        host?.keepTakeValue(data, .runSheet)
    }

    /// The stage opens: the sheet pasted before is there, unless its show is over.
    func resumeRunSheet() {
        guard let data = host?.takeValue(.runSheet) else { return }
        guard let kept = try? JSONDecoder().decode(RunSheet.Kept.self, from: data),
            kept.isCurrent(at: clock.date())
        else {
            writeRunSheet([], next: 0)
            host?.keepTakeValue(nil, .runSheet)
            return
        }
        var sheet = MultiviewRunSheetState()
        sheet.names = kept.names
        sheet.next = min(max(0, kept.next), kept.names.count)
        if sheet != runSheet { runSheet = sheet }
    }

    /// The stage stopped. The sheet stays: closing Multiview does not end a show.
    func runSheetStopped() {}
}
