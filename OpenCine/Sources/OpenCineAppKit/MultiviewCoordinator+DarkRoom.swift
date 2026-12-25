import Foundation
import OpenCineCore
import OpenCineMulticam

// The black veil for a dark room (block F). It covers the stage and nothing else: the cameras, the
// watch and the notices go on as before.

/// What the veil shows. Written only when it changes.
public struct MultiviewDarkRoomState: Hashable, Sendable {
    public struct Camera: Hashable, Sendable, Identifiable {
        public let id: MonitorEntryID
        public let letter: String
        /// Its own word; nil while it does not say.
        public let recording: Bool?
    }

    /// The veil is on. The screen stops drawing the backdrop meanwhile.
    public var isOn = false
    /// A red alarm has just taken it off: for a moment the stage takes no touches, because they
    /// were meant for the black.
    public var settles = false
    /// In the operator's order.
    public var cameras: [Camera] = []
    /// When the running take began; nil while no camera says that it records.
    public var since: Date?

    public init() {}

    /// Every camera says that it is not recording. Silence is not that.
    public var nothingRecords: Bool {
        !cameras.isEmpty && cameras.allSatisfy { $0.recording == false }
    }
}

/// What it remembers between pulses. No view reads it.
struct MultiviewDarkRoomMemory {
    init() {}
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// Holding DISP puts the veil on. False: DISP does only what a tap does.
    public var offersDarkRoom: Bool { !closing && !memberSlots.isEmpty }

    /// The operator has held DISP. Never over a red alarm: that one is read with the stage in sight.
    public func enterDarkRoom() {
        guard offersDarkRoom, !darkRoom.isOn, recordWatch.alerts.isEmpty else { return }
        var next = MultiviewDarkRoomState()
        next.isOn = true
        if let pulse = lastTakePulse { next.read(pulse) }
        darkRoom = next
    }

    /// The operator takes the veil off.
    public func leaveDarkRoom() {
        if darkRoom != MultiviewDarkRoomState() { darkRoom = MultiviewDarkRoomState() }
    }

    /// The stage takes touches again: the screen calls it, because a second of the stage may be long
    /// when a camera has been lost.
    public func settleDarkRoom() {
        if darkRoom.settles { darkRoom.settles = false }
    }

    /// After every other tool: a red alarm of this second takes the veil off at once.
    func darkRoomTick(_ pulse: MultiviewTakePulse) {
        guard darkRoom.isOn else {
            settleDarkRoom()
            return
        }
        guard recordWatch.alerts.isEmpty, !pulse.facts.isEmpty else {
            leaveDarkRoom()
            darkRoom.settles = true
            return
        }
        guard pulse.hearing else { return }
        var next = darkRoom
        next.read(pulse)
        if next != darkRoom { darkRoom = next }
    }

    /// The stage stopped.
    func darkRoomStopped() { leaveDarkRoom() }
}

extension MultiviewDarkRoomState {
    fileprivate mutating func read(_ pulse: MultiviewTakePulse) {
        cameras = pulse.facts.map { camera in
            Camera(
                id: camera.entry, letter: camera.letter,
                recording: camera.isStale(at: pulse.at) ? nil : camera.recording)
        }
        let rolls = cameras.contains { $0.recording == true }
        since = pulse.take.flatMap { rolls && $0.running ? $0.started : nil }
    }
}
