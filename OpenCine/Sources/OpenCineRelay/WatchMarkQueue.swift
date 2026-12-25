import Foundation

/// The wrist's marks on their way to the phone. A tap is kept, with its moment, until the phone's
/// state answers it: a slow or broken link delays a mark, and never moves, repeats or loses it.
/// It only decides what to send and when; it knows nothing of the link or of the cameras.
public struct WatchMarkQueue: Equatable, Sendable {
    public enum Answer: Equatable, Sendable {
        /// The phone has it: its place in the take.
        case noted(Int)
        /// There was no take to mark.
        case refused
        /// The phone never answered, or closed its Multiview first.
        case lost
    }

    private struct Tap: Equatable, Sendable {
        let id: UUID
        let at: ContinuousClock.Instant
    }

    /// A finger that bounces is one tap.
    static let bounce: Duration = .milliseconds(600)
    /// Without an answer for this long, the same mark goes out again.
    static let retryAfter: Duration = .seconds(3)
    /// As long as a shoot waits for its next take (`ShootLog.newShootAfter`): the phone puts a late
    /// mark in its place, and a wrist may be out of its reach for much of a long take.
    static let keptFor: Duration = .seconds(4 * 3600)

    private var taps: [Tap] = []
    private var lastTap: ContinuousClock.Instant?
    private var sentAt: ContinuousClock.Instant?

    public init() {}

    /// Some mark has no answer yet.
    public var isWaiting: Bool { !taps.isEmpty }

    /// False when it was only the last tap's bounce.
    public mutating func tap(at now: ContinuousClock.Instant, id: UUID = UUID()) -> Bool {
        if let lastTap, now - lastTap < Self.bounce { return false }
        lastTap = now
        taps.append(Tap(id: id, at: now))
        return true
    }

    /// The mark to send now, if any: one at a time and in order, the oldest again while nobody
    /// answers it. Call it only with the phone in reach.
    public mutating func next(at now: ContinuousClock.Instant) -> WatchMark? {
        guard let tap = taps.first else { return nil }
        if let sentAt, now - sentAt < Self.retryAfter { return nil }
        sentAt = now
        return WatchMark(id: tap.id, elapsed: Self.seconds(now - tap.at))
    }

    /// Looks for the oldest mark's answer in the phone's state. Call it on every state and once a
    /// second, until it has nothing more to say.
    public mutating func read(_ group: WatchGroup?, at now: ContinuousClock.Instant) -> Answer? {
        guard let tap = taps.first else { return nil }
        if let mark = group?.lastMark, mark.id == tap.id {
            taps.removeFirst()
            sentAt = nil
            return mark.number.map(Answer.noted) ?? .refused
        }
        if group == nil {
            taps = []
        } else if now - tap.at > Self.keptFor {
            taps.removeFirst()
        } else {
            return nil
        }
        sentAt = nil
        return .lost
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}
