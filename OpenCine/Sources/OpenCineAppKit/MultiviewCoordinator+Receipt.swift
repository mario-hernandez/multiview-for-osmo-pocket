import Foundation
import OpenCineCore
import OpenCineMulticam

// What each camera has saved of the take that has just ended (block D). It reads and never sends an
// order. The rule is `CardWitness`'s; the figures also go to the report, for the copy on the Mac.

/// What one take left on the cards, in the operator's words.
public struct MultiviewTakeSaved: Hashable, Sendable {
    public let take: Int
    public let text: String
}

/// What the screen shows of it. Written only when it changes.
public struct MultiviewReceiptState: Hashable, Sendable {
    /// The last take, saved as expected: it leaves by itself.
    public var saved: MultiviewTakeSaved?
    /// A take of which some camera saved far less than the others: it stays until it is touched. The
    /// screen keeps it out of a running take.
    public var short: MultiviewTakeSaved?

    public init() {}
}

/// What the rule remembers between pulses. No view reads it.
struct MultiviewReceiptMemory {
    var witness = CardWitness()
    var leavesAt = Date.distantPast

    init() {}
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// How long the good receipt can be read.
    private static var receiptStays: TimeInterval { 8 }

    /// After the report: this second is already in it.
    func receiptTick(_ pulse: MultiviewTakePulse) {
        // The numbers of a camera nobody hears are old.
        guard pulse.hearing else { return }
        if receipt.saved != nil, anyRecording || pulse.at >= receiptMemory.leavesAt {
            receipt.saved = nil
        }
        guard
            let done = receiptMemory.witness.observe(
                pulse.facts, take: shootLogMemory.log.runningTake, at: pulse.at)
        else { return }
        for line in done.lines {
            shootLogMemory.log.saved(
                line.bytes, letter: line.letter, name: line.name, take: done.take)
        }
        publishShootLog()
        var next = receipt
        let told = MultiviewTakeSaved(take: done.take, text: MultiviewReceiptCopy.text(done))
        if done.isShort {
            next.short = told
            next.saved = nil
        } else {
            next.saved = told
            // The same take, settled again: what it said before no longer holds.
            if next.short?.take == done.take { next.short = nil }
            receiptMemory.leavesAt = pulse.at.addingTimeInterval(Self.receiptStays)
        }
        if next != receipt { receipt = next }
    }

    /// The operator has read that a camera saved too little.
    public func dismissReceipt() {
        if receipt.short != nil { receipt.short = nil }
    }

    /// The stage stopped.
    func receiptStopped() {
        receiptMemory = MultiviewReceiptMemory()
        if receipt != MultiviewReceiptState() { receipt = MultiviewReceiptState() }
    }
}

enum MultiviewReceiptCopy {
    static func text(_ receipt: CardReceipt) -> String {
        let list = receipt.lines.map { line in
            "\(line.letter) \(line.bytes.map(ShootReport.size) ?? localized("not known"))"
        }.joined(separator: " · ")
        guard receipt.isShort else { return localized("Saved: \(list)") }
        let letters = MultiviewReadinessCopy.list(receipt.lines.filter(\.short).map(\.letter))
        return localized(
            "Take \(String(receipt.take)): far less saved on \(letters) (\(list)). Look at it before you pack up")
    }
}
