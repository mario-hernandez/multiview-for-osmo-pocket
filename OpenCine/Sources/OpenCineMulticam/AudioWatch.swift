import Foundation
import OpenCineCore

/// Says when a camera of the running take stops hearing: it was heard before, its meter now lies
/// on the floor, and meanwhile another camera hears a voice. It only reads the cameras' levels.
///
/// Silence alone never raises it: a guided practice has minutes of it, and then every camera is
/// quiet at once. A camera that was flat from the start is unknown, not mute: a level the app
/// could not read also arrives as the floor.
public struct AudioWatch: Hashable, Sendable {
    // Peaks in dBFS. The Pocket's meter has 15 marks from -60 to 0, some 4 dB apart.

    /// On the floor: not even the room's own noise, which holds a working microphone over it.
    public static let flat = -58.0
    /// The camera hears something.
    public static let heard = -50.0
    /// Somebody speaks near the camera.
    public static let voice = -40.0
    /// How long a camera must miss a voice that another one hears. Pauses do not count.
    public static let warnsAfter: TimeInterval = 10

    /// How long it must hear, without falling to the floor, to be a camera that hears: blips now
    /// and then do not make it one.
    static let heardAfter: TimeInterval = 2
    /// How long it must hear again, without a gap, for the warning to be over.
    static let backAfter: TimeInterval = 5
    /// Sound moves the meter all the time: a reading still for longer is old, not a voice.
    static let stillAfter: TimeInterval = 3

    private struct Ear: Hashable, Sendable {
        var levels: AudioLevels?
        var movedAt: Date?
        /// Kept through every take while the camera is on the stage and answers.
        var heardFor: TimeInterval = 0
        /// Of a voice another camera heard, since this one last heard anything.
        var missedFor: TimeInterval = 0
        var soundsFor: TimeInterval = 0
        var deaf = false
        var dismissed = false
    }

    private var roll = TakeRoll()
    private var ears: [MonitorEntryID: Ear] = [:]
    private var lastAt: Date?
    /// Cameras that stopped hearing, in the order they were read.
    public private(set) var deaf: [MonitorEntryID] = []

    public init() {}

    /// Read it also between takes: that is when it learns which cameras hear.
    /// - Parameter stopped: cameras that stopped recording by themselves; they keep their warning.
    public mutating func observe(
        _ facts: [TakeFacts], keeping stopped: Set<MonitorEntryID> = [], at now: Date
    ) {
        // A pause of the app is not time heard.
        let step = lastAt.map { min(max(0, now.timeIntervalSince($0)), 2) } ?? 0
        lastAt = now
        roll.observe(facts, keeping: stopped, at: now)
        let present = Set(facts.map(\.entry))
        ears = ears.filter { present.contains($0.key) }
        // A camera that comes back still shows its last level from before until it reports another,
        // and a floor left there is nobody's silence. What was said of it stays.
        for camera in facts where camera.isStale(at: now) { forgetLevels(camera.entry) }

        let reporting = facts.filter { !$0.isStale(at: now) && $0.audio != nil }
        var voiceHeard = false
        for camera in reporting {
            var ear = ears[camera.entry] ?? Ear()
            if let before = ear.levels, before != camera.audio { ear.movedAt = now }
            ear.levels = camera.audio
            ears[camera.entry] = ear
            if let peak = camera.audioPeak, peak >= Self.voice, moves(ear, now) {
                voiceHeard = true
            }
        }
        for camera in reporting {
            guard let peak = camera.audioPeak, var ear = ears[camera.entry] else { continue }
            if peak > Self.flat {
                if peak >= Self.heard, moves(ear, now) { ear.heardFor += step }
                ear.missedFor = 0
                ear.soundsFor += step
                if ear.soundsFor >= Self.backAfter { (ear.deaf, ear.dismissed) = (false, false) }
            } else {
                ear.soundsFor = 0
                if ear.heardFor < Self.heardAfter { ear.heardFor = 0 }
                if voiceHeard, camera.recording == true, ear.heardFor >= Self.heardAfter {
                    ear.missedFor += step
                    if ear.missedFor >= Self.warnsAfter { ear.deaf = true }
                }
            }
            ears[camera.entry] = ear
        }
        for entry in Array(ears.keys) where !roll.cameras.contains(entry) { forgetTake(entry) }
        deaf = facts.map(\.entry).filter { entry in
            ears[entry].map { $0.deaf && !$0.dismissed } ?? false
        }
    }

    /// The operator has seen it: quiet until the camera hears again.
    public mutating func acknowledge(_ entry: MonitorEntryID) {
        ears[entry]?.dismissed = true
        deaf.removeAll { $0 == entry }
    }

    /// The take is over. Which cameras hear is still known.
    public mutating func endTake() {
        roll = TakeRoll()
        for entry in Array(ears.keys) { forgetTake(entry) }
        deaf = []
    }

    /// Whether it hears is unknown again, until it is heard.
    private mutating func forgetLevels(_ entry: MonitorEntryID) {
        ears[entry]?.levels = nil
        ears[entry]?.movedAt = nil
        ears[entry]?.heardFor = 0
        ears[entry]?.missedFor = 0
        ears[entry]?.soundsFor = 0
    }

    private mutating func forgetTake(_ entry: MonitorEntryID) {
        ears[entry]?.missedFor = 0
        ears[entry]?.deaf = false
        ears[entry]?.dismissed = false
    }

    private func moves(_ ear: Ear, _ now: Date) -> Bool {
        ear.movedAt.map { now.timeIntervalSince($0) < Self.stillAfter } ?? false
    }
}
