import Foundation
import OpenCineCore

/// What one camera says about itself now, in neutral words. The take's own rules (ready or not,
/// card and battery warnings, the take's report) read this and nothing else: they never ask the
/// camera, and never send it anything.
///
/// Nothing is guessed: a value the camera has not reported is nil, never zero and never "fine".
public struct TakeFacts: Hashable, Sendable, Identifiable {
    /// The camera's own shooting mode. `other` is a mode the app has no name for: known to be
    /// none of the rest. A camera that has not said its mode is nil in `mode`.
    public enum Mode: Hashable, Sendable, CaseIterable {
        case video, slowMotion, timelapse, hyperlapse, photo, other
    }

    public enum Balance: Hashable, Sendable {
        case auto
        case kelvin(Int, tint: Int?)
    }

    public enum Exposure: Hashable, Sendable {
        case auto, manual
    }

    /// Where the gimbal points, in degrees: `pan` from the front of its handle, `tilt` up. It says
    /// nothing of the handle itself: a tripod that is turned keeps the same numbers.
    public struct Aim: Hashable, Sendable {
        public var pan: Double
        public var tilt: Double
        /// When the camera said it. This report has its own pace: judge it by this hour, never by
        /// `updatedAt`.
        public var at: Date

        public init(pan: Double, tilt: Double, at: Date) {
            self.pan = pan
            self.tilt = tilt
            self.at = at
        }
    }

    /// Facts older than this say nothing about now. Cameras report several times a second.
    public static let staleAfter: TimeInterval = 6

    public var entry: MonitorEntryID
    /// The letter on its tile, which follows the operator's order.
    public var letter: String
    public var name: String
    public var model: String?
    /// When the camera last reported its take state, the one report that keeps arriving. Nil
    /// until it did on its current link.
    public var updatedAt: Date?

    public var mode: Mode?
    /// The camera is showing its clips, not a live picture.
    public var playingBack: Bool?
    /// Size as the app prints it ("4K"), without the rate.
    public var resolution: String?
    /// Nominal frames per second: 25, 30, 50...
    public var fps: Int?
    public var vertical: Bool?
    /// The recording color as the app prints it ("D-Log M").
    public var color: String?
    public var balance: Balance?
    public var exposure: Exposure?
    public var iso: Int?
    /// The ceiling of an ISO that moves by itself. Nil when it does not move, and until the camera
    /// has said it: the app has to ask for it.
    public var isoCeiling: Int?
    /// N of a 1/N shutter.
    public var shutter: Int?
    /// The zoom or lens as the app prints it ("1×", "2.5×").
    public var lens: String?
    /// The same as a number: 1, 2.5. A camera says it when it changes, so it carries no hour.
    public var zoom: Double?
    public var aim: Aim?
    /// The camera turns by itself after somebody. Nil until it has done so on its current link: one
    /// that never did may not say it.
    public var following: Bool?
    /// The operator has this camera in the app's own Live View, from where it can be turned.
    public var drivenByApp: Bool?

    /// 0...100.
    public var batteryPercent: Int?
    public var charging: Bool?
    /// Recording seconds left on the card, as the camera counts them. Nil when it reports none:
    /// a zero means "unknown" on the wire, not a full card.
    public var cardSeconds: Int?
    public var freeBytes: UInt64?
    /// Live levels in dBFS. Nil is no report, never silence.
    public var audio: AudioLevels?
    /// `HH:MM:SS:FF`, or `HH:MM:SS` where the camera counts no frames.
    public var timecode: String?
    /// The camera's own word, as of `updatedAt`.
    public var recording: Bool?
    /// Its live picture is arriving now.
    public var hasPicture: Bool?

    public var id: MonitorEntryID { entry }

    public init(
        entry: MonitorEntryID, letter: String, name: String, model: String? = nil,
        updatedAt: Date? = nil, mode: Mode? = nil, playingBack: Bool? = nil,
        resolution: String? = nil, fps: Int? = nil, vertical: Bool? = nil, color: String? = nil,
        balance: Balance? = nil, exposure: Exposure? = nil, iso: Int? = nil, shutter: Int? = nil,
        lens: String? = nil, batteryPercent: Int? = nil, charging: Bool? = nil,
        cardSeconds: Int? = nil, freeBytes: UInt64? = nil, audio: AudioLevels? = nil,
        timecode: String? = nil, recording: Bool? = nil, hasPicture: Bool? = nil,
        isoCeiling: Int? = nil, zoom: Double? = nil, aim: Aim? = nil, following: Bool? = nil,
        drivenByApp: Bool? = nil
    ) {
        self.entry = entry
        self.letter = letter
        self.name = name
        self.model = model
        self.updatedAt = updatedAt
        self.mode = mode
        self.playingBack = playingBack
        self.resolution = resolution
        self.fps = fps
        self.vertical = vertical
        self.color = color
        self.balance = balance
        self.exposure = exposure
        self.iso = iso
        self.shutter = shutter
        self.lens = lens
        self.batteryPercent = batteryPercent
        self.charging = charging
        self.cardSeconds = cardSeconds
        self.freeBytes = freeBytes
        self.audio = audio
        self.timecode = timecode
        self.recording = recording
        self.hasPicture = hasPicture
        self.isoCeiling = isoCeiling
        self.zoom = zoom
        self.aim = aim
        self.following = following
        self.drivenByApp = drivenByApp
    }

    /// The camera has gone quiet, or never spoke: none of these values may be shown as current.
    public func isStale(at now: Date) -> Bool {
        guard let updatedAt else { return true }
        return now.timeIntervalSince(updatedAt) >= Self.staleAfter
    }

    /// The louder channel's peak (its level where the camera holds no peak), in dBFS.
    public var audioPeak: Double? {
        audio.map { max($0.left.peak ?? $0.left.level, $0.right.peak ?? $0.right.level) }
    }
}

/// The phone that carries the stage: without it the cameras roll on, but nobody watches them.
public struct TakePhone: Hashable, Sendable {
    /// The system's four thermal states.
    public enum Heat: Hashable, Sendable, CaseIterable {
        case normal, warm, hot, critical
    }

    public var heat: Heat?
    /// 0...100.
    public var batteryPercent: Int?
    /// Plugged in, full or not. Nil when the phone does not say.
    public var charging: Bool?

    public init(heat: Heat? = nil, batteryPercent: Int? = nil, charging: Bool? = nil) {
        self.heat = heat
        self.batteryPercent = batteryPercent
        self.charging = charging
    }
}
