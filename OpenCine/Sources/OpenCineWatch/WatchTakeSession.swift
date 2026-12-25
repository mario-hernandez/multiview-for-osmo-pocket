#if os(watchOS)
import Foundation
import SwiftUI
import WatchKit

/// Keeps the watch app awake while there are cameras to watch. Without it watchOS suspends the app
/// when the wrist drops, and no alert could be felt. The app declares the `physical-therapy`
/// background mode: of the kinds an app may ask for, the one that also goes on when the operator
/// presses the crown or opens something else. watchOS grants one hour at a time and only while the
/// app is on screen, so a look at the wrist past the half hour renews it.
@MainActor @Observable public final class WatchTakeSession: NSObject, WKExtendedRuntimeSessionDelegate {
    /// Alerts reach the wrist with the arm down.
    public private(set) var isArmed = false
    /// The hour ended, or watchOS ended it, without being asked to. The flag says whether it had
    /// begun: one that watchOS refused was never there to miss.
    @ObservationIgnored public var onLost: (@MainActor (String, Bool) -> Void)?
    @ObservationIgnored private var session: WKExtendedRuntimeSession?
    @ObservationIgnored private var askedAt = Date.distantPast
    @ObservationIgnored private var startedAt = Date.distantPast
    @ObservationIgnored private var renewing = false
    @ObservationIgnored private static let renewAfter: TimeInterval = 30 * 60

    /// Time left before watchOS ends the session.
    public var remaining: TimeInterval? { isArmed ? session?.expirationDate?.timeIntervalSinceNow : nil }

    /// Call it often while the app is on screen: it starts the hour when there is none.
    public func keepAwake() {
        guard session == nil, WKApplication.shared().applicationState == .active,
            // A refused session is asked for again, but not every second.
            Date().timeIntervalSince(askedAt) > 20
        else { return }
        let next = WKExtendedRuntimeSession()
        next.delegate = self
        session = next
        askedAt = Date()
        next.start()
    }

    /// Call it while the operator looks at the wrist: an hour half spent is given back, and the
    /// next one starts as soon as watchOS confirms the end of this one.
    public func renewIfOld() {
        guard isArmed, !renewing, Date().timeIntervalSince(startedAt) > Self.renewAfter else { return }
        renewing = true
        session?.invalidate()
    }

    public func end() {
        session?.delegate = nil
        session?.invalidate()
        session = nil
        askedAt = .distantPast
        isArmed = false
        renewing = false
    }

    nonisolated public func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        let id = ObjectIdentifier(extendedRuntimeSession)
        Task { @MainActor in
            guard self.owns(id) else { return }
            self.isArmed = true
            self.startedAt = Date()
        }
    }

    nonisolated public func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated public func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: (any Error)?
    ) {
        let id = ObjectIdentifier(extendedRuntimeSession)
        let why = "reason=\(reason.rawValue) error=\(error.map { "\($0)" } ?? "-")"
        Task { @MainActor in
            guard self.owns(id) else { return }
            let worked = self.isArmed
            let wanted = self.renewing
            self.session = nil
            self.isArmed = false
            self.renewing = false
            // Only a session that never started has to wait before asking again.
            if worked { self.askedAt = .distantPast }
            self.keepAwake()
            if !wanted || self.session == nil { self.onLost?(why, worked) }
        }
    }

    private func owns(_ id: ObjectIdentifier) -> Bool { session.map(ObjectIdentifier.init) == id }
}
#endif
