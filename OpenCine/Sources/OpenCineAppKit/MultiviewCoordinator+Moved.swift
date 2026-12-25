import Foundation
import OpenCineCore
import OpenCineMulticam

// A camera that was still and that something moved (block C). On trial: it is written in the report
// and seen on its tile, and nothing vibrates. It reads and never sends an order.

/// Written only when it changes.
public struct MultiviewMovedState: Hashable, Sendable {
    /// In the operator's order. The report writes each one when it appears here.
    public var entries: [MonitorEntryID] = []
    /// Those of `entries` whose zoom changed, and not where they point.
    public var zoomed: Set<MonitorEntryID> = []

    public init() {}
}

/// What the rule remembers between pulses. No view reads it.
struct MultiviewMovedMemory {
    var watch = MovedWatch()

    init() {}
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// Follows, once a second, where the recording cameras point.
    func movedTick(_ pulse: MultiviewTakePulse) {
        // Off screen no camera is heard: what was known stays as it was.
        guard pulse.hearing else { return }
        movedMemory.watch.observe(pulse.facts, at: pulse.at)
        var next = MultiviewMovedState()
        for camera in movedMemory.watch.moved {
            next.entries.append(camera.entry)
            if camera.change == .zoom { next.zoomed.insert(camera.entry) }
        }
        if next != moved { moved = next }
    }

    /// What `slot`'s tile says of it, while it has nothing else to say; nil for nothing.
    func movedNote(slot: Int) -> String? {
        let entry = members[slot].entryID
        guard moved.entries.contains(entry) else { return nil }
        return moved.zoomed.contains(entry)
            ? localized("Its zoom has changed: check the shot")
            : localized("It has moved: check the shot")
    }

    /// The stage stopped.
    func movedStopped() {
        movedMemory = MultiviewMovedMemory()
        if moved != MultiviewMovedState() { moved = MultiviewMovedState() }
    }
}
