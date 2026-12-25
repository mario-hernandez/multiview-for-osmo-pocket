import OpenCineAppKit
import OpenCineCore
import OpenCineMedia
import OpenCineMulticam
import OpenPocketViewCore
import UIKit

extension MultiviewSession {
    /// What `slot`'s camera has reported about itself, in the take rules' neutral words. It only
    /// reads; a value the camera has not sent stays nil.
    func takeFacts(slot index: Int) -> TakeFacts? {
        let tile = tiles[index]
        guard let camera = tile.camera else { return nil }
        let status = tile.latestSettings
        let snapshot = tile.control.current
        // 0x02/0x80, several times a second: the take state, mode, playback and time left on the
        // card arrive together in it. A new link clears it, so an old camera's word never counts.
        let report = tile.recordingObservation
        var facts = TakeFacts(
            entry: tile.member.entryID, letter: coordinator.presentation.letter(index),
            name: camera.name, model: camera.model.name, updatedAt: report?.received)
        facts.recording = report?.active
        facts.playingBack = report == nil ? nil : status.inPlayback
        facts.mode = TakeFacts.Mode(shootingMode: status.shootingMode)
        facts.resolution = status.videoResolution?.label
        facts.fps = status.fps > 0 ? status.fps : nil
        facts.vertical = tile.recordsVertical
        facts.color = status.colorMode?.label
        if let balance = status.whiteBalance {
            facts.balance =
                balance.mode == .auto ? .auto : .kelvin(balance.kelvin, tint: balance.tint)
        }
        if let exposure = status.expoMode {
            facts.exposure = exposure == .auto ? .auto : .manual
        }
        facts.iso = status.iso > 0 ? status.iso : nil
        facts.isoCeiling = status.movesISO == true ? status.isoLimit?.ceiling : nil
        facts.shutter = status.shutterDenom > 0 ? status.shutterDenom : nil
        facts.lens = status.zoomFactor.map { CamFov.displayLabel(factor: $0) }
        facts.zoom = status.zoomFactor
        if let at = tile.aimedAt, let pan = tile.pose.yawTenthDeg, let tilt = tile.pose.pitchTenthDeg {
            facts.aim = TakeFacts.Aim(pan: Double(pan) / 10, tilt: Double(tilt) / 10, at: at)
        }
        facts.following = tile.followedAt.map { Date().timeIntervalSince($0) < 2 }
        facts.drivenByApp = tile.liveModel != nil
        facts.batteryPercent = snapshot.power.wholePercent
        facts.charging = snapshot.power.charging.value
        // The wire's zero is "unknown or idle", never "full".
        facts.cardSeconds = status.recordRemainingSec > 0 ? status.recordRemainingSec : nil
        facts.freeBytes = snapshot.storage.storageReadout?.freeBytes
        facts.audio = snapshot.audioLevels.value
        // With the frames the camera reported, which the tile's clock leaves out: the edit needs them.
        if tile.control.layout().timecode, let clock = status.timecodeReading {
            facts.timecode = MonitorTimecodeFormat.label(
                hours: clock.hours, minutes: clock.minutes, seconds: clock.seconds,
                frames: clock.frames, dropFrame: clock.dropFrame)
        }
        facts.hasPicture = tile.previewFresh
        return facts
    }

    /// This phone's own heat and battery. A simulator reports no battery: nil, never a number.
    var phoneHealth: TakePhone? {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled { device.isBatteryMonitoringEnabled = true }
        let level = device.batteryLevel
        return TakePhone(
            heat: TakePhone.Heat(ProcessInfo.processInfo.thermalState),
            batteryPercent: level >= 0 ? Int((level * 100).rounded()) : nil,
            charging: Self.charging(device.batteryState))
    }

    private static func charging(_ state: UIDevice.BatteryState) -> Bool? {
        switch state {
        case .charging, .full: true
        case .unplugged: false
        case .unknown: nil
        @unknown default: nil
        }
    }
}

extension MultiviewSession.Tile {
    /// Whether the clip comes out upright: the format says so, or the picture that arrives does
    /// (a camera turned on its side keeps its usual format). Nil until either is known.
    var recordsVertical: Bool? {
        let aspect = latestSettings.videoResolution?.aspect
        if aspect == .nineSixteen { return true }
        if decoder.pictureSize != .zero { return decoder.isVerticalPicture }
        return aspect == nil ? nil : false
    }
}

extension TakeFacts.Mode {
    /// Low-light video is video. A byte without a name is `other`; no byte at all is unknown.
    init?(shootingMode raw: Int) {
        guard raw >= 0 else { return nil }
        switch ShootingMode.fromStatus(raw) {
        case .video, .superNight: self = .video
        case .slowMo: self = .slowMotion
        case .timeLapse: self = .timelapse
        case .hyperLapse: self = .hyperlapse
        case .photo, .livePhoto: self = .photo
        case nil: self = .other
        }
    }
}

extension TakePhone.Heat {
    init?(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .normal
        case .fair: self = .warm
        case .serious: self = .hot
        case .critical: self = .critical
        @unknown default: return nil
        }
    }
}

extension PowerStatus {
    /// A percentage the camera reported; a gauge of bars is never turned into one.
    fileprivate var wholePercent: Int? {
        guard case .fraction(let fraction) = batteryReading else { return nil }
        return Int((fraction * 100).rounded())
    }
}
