#if os(watchOS)
import Foundation
import OpenCineRelay
import SwiftUI
import UserNotifications
import WatchKit
import os

/// Watches the group for the operator, whatever the screen shows: it keeps the app awake, reads
/// every state, and turns it into haptics and words. It lives as long as the app, because watchOS
/// does not redraw a watch whose arm is down and the alerts cannot wait for that.
@MainActor @Observable public final class WatchGroupKeeper {
    public private(set) var monitor = WatchGroupMonitor()
    public private(set) var message: String?
    /// The message says what the line of its camera already shows.
    public private(set) var messageIsOnItsLine = false
    /// The marks the phone has not answered yet.
    public private(set) var marks = WatchMarkQueue()
    /// The number of the mark just noted, for a moment.
    public private(set) var noted: Int?
    /// The phone tells what the cameras do now, not what they did some time ago.
    public private(set) var isCurrent = false
    /// Whether the watch beeps with every touch: only the operator can tell.
    public private(set) var quiet = WatchSilenceCheck()
    public let awake = WatchTakeSession()
    /// A tap just after the button changed was meant for the button that was there before.
    @ObservationIgnored private var settledAt = Date.distantPast
    @ObservationIgnored private var shape: [Bool] = []
    @ObservationIgnored private var toldNote: String?
    @ObservationIgnored private var toldStatus = ""
    @ObservationIgnored private var ringing: Trouble?
    @ObservationIgnored private var ring: Task<Void, Never>?
    @ObservationIgnored private var hush: Task<Void, Never>?
    @ObservationIgnored private var unnote: Task<Void, Never>?
    @ObservationIgnored private var activeSeconds = 0
    @ObservationIgnored private var idleSince: Date?
    @ObservationIgnored private var hour = WatchHourReminder()
    /// The touches of a start are being given, one by one.
    @ObservationIgnored private var tally: Task<Void, Never>?
    /// What there is to know about the take that begins: the arm comes up with its touches.
    @ObservationIgnored private var advice: String?
    /// The phone hears the cameras now, with or without a take.
    @ObservationIgnored private var hearsCameras = false
    @ObservationIgnored private var asksNotifications = true
    @ObservationIgnored private let log = Logger(subsystem: "watch", category: "group")

    private enum Trouble { case alerts, notStarted, stillRolling, lost }
    private static let quietKey = "watch.silenceCheck"

    public init() {
        awake.onLost = { [weak self] why, worked in self?.awakeLost(why, worked: worked) }
        if let kept = UserDefaults.standard.data(forKey: Self.quietKey),
            let read = try? JSONDecoder().decode(WatchSilenceCheck.self, from: kept)
        {
            quiet = read
        }
    }

    /// Runs for the app's life.
    public func run(_ controller: WatchSessionController) async {
        while !Task.isCancelled {
            controller.refreshLink()
            everySecond()
            read(controller)
            checkSilence(controller)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    // MARK: Orders

    public func isSending(_ controller: WatchSessionController, _ group: WatchGroup) -> Bool {
        controller.isSendingCommand || (group.press == .waiting && !monitor.isLost)
    }

    public var acceptsTap: Bool { Date().timeIntervalSince(settledAt) > 1 }

    public func send(_ command: WatchGroupCommand, through controller: WatchSessionController) {
        guard controller.isReachable, !controller.isSendingCommand else { return }
        toldNote = nil
        message = nil
        advice = nil
        stopTally()
        if quiet.step != nil { quiet.close() }
        WKInterfaceDevice.current().play(.click)
        switch command {
        case .stopAll, .stopReady: monitor.noteOrder(stops: true, at: Date())
        case .startAll, .startReady:
            monitor.noteOrder(stops: false, at: Date())
            if !awake.isArmed { say(WatchGroupCopy.unguarded) }
        case .startMissing: monitor.forgetOrder()
        case .dismissAlerts: silence()
        case .mark: break
        }
        controller.send(command)
    }

    /// Keeps this moment. It never touches the orders: with one on its way, or with the phone out of
    /// reach, the mark waits by itself and goes out later with the time that has gone by.
    public func mark(through controller: WatchSessionController) {
        guard marks.tap(at: .now) else { return }
        noted = nil
        WKInterfaceDevice.current().play(.click)
        followMarks(controller)
    }

    /// Sends the mark that is due and reads what became of the last one.
    private func followMarks(_ controller: WatchSessionController) {
        guard marks.isWaiting else { return }
        while let answer = marks.read(controller.state?.group, at: .now) {
            switch answer {
            case .noted(let number):
                noted = number
                WKInterfaceDevice.current().play(.success)
                unnote?.cancel()
                unnote = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { self?.noted = nil }
                }
            case .refused:
                say(WatchGroupCopy.nothingToMark)
                WKInterfaceDevice.current().play(.failure)
            case .lost:
                say(WatchGroupCopy.markLost)
                WKInterfaceDevice.current().play(.failure)
            }
        }
        guard controller.isReachable, let mark = marks.next(at: .now) else { return }
        controller.send(.mark(mark))
    }

    public func say(_ text: String, onItsLine: Bool = false) {
        guard !text.isEmpty else { return }
        // The question would cover these words, and they are worth more. It asks again later.
        if quiet.step != nil { quiet.close() }
        message = text
        messageIsOnItsLine = onItsLine
        hush?.cancel()
        hush = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.message = nil }
        }
    }

    // MARK: What the cameras do

    /// Call it on every new state; it also runs once a second.
    public func read(_ controller: WatchSessionController) {
        let now = Date()
        let group = controller.state?.group
        let status = "reachable=\(controller.isReachable) group=\(group != nil) armed=\(awake.isArmed)"
        if status != toldStatus {
            toldStatus = status
            log.notice("\(status, privacy: .public)")
        }
        isCurrent = group.map { !$0.isStale(at: now) } ?? false
        hearsCameras = isCurrent && group.map { $0.phoneActive && !$0.cameras.isEmpty } ?? false
        if let group {
            let next = [group.stops, isSending(controller, group)]
            if next != shape {
                shape = next
                settledAt = now
            }
        }
        for cue in monitor.observe(group, at: now, ringing: ringing != nil || tally != nil) {
            feel(cue, group)
        }
        // The touches will not come, or were cut: the words are not lost with them.
        if advice != nil, !monitor.isCounting, tally == nil, ringing == nil { tellAdvice() }
        answer(controller.commandMessage)
        followMarks(controller)
        switch ringing {
        case .alerts where group?.alerts.isEmpty ?? true: silence()
        case .notStarted where group?.anyRecording ?? true: silence()
        case .stillRolling where !monitor.isWatching: silence()
        case .lost where !monitor.isLost && group != nil: silence()
        default: break
        }
    }

    private func answer(_ note: String?) {
        guard note != toldNote else { return }
        toldNote = note
        guard let note else { return }
        // No answer is not a refusal: the order may have arrived, and the cameras will tell.
        guard note != WatchGroupCopy.noAnswer, note != WatchCommandPolicy.unavailable.error else {
            say(WatchGroupCopy.noAnswer)
            if !monitor.hasOrder { WKInterfaceDevice.current().play(.failure) }
            return
        }
        monitor.forgetOrder()
        say(note)
        WKInterfaceDevice.current().play(.failure)
    }

    private func feel(_ cue: WatchGroupMonitor.Cue, _ group: WatchGroup?) {
        log.notice("cue \(String(describing: cue), privacy: .public)")
        switch cue {
        // One touch now would say that one camera rolls: the count comes in a few seconds.
        case .started: break
        case .rolling(let cameras): startTally(cameras)
        case .stopped:
            stopTally()
            WKInterfaceDevice.current().play(.stop)
        case .alarm(let text):
            say(text, onItsLine: true)
            startRinging(.alerts)
        case .warning(let text):
            // Words that are nowhere else on the screen are not covered by these, which are.
            if message == nil || messageIsOnItsLine {
                let onLines = group?.cameras.allSatisfy(\.fitsItsLine) ?? false
                say(text, onItsLine: onLines && group?.soundsUnrecorded != true)
            }
            WKInterfaceDevice.current().play(.directionDown)
        // Nothing is felt yet: it is said again with the touches of the start, if they are to come.
        case .advice(let text):
            say(text)
            advice = monitor.isCounting ? text : nil
        case .notStarted:
            say(WatchGroupCopy.notStarted)
            startRinging(.notStarted)
        case .stillRolling(let text):
            say(text)
            startRinging(.stillRolling)
        case .lost: startRinging(.lost)
        case .closed:
            say(WatchGroupCopy.closed)
            startRinging(.lost)
        }
    }

    /// One touch for each camera that rolls, far enough apart to be counted without looking.
    private func startTally(_ cameras: Int) {
        tally?.cancel()
        tally = Task { @MainActor [weak self] in
            for touch in 0..<cameras {
                if touch > 0 { try? await Task.sleep(for: .milliseconds(700)) }
                guard !Task.isCancelled else { return }
                WKInterfaceDevice.current().play(.start)
            }
            self?.tellAdvice()
            // Anything felt right after the last one would be one camera more.
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { self?.tally = nil }
        }
    }

    private func tellAdvice() {
        if let advice, monitor.isWatching { say(advice) }
        advice = nil
    }

    private func stopTally() {
        tally?.cancel()
        tally = nil
    }

    /// Three taps, repeated a few times until the trouble ends or the operator has seen it.
    private func startRinging(_ trouble: Trouble) {
        ring?.cancel()
        stopTally()
        ringing = trouble
        ring = Task { @MainActor [weak self] in
            for round in 0..<4 {
                if round > 0 { try? await Task.sleep(for: .seconds(8)) }
                for _ in 0..<3 {
                    guard !Task.isCancelled else { return }
                    WKInterfaceDevice.current().play(.notification)
                    try? await Task.sleep(for: .milliseconds(700))
                }
            }
            if !Task.isCancelled { self?.ringing = nil }
        }
    }

    private func silence() {
        ring?.cancel()
        ring = nil
        ringing = nil
    }

    // MARK: Whether it beeps

    /// One touch on purpose, before anything is recorded and only while the operator looks, so he
    /// can say whether it sounded.
    private func checkSilence(_ controller: WatchSessionController) {
        let group = controller.state?.group
        // The system's own question about notices goes first: it covers the screen.
        let looking = activeSeconds >= 3 && !asksNotifications && controller.isReachable
            && message == nil && ringing == nil && tally == nil && !monitor.isWatching
            && !monitor.hasOrder && !controller.isSendingCommand
        guard quiet.observe(group, looking: looking, at: Date()) else { return }
        log.notice("silence check")
        WKInterfaceDevice.current().play(.notification)
        keepQuiet()
    }

    public func answerSilence(sounded: Bool) {
        quiet.answer(sounded: sounded, at: Date())
        keepQuiet()
    }

    /// The same touch again, once the watch has been silenced.
    public func repeatSilence() {
        quiet.askAgain(at: Date())
        WKInterfaceDevice.current().play(.notification)
        keepQuiet()
    }

    private func keepQuiet() {
        guard let data = try? JSONEncoder().encode(quiet) else { return }
        UserDefaults.standard.set(data, forKey: Self.quietKey)
    }

    // MARK: Staying awake

    private func everySecond() {
        let now = Date()
        let active = WKApplication.shared().applicationState == .active
        activeSeconds = active ? activeSeconds + 1 : 0
        if active {
            awake.keepAwake()
            askForNotifications()
            // A glance is too short to swap one hour for the next.
            if activeSeconds >= 3 { awake.renewIfOld() }
        }
        // Nothing to watch and nobody looking: the watch may sleep.
        if active || isCurrent || monitor.isWatching {
            idleSince = nil
        } else {
            let since = idleSince ?? now
            idleSince = since
            if awake.isArmed, now.timeIntervalSince(since) > 300 { awake.end() }
        }
        // Also between takes: the wait may be longer than the hour, and it is guarded too.
        if hour.isDue(left: awake.remaining, inTake: monitor.isWatching, waiting: hearsCameras, at: now) {
            say(WatchGroupCopy.hourEnding)
            if ringing == nil, tally == nil { WKInterfaceDevice.current().play(.notification) }
        }
    }

    /// Without the session no haptic works with the arm down: watchOS itself has to say it.
    private func awakeLost(_ why: String, worked: Bool) {
        log.notice("awake lost \(why, privacy: .public)")
        // Between takes only an hour that ran out behind a lowered arm is worth a notice.
        let ranOut = worked && hearsCameras && WKApplication.shared().applicationState != .active
        guard monitor.isWatching || ranOut, !awake.isArmed else { return }
        let content = UNMutableNotificationContent()
        content.title = WatchGroupCopy.hourEnded
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(
                identifier: "awake", content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)))
    }

    /// Asked the first time the app is opened, not when the cameras appear: the question covers the
    /// screen. It waits for the session, which cannot start while the question is up.
    private func askForNotifications() {
        guard asksNotifications, awake.isArmed, !monitor.isWatching else { return }
        asksNotifications = false
        // Nobody can answer it on a simulated wrist, and it would cover every capture.
        #if !targetEnvironment(simulator)
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        #endif
    }
}
#endif
