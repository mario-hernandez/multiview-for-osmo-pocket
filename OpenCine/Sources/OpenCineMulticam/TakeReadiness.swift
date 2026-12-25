import Foundation
import OpenCineCore

/// Whether the cameras on the stage can start one take together: it compares what each says of
/// itself (`TakeFacts`). It only reads. It never sends, fixes or blocks anything: the operator may
/// always record anyway.
///
/// Red is what the edit cannot repair and amber what it can. What a camera has not said is
/// `unknown`: a missing value is never ready.
public struct TakeReadiness: Hashable, Sendable {
    public enum Severity: Int, Hashable, Sendable, Comparable, CaseIterable {
        /// Worth knowing. It holds nothing back.
        case info
        /// A camera has not said it: not ready, and not its fault.
        case unknown
        case amber
        case red

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// What is looked at, the most serious first.
    public enum Cause: Hashable, Sendable, CaseIterable {
        case answer, playback, mode, frameRate, orientation, color, card
        case resolution, balance, exposure, iso
        /// The ceilings of ISOs that move by themselves.
        case isoCeiling
        case shutter
        /// A shutter that does not go with the mains' light.
        case flicker
        case battery, sound, lens
    }

    public enum Value: Hashable, Sendable {
        case mode(TakeFacts.Mode)
        case framesPerSecond(Int)
        case vertical(Bool)
        /// As the camera's own app prints it: a color, a size, a lens.
        case name(String)
        case balance(TakeFacts.Balance)
        case exposure(TakeFacts.Exposure)
        case iso(Int)
        case shutter(Int)
    }

    /// The cameras that say the same.
    public struct Group: Hashable, Sendable {
        public var entries: [MonitorEntryID]
        public let value: Value

        public init(entries: [MonitorEntryID], value: Value) {
            self.entries = entries
            self.value = value
        }
    }

    /// What the words of a finding need besides its cause.
    public enum Hint: Hashable, Sendable {
        /// The battery is not low, but it does not last the take.
        case tooShort
        /// N of the 1/N shutter that goes with the mains' light.
        case shutter(Int)
        /// The ISO ceiling the operator chose for every camera, and all of them have.
        case ceiling(Int)
    }

    public struct Finding: Hashable, Sendable {
        public let cause: Cause
        public let severity: Severity
        /// The cameras to look at, in the operator's order.
        public let entries: [MonitorEntryID]
        /// Who says what, the cameras to look at first; empty where there is nothing to compare.
        public let groups: [Group]
        public let hint: Hint?

        public init(
            cause: Cause, severity: Severity, entries: [MonitorEntryID], groups: [Group] = [],
            hint: Hint? = nil
        ) {
            self.cause = cause
            self.severity = severity
            self.entries = entries
            self.groups = groups
            self.hint = hint
        }
    }

    public struct Camera: Hashable, Sendable {
        public let entry: MonitorEntryID
        public let letter: String
    }

    /// Below this charge, and not charging, a battery is worth a look.
    public static let lowBattery = 30
    /// N of the 1/N shutters that let in the same light in every frame under lamps on 50 Hz mains,
    /// which pulse a hundred times a second. Screens and LED lights keep a pace of their own.
    public static let steadyShutters: Set<Int> = [25, 33, 50, 100]

    /// The cameras compared, in the operator's order.
    public let cameras: [Camera]
    public let plannedMinutes: Int
    /// The worst first; within a severity, in the order of `Cause`.
    public let findings: [Finding]

    /// Every value that is judged is known, and good.
    public var isReady: Bool { !cameras.isEmpty && !findings.contains { $0.severity > .info } }

    /// The worst thing said of one camera about `cause`; nil when there is nothing to say.
    public func severity(of entry: MonitorEntryID, _ cause: Cause) -> Severity? {
        findings.filter { $0.cause == cause && $0.entries.contains(entry) }.map(\.severity).max()
    }

    /// - Parameters:
    ///   - facts: the cameras in the operator's order.
    ///   - plannedMinutes: how long the take is meant to last.
    ///   - listening, pace: what earlier seconds proved about sound and cards.
    ///   - battery: seconds of battery of the cameras for which `TakeHours` knows them.
    ///   - chosenCeiling: the ISO ceiling the operator chose for every camera. Once all of them have
    ///     it, their automatic exposure is what he wants, and holds nothing back.
    public init(
        _ facts: [TakeFacts], at now: Date, plannedMinutes: Int, listening: Listening = Listening(),
        pace: CardPace = CardPace(), battery: [MonitorEntryID: TimeInterval] = [:],
        chosenCeiling: Int? = nil
    ) {
        self.plannedMinutes = plannedMinutes
        cameras = facts.map { Camera(entry: $0.entry, letter: $0.letter) }
        var found: [Finding] = []

        func add(
            _ cause: Cause, _ severity: Severity, _ cameras: [TakeFacts], hint: Hint? = nil
        ) {
            guard !cameras.isEmpty else { return }
            found.append(
                Finding(cause: cause, severity: severity, entries: cameras.map(\.entry), hint: hint))
        }
        /// Cameras that should say the same. `automatic` is the value that is amber even when they
        /// all share it: the camera then changes it by itself during the take.
        func compare(
            _ cause: Cause, _ severity: Severity, _ cameras: [TakeFacts], automatic: Value? = nil,
            hint: Hint? = nil, _ value: (TakeFacts) -> Value?
        ) {
            if severity > .info { add(cause, .unknown, cameras.filter { value($0) == nil }) }
            let groups = Self.groups(cameras.compactMap { camera in
                value(camera).map { (camera.entry, $0) }
            })
            if let automatic, let alone = groups.first(where: { $0.value == automatic }) {
                found.append(
                    Finding(
                        cause: cause, severity: severity, entries: alone.entries,
                        groups: [alone] + groups.filter { $0.value != automatic }, hint: hint))
                return
            }
            guard groups.count > 1 else { return }
            let odd = Self.odd(groups)
            let entries = cameras.map(\.entry).filter { entry in
                odd.contains { $0.entries.contains(entry) }
            }
            found.append(
                Finding(
                    cause: cause, severity: severity, entries: entries,
                    groups: odd + groups.filter { !odd.contains($0) }))
        }

        // A camera that is quiet says nothing about now: it is named once, and left out of the rest.
        let answering = facts.filter { !$0.isStale(at: now) }
        add(.answer, .red, facts.filter { $0.isStale(at: now) })
        add(.playback, .red, answering.filter { $0.playingBack == true })
        for mode in TakeFacts.Mode.allCases where mode != .video {
            let cameras = answering.filter { $0.mode == mode }.map(\.entry)
            guard !cameras.isEmpty else { continue }
            found.append(
                Finding(
                    cause: .mode, severity: .red, entries: cameras,
                    groups: [Group(entries: cameras, value: .mode(mode))]))
        }
        add(.mode, .unknown, answering.filter { $0.mode == nil })

        // A camera in another mode has another format too: saying it once is enough.
        let filming = answering.filter { $0.mode == nil || $0.mode == .video }
        compare(.frameRate, .red, filming) { $0.fps.map(Value.framesPerSecond) }
        compare(.orientation, .red, answering) { $0.vertical.map(Value.vertical) }
        compare(.color, .red, filming) { $0.color.map(Value.name) }
        let seconds = answering.map { ($0, $0.cardSeconds ?? pace.seconds(for: $0)) }
        add(.card, .red, seconds.filter { $0.1.map { $0 < plannedMinutes * 60 } ?? false }.map(\.0))
        add(.card, .unknown, seconds.filter { $0.1 == nil }.map(\.0))

        compare(.resolution, .amber, filming) { $0.resolution.map(Value.name) }
        compare(.balance, .amber, answering, automatic: .balance(.auto)) {
            $0.balance.map(Value.balance)
        }
        let wanted: Int? = chosenCeiling.flatMap { ceiling in
            answering.allSatisfy { $0.exposure == .auto && $0.isoCeiling == ceiling } ? ceiling : nil
        }
        compare(
            .exposure, wanted == nil ? .amber : .info, answering, automatic: .exposure(.auto),
            hint: wanted.map(Hint.ceiling)
        ) {
            $0.exposure.map(Value.exposure)
        }
        // With automatic exposure the camera moves its ISO and its shutter: the exposure already
        // says so.
        let manual = answering.filter { $0.exposure == .manual }
        compare(.iso, .amber, manual) { $0.iso.map(Value.iso) }
        // A camera says its ceiling only when it is asked: one that has not is no news.
        compare(.isoCeiling, .amber, answering.filter { $0.isoCeiling != nil }) {
            $0.isoCeiling.map(Value.iso)
        }
        compare(.shutter, .amber, manual) { $0.shutter.map(Value.shutter) }
        // Also when they all have the same one.
        let unsteady = filming.filter { camera in
            camera.exposure == .manual
                && camera.shutter.map { !Self.steadyShutters.contains($0) } ?? false
        }
        for steady in [50, 100] {
            // Up to 30 frames a second, 1/50; faster ones have no time for it.
            let cameras = unsteady.filter { ($0.fps ?? 60) <= 30 ? steady == 50 : steady == 100 }
            guard !cameras.isEmpty else { continue }
            found.append(
                Finding(
                    cause: .flicker, severity: .amber, entries: cameras.map(\.entry),
                    groups: Self.groups(
                        cameras.compactMap { camera in
                            camera.shutter.map { (camera.entry, Value.shutter($0)) }
                        }), hint: .shutter(steady)))
        }
        let tooShort = answering.filter { camera in
            camera.charging != true
                && battery[camera.entry].map { $0 < TimeInterval(plannedMinutes * 60) } ?? false
        }
        add(.battery, .amber, tooShort, hint: .tooShort)
        add(
            .battery, .amber,
            answering.filter {
                ($0.batteryPercent ?? 100) < Self.lowBattery && $0.charging != true
                    && !tooShort.contains($0)
            })
        add(.battery, .unknown, answering.filter { $0.batteryPercent == nil })
        add(.sound, .amber, answering.filter { listening.state($0.entry) == .silent })
        add(.sound, .unknown, answering.filter { listening.state($0.entry) == .unknown })
        compare(.lens, .info, answering) { $0.lens.map(Value.name) }

        findings = Severity.allCases.reversed().flatMap { severity in
            found.filter { $0.severity == severity }
        }
    }

    private static func groups(_ values: [(MonitorEntryID, Value)]) -> [Group] {
        var groups: [Group] = []
        for (entry, value) in values {
            if let index = groups.firstIndex(where: { $0.value == value }) {
                groups[index].entries.append(entry)
            } else {
                groups.append(Group(entries: [entry], value: value))
            }
        }
        return groups
    }

    /// The groups out of step with the value most cameras share. All of them when none is shared
    /// by more cameras than any other: nobody can say which one is right.
    private static func odd(_ groups: [Group]) -> [Group] {
        let largest = groups.map(\.entries.count).max() ?? 0
        let usual = groups.filter { $0.entries.count == largest }
        guard largest > 1, usual.count == 1 else { return groups }
        return groups.filter { $0 != usual[0] }
    }
}

extension TakeReadiness {
    /// Which cameras hear the room. A flat meter proves nothing by itself: the reader also gives
    /// the floor for a message it does not understand, and an empty room is silent on all of them.
    /// So a camera is silent only when it was heard before and misses a voice another one hears.
    public struct Listening: Hashable, Sendable {
        public enum State: Hashable, Sendable {
            case heard, silent
            /// Never heard: broken, muted, or nobody has spoken yet.
            case unknown
        }

        /// In dBFS. Above it the microphone is alive.
        static let alive = -55.0
        /// Somebody is talking.
        static let voice = -40.0
        /// Seconds of voice a camera may miss.
        static let patience = 10
        /// Seconds without any level after which having been heard proves nothing about now: a
        /// camera that dropped may come back without its sound report.
        static let remembers = 6

        private var heard: Set<MonitorEntryID> = []
        private var missed: [MonitorEntryID: Int] = [:]
        private var unsaid: [MonitorEntryID: Int] = [:]

        public init() {}

        /// Once a second.
        public mutating func observe(_ facts: [TakeFacts], at now: Date) {
            let present = Set(facts.map(\.entry))
            heard.formIntersection(present)
            missed = missed.filter { present.contains($0.key) }
            unsaid = unsaid.filter { present.contains($0.key) }
            let answering = facts.filter { !$0.isStale(at: now) }
            for fact in answering {
                let seconds = fact.audioPeak == nil ? unsaid[fact.entry, default: 0] + 1 : 0
                unsaid[fact.entry] = seconds
                guard seconds >= Self.remembers else { continue }
                heard.remove(fact.entry)
                missed[fact.entry] = nil
            }
            let peaks = answering.compactMap { fact in
                fact.audioPeak.map { (entry: fact.entry, peak: $0) }
            }
            for (entry, peak) in peaks {
                if peak > Self.alive {
                    heard.insert(entry)
                    missed[entry] = nil
                } else if heard.contains(entry),
                    peaks.contains(where: { $0.entry != entry && $0.peak > Self.voice })
                {
                    missed[entry, default: 0] += 1
                }
            }
        }

        public func state(_ entry: MonitorEntryID) -> State {
            guard heard.contains(entry) else { return .unknown }
            return missed[entry, default: 0] >= Self.patience ? .silent : .heard
        }
    }

    /// How fast each camera filled its card in its last take. At rest a camera may count no
    /// minutes at all; its free space over this pace is a calculation, and is shown as one.
    public struct CardPace: Hashable, Sendable {
        private struct Format: Hashable, Sendable {
            let resolution: String?
            let fps: Int?
            let color: String?

            init(_ facts: TakeFacts) {
                resolution = facts.resolution
                fps = facts.fps
                color = facts.color
            }
        }
        private struct Take: Hashable, Sendable {
            let free: UInt64
            let since: Date
            var until: Date?
            let format: Format
        }
        private struct Pace: Hashable, Sendable {
            let bytesPerSecond: Double
            let format: Format
        }

        /// A shorter take says little about a long one.
        static let shortest: TimeInterval = 30
        /// The last megabytes are counted a moment after the stop.
        static let settles: TimeInterval = 5
        /// The next take may weigh more than the last.
        static let margin = 1.1

        private var takes: [MonitorEntryID: Take] = [:]
        private var paces: [MonitorEntryID: Pace] = [:]

        public init() {}

        /// Once a second.
        public mutating func observe(_ facts: [TakeFacts], at now: Date) {
            for fact in facts where !fact.isStale(at: now) {
                guard let free = fact.freeBytes, let recording = fact.recording else { continue }
                let format = Format(fact)
                if recording {
                    let take = takes[fact.entry]
                    if take == nil || take?.until != nil || take?.format != format {
                        takes[fact.entry] = Take(free: free, since: now, format: format)
                    }
                } else if takes[fact.entry]?.until == nil {
                    takes[fact.entry]?.until = now
                }
                guard let take = takes[fact.entry] else { continue }
                let rolled = (take.until ?? now).timeIntervalSince(take.since)
                if rolled >= Self.shortest, take.free > free {
                    paces[fact.entry] = Pace(
                        bytesPerSecond: Double(take.free - free) / rolled, format: take.format)
                }
                if let until = take.until, now.timeIntervalSince(until) >= Self.settles {
                    takes[fact.entry] = nil
                }
            }
        }

        /// Seconds left on the card at that pace; nil until this camera made a take in this format.
        public func seconds(for facts: TakeFacts) -> Int? {
            guard let free = facts.freeBytes, let pace = paces[facts.entry],
                pace.format == Format(facts), pace.bytesPerSecond > 0
            else { return nil }
            return Int(Double(free) / (pace.bytesPerSecond * Self.margin))
        }
    }
}
