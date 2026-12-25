import Foundation
import Observation
import OpenCineAppKit
import UIKit
import UserNotifications

/// The notices iOS shows by itself while the app sleeps (block F). They make no sound: the cameras
/// record the room. When there is one, and what it says, is `MultiviewPhoneNoticePlan`'s; this only
/// hands them to iOS and takes them back.
@MainActor @Observable
final class MultiviewPhoneNotices {
    /// Nil until iOS has said it.
    private(set) var allowed: Bool?

    private struct Due {
        let at: Date
        let notice: MultiviewPhoneNotice
    }

    /// More than any kind ever has at once: what may be waiting is cancelled by its number.
    private static let slots = 8
    /// Nil in the demonstration: nothing is asked for or scheduled, and no question covers it.
    @ObservationIgnored private let center: (any PhoneNoticeCenter)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var waiting: [MultiviewPhoneNotice.Kind: [Due]] = [:]

    init(center: (any PhoneNoticeCenter)?, now: @escaping () -> Date = { Date() }) {
        self.center = center
        self.now = now
        center?.follow { [weak self] told in self?.answered(told) }
    }

    convenience init() {
        #if DEBUG
            // The unit tests open the ready sheet too: iOS's question would cover the ones after it.
            let asks = !MultiviewUIReview.isActive && NSClassFromString("XCTestCase") == nil
        #else
            let asks = true
        #endif
        self.init(center: asks ? SystemPhoneNoticeCenter() : nil)
    }

    static func identifier(_ kind: MultiviewPhoneNotice.Kind, _ index: Int) -> String {
        "multiview.\(kind.rawValue).\(index)"
    }

    func ask() { center?.ask() }

    func replace(_ kind: MultiviewPhoneNotice.Kind, with notices: [MultiviewPhoneNotice]) {
        let from = now()
        let due = notices.prefix(Self.slots).map {
            Due(at: from.addingTimeInterval($0.after), notice: $0)
        }
        waiting[kind] = due.isEmpty ? nil : due
        let all = (0..<Self.slots).map { Self.identifier(kind, $0) }
        // One that is scheduled again takes the place of the one before it.
        center?.cancel(waiting: Array(all.dropFirst(due.count)), shown: all)
        schedule(kind)
    }

    private func schedule(_ kind: MultiviewPhoneNotice.Kind) {
        let from = now()
        for (index, due) in (waiting[kind] ?? []).enumerated() where due.at > from {
            center?.schedule(
                due.notice, id: Self.identifier(kind, index), after: due.at.timeIntervalSince(from))
        }
    }

    private func answered(_ told: Bool?) {
        guard told != allowed else { return }
        allowed = told
        // iOS drops what it is given before the operator has said yes.
        if told == true { waiting.keys.forEach(schedule) }
    }
}

/// iOS's notices, as `MultiviewPhoneNotices` uses them.
@MainActor
protocol PhoneNoticeCenter: AnyObject {
    /// Tells whether the operator lets them through: now, after `ask`, and each time the app comes
    /// back to the front, because he may have been in the settings. Nil while he has not been asked.
    func follow(_ answer: @escaping @MainActor @Sendable (Bool?) -> Void)
    /// Puts iOS's own question, which it shows only once.
    func ask()
    func schedule(_ notice: MultiviewPhoneNotice, id: String, after seconds: TimeInterval)
    func cancel(waiting: [String], shown: [String])
}

@MainActor
private final class SystemPhoneNoticeCenter: NSObject, PhoneNoticeCenter {
    private let center = UNUserNotificationCenter.current()
    private let presenter = PhoneNoticePresenter()
    private var answer: (@MainActor @Sendable (Bool?) -> Void)?
    /// The silent sound is on disk. Without it a notice carries no sound at all: one that iOS does
    /// not find is played as the usual ring.
    private var silenceIsReady = false

    override init() {
        super.init()
        center.delegate = presenter
        NotificationCenter.default.addObserver(
            self, selector: #selector(cameToTheFront),
            name: UIApplication.didBecomeActiveNotification, object: nil)
        Task { [weak self] in
            let ready = await Task.detached(priority: .utility) { PhoneNoticeSilence.prepare() }.value
            self?.silenceIsReady = ready
        }
    }

    func follow(_ answer: @escaping @MainActor @Sendable (Bool?) -> Void) {
        self.answer = answer
        read()
    }

    func ask() {
        center.requestAuthorization(options: [.alert, .sound]) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.read() }
        }
    }

    @objc private func cameToTheFront() { read() }

    private func read() {
        center.getNotificationSettings { @Sendable [weak self] settings in
            let told: Bool? =
                switch settings.authorizationStatus {
                case .notDetermined: nil
                case .denied: false
                default: true
                }
            Task { @MainActor in self?.answer?(told) }
        }
    }

    func schedule(_ notice: MultiviewPhoneNotice, id: String, after seconds: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        // With a sound, even a silent one, iOS vibrates.
        if silenceIsReady {
            content.sound = UNNotificationSound(
                named: UNNotificationSoundName(PhoneNoticeSilence.name))
        }
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, seconds), repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) {
            @Sendable error in
            guard let error = error as NSError? else { return }
            ControlLiveLog.line("phone notice: not scheduled error=\(error.domain)/\(error.code)")
        }
    }

    func cancel(waiting: [String], shown: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: waiting)
        center.removeDeliveredNotifications(withIdentifiers: shown)
    }
}

/// With the app in front, iOS shows nothing by itself. The end of a pause is shown all the same: the
/// phone may lie on a table with the stage open. That nobody watches the cameras is no longer true.
private final class PhoneNoticePresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let pause = "multiview.\(MultiviewPhoneNotice.Kind.pause.rawValue)."
        completionHandler(
            notification.request.identifier.hasPrefix(pause) ? [.banner, .list, .sound] : [])
    }
}

/// A second of silence as a sound file, written where iOS looks for an app's sounds.
enum PhoneNoticeSilence {
    static let name = "multiview-silence.wav"

    /// Off the main actor. False when the file is not there, whole.
    static func prepare(
        in library: URL? = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
    ) -> Bool {
        guard let folder = library?.appendingPathComponent("Sounds", isDirectory: true) else {
            return false
        }
        let file = folder.appendingPathComponent(name)
        let sound = wav()
        if (try? Data(contentsOf: file)) == sound { return true }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // iOS reads it with the phone locked.
            try sound.write(
                to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    /// 16-bit mono PCM at 44.1 kHz, every sample zero.
    static func wav(seconds: Int = 1) -> Data {
        let rate = 44_100
        let bytes = rate * 2 * seconds
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func long(_ value: Int) {
            withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) }
        }
        func short(_ value: Int) {
            withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) }
        }
        text("RIFF")
        long(36 + bytes)
        text("WAVEfmt ")
        long(16)
        short(1)  // PCM
        short(1)  // one channel
        long(rate)
        long(rate * 2)
        short(2)
        short(16)
        text("data")
        long(bytes)
        data.append(Data(count: bytes))
        return data
    }
}

extension MultiviewSession {
    var phoneNoticesAllowed: Bool? { phoneNotices.allowed }

    func askForPhoneNotices() { phoneNotices.ask() }

    func replacePhoneNotices(
        _ kind: MultiviewPhoneNotice.Kind, with notices: [MultiviewPhoneNotice]
    ) {
        phoneNotices.replace(kind, with: notices)
    }
}
