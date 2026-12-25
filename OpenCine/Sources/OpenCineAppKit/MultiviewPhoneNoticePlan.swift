import Foundation
import OpenCineMulticam

/// Which notices iOS shows by itself while nobody looks at the app, when, and in what words. Values
/// only: the coordinator decides when a plan starts and ends, and the app hands it to iOS
/// (`MultiviewHost.replacePhoneNotices`). A sleeping app hears no camera, so no notice says what the
/// cameras are doing: only since when nobody looks, or that the time asked for is over.
public enum MultiviewPhoneNoticePlan {
    /// Seconds after leaving the app during a take.
    public static let awayAfter: [TimeInterval] = [20, 120, 300]
    /// Minutes of pause the operator chooses from.
    public static let pauseMinutes = [10, 15, 30]
    /// Seconds after the end of the pause: at its hour, and three times more.
    public static let pauseRepeats: [TimeInterval] = [0, 60, 120, 300]

    /// The app left the screen at `date` with a camera recording.
    public static func away(since date: Date, in zone: TimeZone = .current) -> [MultiviewPhoneNotice] {
        awayAfter.map {
            MultiviewPhoneNotice(
                after: $0, title: localized("I have not watched the cameras since \(hour(date, in: zone))"),
                body: localized("Tap to go back"))
        }
    }

    /// The operator asked to be told after `minutes` if nothing records.
    public static func pause(minutes: Int) -> [MultiviewPhoneNotice] {
        pauseRepeats.map {
            MultiviewPhoneNotice(
                after: TimeInterval(minutes * 60) + $0,
                title: localized("The \(minutes) min pause is over"),
                body: localized("Check that the cameras are recording. Tap to go back"))
        }
    }

    /// `21:14`, in the place's own time.
    public static func hour(_ date: Date, in zone: TimeZone = .current) -> String {
        String(ShootMoment(date, in: zone).clock.prefix(5))
    }

    /// `45 s`, `12 min`, `1 h 5 min`. Always rounded down.
    public static func length(_ seconds: Int) -> String {
        if seconds < 60 { return "\(max(0, seconds)) s" }
        let minutes = seconds / 60
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
