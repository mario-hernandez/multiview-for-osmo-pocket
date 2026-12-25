import Foundation
import OpenCineCore

/// "It sounds and you are not recording": after a take, with no camera recording, the cameras hear
/// for a while something as loud as in that take. It only reads their levels, and starts nothing.
///
/// Each camera is compared with itself, never with a fixed level: what the meter's figures mean is
/// not settled. One whose takes sound like its own quiet room cannot tell them apart, and does not
/// count. It speaks once, and again only after the sound has been down for a minute.
public struct MissedTake: Hashable, Sendable {
    /// How long it must sound, on two cameras at once, or on the only one there is.
    public static let saysAfter: TimeInterval = 20
    /// The same when the sound never went down since the stop: applause and goodbyes follow every
    /// take, and whoever pressed Stop was hearing them.
    public static let saysUnbroken: TimeInterval = 60
    /// Down for this long, it may speak again: a break's chatter must not use up the only warning.
    public static let armsAfter: TimeInterval = 60

    // In dB. The Pocket's meter has 15 marks from -60 to 0, some 4 dB apart.

    /// As loud as the take: no more than this under its usual level.
    static let near = 6.0
    /// How far a take must stand over the quietest the same camera has heard.
    static let apart = 8.0

    /// A shorter take teaches nothing, and the one before it still counts.
    static let learnsFrom = 20
    /// Of quiet, for the sound to be down since the stop.
    static let breaksAfter: TimeInterval = 10
    /// Less sound than this is a slammed door; less quiet than this, a pause for breath.
    static let blip: TimeInterval = 5
    /// Seconds kept to tell a room's quiet, and of them, the ones that say how loud it is now.
    static let kept = 20
    static let current = 5

    private struct Ear: Hashable, Sendable {
        var levels: AudioLevels?
        var movedAt: Date?
        /// The latest peaks, one a second.
        var recent: [Double] = []
        /// The quietest it has been for `kept` seconds on this stage.
        var quietest: Double?
        /// Of the running take: how many seconds at each whole dB.
        var take: [Int: Int] = [:]
        /// The usual level of the last take worth the name.
        var usual: Double?
        var soundsFor: TimeInterval = 0
        var quietFor: TimeInterval = 0
        /// Its last word, kept while it does not answer.
        var recording = false

        /// Whatever it hears now is unknown.
        mutating func forget() {
            levels = nil
            movedAt = nil
            recent = []
            soundsFor = 0
            quietFor = 0
        }
    }

    private var ears: [MonitorEntryID: Ear] = [:]
    private var waiting = false
    private var lastAt: Date?
    /// How long the stage has been quiet, by the cameras that can tell.
    private var downFor: TimeInterval = 0
    /// The sound has been down since the stop.
    private var broken = false
    private var said = false
    /// It sounds like the last take and no camera records.
    public private(set) var sounds = false

    public init() {}

    /// Read it also during a take: that is when it learns how the take sounds.
    /// - Parameter waiting: no camera records, and none should.
    public mutating func observe(_ facts: [TakeFacts], waiting: Bool, at now: Date) {
        let gap = lastAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        // A pause of the app is not time heard.
        let step = min(gap, 2)
        lastAt = now
        let present = Set(facts.map(\.entry))
        ears = ears.filter { present.contains($0.key) }
        if gap > Self.blip { for entry in Array(ears.keys) { ears[entry]?.forget() } }
        if waiting != self.waiting { turn(waiting) }

        /// Cameras that can tell a take from the quiet, now.
        var judges: [Ear] = []
        /// One that went quiet while it recorded the last take may be recording still.
        var unsure = false
        for camera in facts {
            var ear = ears[camera.entry] ?? Ear()
            if listen(camera, with: &ear, step: step, at: now) { judges.append(ear) }
            if ear.recording, camera.isStale(at: now) { unsure = true }
            ears[camera.entry] = ear
        }
        guard waiting else { return }

        let needed = facts.count == 1 ? 1 : 2
        func hear(for seconds: TimeInterval) -> Bool {
            judges.filter { $0.soundsFor >= seconds }.count >= needed
        }
        if hear(for: Self.blip) {
            downFor = 0
        } else if judges.count >= needed {
            downFor += step
            if downFor >= Self.breaksAfter { broken = true }
            if downFor >= Self.armsAfter { (said, sounds) = (false, false) }
        }
        if !said, !unsure, hear(for: broken ? Self.saysAfter : Self.saysUnbroken) {
            (said, sounds) = (true, true)
        }
    }

    /// The operator has seen it: quiet until the sound goes down for a minute and comes back.
    public mutating func acknowledge() { sounds = false }

    /// A take begins, or it is over.
    private mutating func turn(_ waiting: Bool) {
        self.waiting = waiting
        (downFor, broken, said, sounds) = (0, false, false, false)
        for entry in Array(ears.keys) {
            guard var ear = ears[entry] else { continue }
            if waiting, ear.take.values.reduce(0, +) >= Self.learnsFrom {
                ear.usual = Self.middle(of: ear.take)
            }
            // The doubt about a camera lost in one take ends with the next: those that answer say
            // it again in this same second.
            if !waiting { ear.recording = false }
            ear.take = [:]
            (ear.soundsFor, ear.quietFor) = (0, 0)
            ears[entry] = ear
        }
    }

    /// One second of one camera. True when it can tell a take from the quiet.
    private func listen(
        _ camera: TakeFacts, with ear: inout Ear, step: TimeInterval, at now: Date
    ) -> Bool {
        guard !camera.isStale(at: now), let audio = camera.audio, let peak = camera.audioPeak,
            peak.isFinite
        else {
            if !camera.isStale(at: now), let recording = camera.recording {
                ear.recording = recording
            }
            ear.forget()
            return false
        }
        if let recording = camera.recording { ear.recording = recording }
        if let before = ear.levels, before != audio { ear.movedAt = now }
        ear.levels = audio
        // The levels carry no hour: a loud one that stands still is old, not a sound.
        let moves =
            ear.movedAt.map { now.timeIntervalSince($0) < AudioWatch.stillAfter } ?? false
        guard moves || peak <= AudioWatch.flat else {
            ear.recent = []
            (ear.soundsFor, ear.quietFor) = (0, 0)
            return false
        }
        ear.recent.append(peak)
        if ear.recent.count > Self.kept { ear.recent.removeFirst() }
        if ear.recent.count == Self.kept {
            ear.quietest = min(ear.quietest ?? .infinity, Self.middle(of: ear.recent[...]))
        }
        if camera.recording == true, moves { ear.take[Int(peak.rounded()), default: 0] += 1 }
        guard let usual = ear.usual, let quietest = ear.quietest, usual - quietest >= Self.apart,
            ear.recent.count >= Self.current
        else {
            (ear.soundsFor, ear.quietFor) = (0, 0)
            return false
        }
        if moves, Self.middle(of: ear.recent.suffix(Self.current)) >= usual - Self.near {
            ear.soundsFor += step
            ear.quietFor = 0
        } else {
            ear.quietFor += step
            if ear.quietFor >= Self.blip { ear.soundsFor = 0 }
        }
        return true
    }

    /// Half of them are louder: one clap in a quiet room does not move it.
    private static func middle(of peaks: ArraySlice<Double>) -> Double {
        let sorted = peaks.sorted()
        return sorted[sorted.count / 2]
    }

    private static func middle(of take: [Int: Int]) -> Double? {
        let half = take.values.reduce(0, +) / 2
        var seen = 0
        for (level, seconds) in take.sorted(by: { $0.key < $1.key }) {
            seen += seconds
            if seen > half { return Double(level) }
        }
        return nil
    }
}
