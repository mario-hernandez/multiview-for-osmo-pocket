import Foundation
import OpenCineCore
import OpenCineMulticam

// Between takes (block C): sound like the last take's while nothing records. A camera that stops
// answering or runs low meanwhile goes with the other warnings (`WaitWatch`, in
// `MultiviewCoordinator+Warnings`). It reads and never sends an order.

/// What is wrong between takes and belongs to no camera. What belongs to one goes with the other
/// warnings (`MultiviewTakeWarning`). Written only when it changes.
public struct MultiviewWaitingState: Hashable, Sendable {
    /// It sounds like the last take and no camera records. The phone and the wrist say it.
    public var soundsUnrecorded = false

    public init() {}
}

/// What the rules remember between pulses. No view reads it.
struct MultiviewWaitingMemory {
    var missed = MissedTake()

    init() {}
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// Compares, once a second, what the cameras hear with their last take. `warningsTick` comes
    /// first: whether a take runs is decided once, there.
    func waitingTick(_ pulse: MultiviewTakePulse) {
        // Off screen no camera is heard: what was known stays as it was.
        guard pulse.hearing else { return }
        waitingMemory.missed.observe(
            pulse.facts, waiting: !takeWarningsMemory.taking, at: pulse.at)
        showUnrecordedSound()
    }

    /// The operator has seen that nothing records: quiet until the sound goes down for a minute and
    /// comes back.
    public func acknowledgeUnrecordedSound() {
        waitingMemory.missed.acknowledge()
        showUnrecordedSound()
    }

    /// The stage stopped.
    func waitingStopped() {
        waitingMemory = MultiviewWaitingMemory()
        if waiting != MultiviewWaitingState() { waiting = MultiviewWaitingState() }
    }

    private func showUnrecordedSound() {
        let sounds = waitingMemory.missed.sounds
        if waiting.soundsUnrecorded != sounds { waiting.soundsUnrecorded = sounds }
    }
}
