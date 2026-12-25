import Foundation
import OpenCineCore

/// What the take that has just ended took from each camera's card, by the free space the cameras
/// report. It says the take has a place on the card, not that its clip can be opened.
public struct CardReceipt: Hashable, Sendable {
    public struct Line: Hashable, Sendable {
        public let entry: MonitorEntryID
        /// The letter on its tile now.
        public let letter: String
        public let name: String
        /// Nil when its free space could not be followed: never a zero.
        public let bytes: UInt64?
        /// Far less, for the time it recorded, than a camera set the same way.
        public let short: Bool

        public init(
            entry: MonitorEntryID, letter: String, name: String, bytes: UInt64?, short: Bool = false
        ) {
            self.entry = entry
            self.letter = letter
            self.name = name
            self.bytes = bytes
            self.short = short
        }
    }

    public let take: Int
    /// In the order of their letters.
    public let lines: [Line]

    public init(take: Int, lines: [Line]) {
        self.take = take
        self.lines = lines
    }

    public var isShort: Bool { lines.contains(where: \.short) }
}

/// Follows every camera's free space through a take and answers once it has settled. During a take
/// it says nothing: how often a camera updates that number while it records has not been seen.
public struct CardWitness: Sendable {
    /// The last megabytes are counted a moment after the stop.
    static let settles: TimeInterval = 5
    /// And the number has to stay still this long, up to `latest` after the stop.
    static let still: TimeInterval = 2
    static let latest: TimeInterval = 12
    /// A camera that went quiet while it recorded holds the others' receipt this long.
    static let patience: TimeInterval = 30
    /// A shorter clip says little about how a camera fills its card.
    static let shortest: TimeInterval = 30
    /// Below this share of the best of the others, a camera is short.
    static let share = 0.5
    /// No camera writes this fast, in bytes per second: a larger fall is another card, or the
    /// change from the built-in memory to the card.
    static let fastest = 300_000_000.0
    /// What the number may jump at once without meaning that.
    static let jump = 2_000_000_000.0

    /// Only cameras set the same way can be measured against each other.
    private struct Format: Hashable {
        let model: String
        let mode: TakeFacts.Mode
        let resolution: String
        let fps: Int
        let color: String

        init?(_ facts: TakeFacts) {
            guard let model = facts.model, let mode = facts.mode, let resolution = facts.resolution,
                let fps = facts.fps, let color = facts.color
            else { return nil }
            self.model = model
            self.mode = mode
            self.resolution = resolution
            self.fps = fps
            self.color = color
        }
    }

    private struct Idle {
        let free: UInt64
        let at: Date
        /// When it was seen to stop; nil if it has not recorded while anybody looked.
        let since: Date?
    }

    /// One camera in the take.
    private struct Ledger {
        var letter: String
        let name: String
        /// Its free space before the take; nil when nobody saw it.
        let before: UInt64?
        var free: UInt64?
        var changedAt: Date
        /// The number only moved as a recording moves it.
        var sound = true
        var format: Format?
        var mixed = false
        var rolled: TimeInterval = 0
        /// The last second it was heard recording; nil once it stops.
        var rollingAt: Date?
        var stoppedAt: Date?
        var heardAt: Date

        /// It was heard, idle, for as long as its number may need: from here on it is final.
        var closed: Bool {
            stoppedAt.map { heardAt.timeIntervalSince($0) >= CardWitness.latest } ?? false
        }

        /// What it took from the card, once settled.
        var taken: UInt64? {
            guard sound, let before, let free, before >= free, let stoppedAt,
                heardAt.timeIntervalSince(stoppedAt) >= CardWitness.settles
            else { return nil }
            return before - free
        }

        /// Bytes per recorded second; nil when it cannot be compared.
        var pace: Double? {
            guard let taken, !mixed, format != nil, rolled >= CardWitness.shortest else { return nil }
            return Double(taken) / rolled
        }
    }

    private var idle: [MonitorEntryID: Idle] = [:]
    private var ledgers: [MonitorEntryID: Ledger] = [:]
    private var take: Int?
    /// A take was running the last time.
    private var open = false
    private var told: CardReceipt?
    private var lookedAt: Date?
    /// When it last began to look, or looked again.
    private var backAt = Date.distantPast

    public init() {}

    /// Once a second while the cameras are heard. `take` is the number of the running take, nil
    /// while none runs. It answers once for each take, and again if a camera of it records more.
    public mutating func observe(_ facts: [TakeFacts], take running: Int?, at now: Date) -> CardReceipt? {
        if lookedAt.map({ now.timeIntervalSince($0) >= TakeFacts.staleAfter }) ?? true { backAt = now }
        lookedAt = now
        if let running, !open || running != take {
            ledgers = [:]
            told = nil
            take = running
        }
        open = running != nil
        let present = Set(facts.map(\.entry))
        idle = idle.filter { present.contains($0.key) }
        for fact in facts where !fact.isStale(at: now) { follow(fact, present, at: now) }
        guard let receipt = settled(at: now), receipt != told else { return nil }
        told = receipt
        return receipt
    }

    private mutating func follow(_ fact: TakeFacts, _ present: Set<MonitorEntryID>, at now: Date) {
        guard let recording = fact.recording else { return }
        if ledgers[fact.entry] == nil {
            // Removed and added again, it is the same camera.
            let gone = ledgers.filter { $0.value.name == fact.name && !present.contains($0.key) }
            if gone.count == 1, let old = gone.first {
                ledgers[old.key] = nil
                ledgers[fact.entry] = old.value
            }
        }
        if recording, open, ledgers[fact.entry] == nil {
            ledgers[fact.entry] = Self.opened(fact, idle[fact.entry], at: now)
        }
        if var ledger = ledgers[fact.entry] {
            if let last = ledger.rollingAt { ledger.rolled += now.timeIntervalSince(last) }
            if recording {
                // Idle until it was last heard: only from there on may its card have filled.
                if ledger.stoppedAt != nil {
                    ledger.changedAt = max(ledger.changedAt, ledger.heardAt)
                }
                ledger.rollingAt = now
                ledger.stoppedAt = nil
                if let format = Format(fact) {
                    if let known = ledger.format, known != format { ledger.mixed = true }
                    ledger.format = format
                }
            } else if ledger.rollingAt != nil {
                ledger.rollingAt = nil
                ledger.stoppedAt = now
            }
            // Another card, put in during the break, is not what the take weighed.
            if !ledger.closed {
                ledger.letter = fact.letter
                if let free = fact.freeBytes { Self.count(free, in: &ledger, at: now) }
            }
            ledger.heardAt = now
            ledgers[fact.entry] = ledger
        }
        guard !recording else { return }
        idle[fact.entry] = fact.freeBytes.map {
            Idle(
                free: $0, at: now,
                since: ledgers[fact.entry]?.stoppedAt ?? idle[fact.entry]?.since)
        }
    }

    private static func opened(_ fact: TakeFacts, _ idle: Idle?, at now: Date) -> Ledger {
        var before: UInt64?
        // The card must have been read just before, and settled since the last clip.
        if let idle, now.timeIntervalSince(idle.at) < TakeFacts.staleAfter,
            idle.since.map({ idle.at.timeIntervalSince($0) >= settles }) ?? true
        {
            before = idle.free
        }
        return Ledger(
            letter: fact.letter, name: fact.name, before: before, free: before ?? fact.freeBytes,
            changedAt: idle?.at ?? now, heardAt: now)
    }

    private static func count(_ free: UInt64, in ledger: inout Ledger, at now: Date) {
        guard let last = ledger.free, last != free else {
            ledger.free = free
            return
        }
        // Once stopped, only what was still to be counted comes.
        let writing = (ledger.stoppedAt ?? now).timeIntervalSince(ledger.changedAt)
        let allowed = free > last ? jump : jump + fastest * max(0, writing)
        if Double(free > last ? free - last : last - free) > allowed { ledger.sound = false }
        ledger.free = free
        ledger.changedAt = now
    }

    /// The receipt, once every camera of the take has stopped and its number stays still. A camera
    /// that went quiet while it recorded is waited for a while, and then said not to be known.
    private func settled(at now: Date) -> CardReceipt? {
        guard let take, ledgers.values.contains(where: { $0.stoppedAt != nil }) else { return nil }
        for ledger in ledgers.values {
            if let stopped = ledger.stoppedAt {
                let since = now.timeIntervalSince(stopped)
                guard since >= Self.settles,
                    since >= Self.latest || now.timeIntervalSince(ledger.changedAt) >= Self.still
                else { return nil }
            } else if now.timeIntervalSince(max(ledger.heardAt, backAt)) < Self.patience {
                return nil
            }
        }
        let lines = ledgers.map { entry, ledger -> CardReceipt.Line in
            let short = isShort(entry, ledger)
            // A number that never moved says nothing, unless the others' did.
            let bytes = ledger.taken.flatMap { $0 > 0 || short ? $0 : nil }
            return CardReceipt.Line(
                entry: entry, letter: ledger.letter, name: ledger.name, bytes: bytes, short: short)
        }
        guard lines.contains(where: { $0.bytes != nil }) else { return nil }
        return CardReceipt(
            take: take, lines: lines.sorted { ($0.letter, $0.name) < ($1.letter, $1.name) })
    }

    private func isShort(_ entry: MonitorEntryID, _ ledger: Ledger) -> Bool {
        guard let pace = ledger.pace else { return false }
        let others = ledgers.filter { $0.key != entry && $0.value.format == ledger.format }
        guard let best = others.values.compactMap(\.pace).max(), best > 0 else { return false }
        return pace < best * Self.share
    }
}
