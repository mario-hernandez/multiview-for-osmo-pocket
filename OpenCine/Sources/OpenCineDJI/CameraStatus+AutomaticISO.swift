import OpenCineCameraVocabulary

extension CameraStatus {
    /// Whether this camera moves its ISO by itself now; nil while it has not said enough to tell.
    /// D-Log2 does so only where the body itself reports automatic ISO, which it may since the
    /// firmware of November 2026: automatic exposure alone proves nothing there.
    public var movesISO: Bool? {
        guard let color = colorMode, let exposure = expoMode else { return nil }
        if color != .dLog2, exposure == .auto { return true }
        return isoIndex.map { $0 == .auto }
    }
}
