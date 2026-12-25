import Foundation
import OpenCineCore
import OpenPocketViewCore

/// One explicit record order on a tile's link, repeated only when that is safe. The order travels in
/// a UDP packet that can be lost, and until now a lost one cost the take on that camera.
///
/// - A Pocket 4 Pro answers a start about 590 ms later, so a repeat never leaves before 1.2 s. An
///   earlier one gets `DF` ("already recording") while the first is still being answered, which looks
///   like a refusal and is not (measured with four cameras: littledog-inds/stagecam, 21-dec-2026).
/// - A stop is repeated while the camera still reports the take: a Pocket 4 may accept a stop in the
///   first seconds of a take and keep recording.
/// - The shutter trigger (Pocket 3 and Action 6 TimeLapse) is never repeated.
@MainActor final class MultiviewRecordOrder {
    static let firstRepeat: Duration = .milliseconds(1200)
    static let laterRepeats: Duration = .seconds(2)
    static let stopRepeats = 3

    private let start: Bool
    private let frame: Duml.Frame
    private let clock: HostClock
    private let send: () -> UInt16?
    private let answer: (UInt16) -> [UInt8]?
    private let reported: () -> Bool?
    private var sent: [UInt16]
    private var lastSent: MonotonicInstant
    private(set) var repeats = 0

    /// - Parameters:
    ///   - first: the sequence of the order already sent.
    ///   - send: sends the same frame again; `nil` when it did not leave the phone.
    ///   - answer: the camera's reply payload to a sequence.
    ///   - reported: the camera's own newer take report, `nil` until one arrives after the order.
    init(
        start: Bool, frame: Duml.Frame, first: UInt16, clock: HostClock,
        send: @escaping () -> UInt16?, answer: @escaping (UInt16) -> [UInt8]?,
        reported: @escaping () -> Bool?
    ) {
        self.start = start
        self.frame = frame
        self.clock = clock
        self.send = send
        self.answer = answer
        self.reported = reported
        sent = [first]
        lastSent = clock.now()
    }

    /// Reads the replies and repeats the order if it is due: true accepted, false refused, `nil`
    /// nothing conclusive yet. Called on each poll of the confirmation window.
    func poll() -> Bool? {
        let answers = sent.map(answer)
        if answers.contains([0]) {
            if !start { repeatIfDue() }
            return true
        }
        for (index, payload) in answers.enumerated() {
            guard let payload else { continue }
            // A repeat answered `DF`, or a repeated stop on a stopped camera, says the first
            // order arrived. The camera's own report decides.
            if index > 0, !start || payload.first == 0xDF { continue }
            return false
        }
        repeatIfDue()
        return nil
    }

    private func repeatIfDue() {
        guard frame.cmdSet == 2, frame.cmdId == 2, reported() != start,
            repeats < (start ? 1 : Self.stopRepeats),
            clock.now() - lastSent >= (repeats == 0 ? Self.firstRepeat : Self.laterRepeats)
        else { return }
        repeats += 1
        lastSent = clock.now()
        if let seq = send() { sent.append(seq) }
    }
}
