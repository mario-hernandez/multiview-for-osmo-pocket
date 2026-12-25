import Foundation
import OpenCineCameraVocabulary

/// One setting that is copied from a camera to another, in the order it is sent: a format can move
/// the shutter and a color the ISO, so each goes before what it moves. The ceiling of an automatic
/// ISO is only set by hand on every camera: it is never copied.
public enum CameraMatchSetting: Int, CaseIterable, Hashable, Sendable {
    case format, color, exposure, iso, shutter, whiteBalance, focus, isoLimit
}

/// What the operator ticks. ISO and shutter only mean something in the exposure mode they belong
/// to, so the three go together.
public enum CameraMatchGroup: CaseIterable, Hashable, Sendable {
    case format, color, exposure, whiteBalance, focus

    public init(_ setting: CameraMatchSetting) {
        switch setting {
        case .format: self = .format
        case .color: self = .color
        case .exposure, .iso, .shutter, .isoLimit: self = .exposure
        case .whiteBalance: self = .whiteBalance
        case .focus: self = .focus
        }
    }
}

/// A setting with the value to copy.
public enum CameraMatchValue: Equatable, Sendable {
    case format(VideoFormat)
    case color(ColorMode)
    case exposure(ExpoMode)
    case iso(IsoIndex)
    /// The ISO that is native to the color the camera has when it is asked, not a number: 400 in
    /// D-Log and 1600 in D-Log2 (`CamCapIso.baseISO`).
    case nativeISO
    /// The ceiling of an ISO that moves by itself.
    case isoLimit(IsoLimit)
    /// N of 1/N.
    case shutter(Int)
    case whiteBalance(WhiteBalance)
    case focus(OpenCineCameraVocabulary.FocusMode)

    public var setting: CameraMatchSetting {
        switch self {
        case .format: .format
        case .color: .color
        case .exposure: .exposure
        case .iso, .nativeISO: .iso
        case .isoLimit: .isoLimit
        case .shutter: .shutter
        case .whiteBalance: .whiteBalance
        case .focus: .focus
        }
    }

    /// The `0x02` command that sets it (`Commands`), which is also the camera's reply to it.
    public var command: UInt8 {
        switch self {
        case .format: 0x18
        case .color: 0x42
        case .exposure: 0x1E
        case .iso, .nativeISO: 0x2A
        case .isoLimit: 0x8E
        case .shutter: 0x28
        case .whiteBalance: 0x2C
        case .focus: 0x24
        }
    }

    /// What a camera that reports `status` has in `setting` now, nil while it has not said. On
    /// automatic exposure the ISO and the shutter are the meter's, not a setting: nil too.
    public static func current(
        _ setting: CameraMatchSetting, in status: CameraStatus
    ) -> CameraMatchValue? {
        switch setting {
        case .format:
            if let format = status.videoFormat { return .format(format) }
            guard let resolution = status.videoResolution,
                let rate = VideoFrameRate.fromFps(status.fps)
            else { return nil }
            return .format(VideoFormat(resolution: resolution, frameRate: rate))
        case .color: return status.colorMode.map(CameraMatchValue.color)
        case .exposure: return status.expoMode.map(CameraMatchValue.exposure)
        case .iso:
            guard status.expoMode == .manual, let index = status.isoIndex else { return nil }
            // An index without a name keeps the last one: the number says it is no longer true.
            if let value = index.isoValue, status.iso > 0, status.iso != value { return nil }
            return .iso(index)
        case .isoLimit:
            guard status.movesISO == true else { return nil }
            return status.isoLimit.map(CameraMatchValue.isoLimit)
        case .shutter:
            guard status.expoMode == .manual, status.shutterDenom > 0 else { return nil }
            return .shutter(status.shutterDenom)
        case .whiteBalance: return status.whiteBalance.map(CameraMatchValue.whiteBalance)
        case .focus: return status.focusMode.map(CameraMatchValue.focus)
        }
    }

    /// Whether the camera itself says it has this value. What it has not said is never a match.
    public func isReported(by status: CameraStatus) -> Bool {
        guard case .nativeISO = self else { return Self.current(setting, in: status) == self }
        // In D-Log2 an ISO can be fixed on automatic exposure too, so this one does not ask for
        // manual: only that the ISO stands still, there.
        guard let native = Self.nativeIndex(of: status), status.movesISO == false else { return false }
        return status.isoIndex == native && (status.iso <= 0 || status.iso == native.isoValue)
    }

    /// The ISO that is native to this camera's color now; nil where none is published.
    public static func nativeIndex(of status: CameraStatus) -> IsoIndex? {
        guard let base = CamCapIso.baseISO(colorMode: status.colorMode) else { return nil }
        return IsoIndex.allCases.first { $0.isoValue == base }
    }

    /// The value as it goes to a camera that reports `status`: a native ISO becomes its number.
    public func resolved(on status: CameraStatus) -> CameraMatchValue {
        guard case .nativeISO = self, let native = Self.nativeIndex(of: status) else { return self }
        return .iso(native)
    }
}

/// Why a value was not sent.
public enum CameraMatchSkip: Hashable, Sendable {
    /// The camera has not said what it has, or what it offers.
    case notReported
    /// Slow motion, timelapse, photo or playback. The shooting mode is never changed from here.
    case notInVideo
    case formatNotOffered
    /// D-Log2 only works at 1×.
    case dLog2NeedsWide
    case notOffered
    /// An ISO or a shutter for a camera that stays on automatic exposure.
    case staysAutomatic
    /// Its ISO does not move by itself: a ceiling would do nothing.
    case isoIsFixed
    /// No native ISO is published for its color.
    case noNativeISO
    /// A camera records, or is about to.
    case recording
    /// The camera is not connected, or was lost on the way.
    case noControl
    /// The operator stopped the copy, or opened a camera's settings meanwhile.
    case stopped
}

public enum CameraMatchVerdict: Hashable, Sendable {
    case same
    case change
    case blocked(CameraMatchSkip)
}

/// How one value ended. `done` is the camera's own word, never the fact that it was sent.
public enum CameraMatchOutcome: Hashable, Sendable {
    case done
    /// It already had it: nothing was sent.
    case already
    case refused
    /// It was sent and the camera has not said that it has it.
    case unconfirmed
    case skipped(CameraMatchSkip)

    /// The camera says it has the value.
    public var isConfirmed: Bool { self == .done || self == .already }
}

/// What to copy from one camera to another and what cannot be copied. It only compares reports:
/// it sends nothing.
public enum CameraMatch {
    /// Whether the camera is set to record plain video (low light included), as `TakeFacts` reads
    /// it; nil while it has not said.
    public static func filmsVideo(_ status: CameraStatus) -> Bool? {
        guard status.shootingMode >= 0 else { return nil }
        guard !status.inPlayback else { return false }
        let mode = ShootingMode.fromStatus(status.shootingMode)
        return mode == .video || mode == .superNight
    }

    /// The values of a camera that reports `status`, in the order they are sent; one it has not
    /// reported is missing. `fixingAutomatic` turns what it has on automatic into the manual value
    /// it uses now (the app's own AE and AWB locks): left on automatic, each camera decides for
    /// itself and no two are equal.
    public static func values(
        from status: CameraStatus, fixingAutomatic: Bool
    ) -> [CameraMatchValue] {
        CameraMatchSetting.allCases.filter { $0 != .isoLimit }.compactMap { setting in
            if fixingAutomatic, let value = fixed(setting, in: status) { return value }
            return CameraMatchValue.current(setting, in: status)
        }
    }

    private static func fixed(
        _ setting: CameraMatchSetting, in status: CameraStatus
    ) -> CameraMatchValue? {
        let lock = AutoExposureLock.capture(status)
        switch setting {
        case .exposure: return lock == nil ? nil : .exposure(.manual)
        case .iso:
            if let lock { return .iso(lock.isoIndex) }
            // Manual exposure with the ISO on automatic.
            guard status.expoMode == .manual, status.isoIndex == .auto, status.iso > 0,
                let index = IsoIndex.nearest(
                    to: status.iso, available: status.availableIsoIndices)
            else { return nil }
            return .iso(index)
        case .shutter:
            guard let lock else { return nil }
            return .shutter(lock.shutterDenom)
        case .whiteBalance: return WhiteBalance.lockingAuto(status).map(CameraMatchValue.whiteBalance)
        case .format, .color, .focus, .isoLimit: return nil
        }
    }

    /// Whether `value` can go to a camera that reports `status`, and why not. `earlier` are the
    /// changes that go before it: a new format brings its own shutters and a new color its own
    /// ISOs, so today's lists do not judge what comes after them.
    public static func verdict(
        _ value: CameraMatchValue, on status: CameraStatus, model: CameraModel?,
        after earlier: [CameraMatchValue] = []
    ) -> CameraMatchVerdict {
        guard let films = filmsVideo(status) else { return .blocked(.notReported) }
        guard films else { return .blocked(.notInVideo) }
        if value.isReported(by: status) { return .same }
        func changes(_ settings: Set<CameraMatchSetting>) -> Bool {
            earlier.contains { settings.contains($0.setting) }
        }
        func offered<Value: Equatable>(_ value: Value, _ list: [Value]) -> CameraMatchVerdict {
            list.isEmpty || list.contains(value) ? .change : .blocked(.notOffered)
        }
        switch value {
        case .format(let format):
            let formats = CamCapVideoFormat.pickerFormats(
                available: status.availableVideoFormats, model: model,
                shootingMode: status.shootingMode)
            guard CameraMatchValue.current(.format, in: status) != nil, !formats.isEmpty else {
                return .blocked(.notReported)
            }
            return formats.contains(format) ? .change : .blocked(.formatNotOffered)
        case .color(let mode):
            guard status.colorMode != nil else { return .blocked(.notReported) }
            // The lens first: on a longer one the camera may take D-Log2 off its list, and the
            // reason would then not say what to do about it.
            let body =
                model.map { ColorMode.available(for: $0) } ?? status.availableColorModes
            if mode == .dLog2, body.contains(mode) {
                guard let zoom = status.zoomFactor else { return .blocked(.notReported) }
                guard CamFov.shouldRestoreDLog2(factor: zoom) else {
                    return .blocked(.dLog2NeedsWide)
                }
            }
            let modes =
                model.map { CamCapColorMode.wheel(available: status.availableColorModes, model: $0) }
                ?? status.availableColorModes
            return modes.contains(mode) ? .change : .blocked(.notOffered)
        case .exposure:
            return status.expoMode == nil ? .blocked(.notReported) : .change
        case .iso(let index):
            guard let mode = status.expoMode else { return .blocked(.notReported) }
            guard mode == .manual || earlier.contains(.exposure(.manual)) else {
                return .blocked(.staysAutomatic)
            }
            return changes([.color]) ? .change : offered(index, status.availableIsoIndices)
        case .nativeISO:
            guard let color = status.colorMode, let mode = status.expoMode else {
                return .blocked(.notReported)
            }
            guard let native = CameraMatchValue.nativeIndex(of: status) else {
                return .blocked(.noNativeISO)
            }
            // D-Log2 holds a fixed ISO on automatic exposure too; the other colors do not.
            guard color == .dLog2 || mode == .manual else { return .blocked(.staysAutomatic) }
            return offered(native, status.availableIsoIndices)
        case .isoLimit(let limit):
            guard let color = status.colorMode, let moves = status.movesISO else {
                return .blocked(.notReported)
            }
            guard moves else { return .blocked(.isoIsFixed) }
            guard status.isoLimit != nil else { return .blocked(.notReported) }
            return isoLimits(color).contains(limit) ? .change : .blocked(.notOffered)
        case .shutter(let denominator):
            guard let mode = status.expoMode else { return .blocked(.notReported) }
            guard mode == .manual || earlier.contains(.exposure(.manual)) else {
                return .blocked(.staysAutomatic)
            }
            return changes([.format, .exposure])
                ? .change : offered(denominator, status.availableShutterDenoms)
        case .whiteBalance:
            return status.whiteBalance == nil ? .blocked(.notReported) : .change
        case .focus:
            guard model?.supportsFocusMode != false else { return .blocked(.notOffered) }
            return status.focusMode == nil ? .blocked(.notReported) : .change
        }
    }

    /// The ceilings that make sense in `color`. No capture shows D-Log2's: its dial ends at 3200,
    /// and the camera has the last word, because a value is done only when it says so.
    private static func isoLimits(_ color: ColorMode) -> [IsoLimit] {
        color == .dLog2 ? [.max800, .max1600, .max3200] : color.isoAutoLimits
    }

    /// Every value of `values` against one camera, each after the changes that go before it.
    public static func plan(
        _ values: [CameraMatchValue], on status: CameraStatus, model: CameraModel?
    ) -> [(value: CameraMatchValue, verdict: CameraMatchVerdict)] {
        var earlier: [CameraMatchValue] = []
        return values.map { value in
            let judged = verdict(value, on: status, model: model, after: earlier)
            if judged == .change { earlier.append(value) }
            return (value: value, verdict: judged)
        }
    }
}
