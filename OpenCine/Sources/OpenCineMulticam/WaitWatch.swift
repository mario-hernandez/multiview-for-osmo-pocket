import Foundation
import OpenCineCore

/// The guard while nothing records: a camera that was ready and stops answering, or whose battery
/// runs low without charging. Found out now it has a remedy; at the press on Record, none.
///
/// Each camera speaks once of each in a wait. It only reads: it looks for no camera and sends
/// nothing. A camera the operator takes off the stage is not in the facts, so nothing is said of it.
public struct WaitWatch: Hashable, Sendable {
    public enum Cause: Hashable, Sendable, CaseIterable {
        case quiet, battery
    }

    public struct Warning: Hashable, Sendable {
        public let entry: MonitorEntryID
        public let cause: Cause
        /// When a quiet camera last spoke; nil for a battery.
        public let since: Date?

        public init(entry: MonitorEntryID, cause: Cause, since: Date? = nil) {
            self.entry = entry
            self.cause = cause
            self.since = since
        }
    }

    /// The charge the ready check already calls low.
    public static let lowBattery = TakeReadiness.lowBattery
    /// How long a camera must have been answering to count as ready.
    static let readyAfter: TimeInterval = 60
    /// Of silence, once its last word is old: a link that repairs itself is no news.
    static let quietAfter: TimeInterval = 24
    /// One report in the middle of a silence stays fresh for six seconds, and is not a camera that
    /// is back.
    static let backAfter: TimeInterval = 10
    /// A loose cable, or one odd reading, is no low battery.
    static let lowAfter: TimeInterval = 10
    /// Over this it has been charged, and may run low again.
    static let charged = lowBattery + 5

    private struct Camera: Hashable, Sendable {
        var answeredFor: TimeInterval = 0
        var quietFor: TimeInterval = 0
        var heardAt: Date?
        /// It has answered in this wait. One lost during the take has had its red alarm.
        var heard = false
        var quiet = false
        var quietSaid = false
        var lowFor: TimeInterval = 0
        var low = false
        var lowSaid = false
    }

    private var cameras: [MonitorEntryID: Camera] = [:]
    private var waiting = false
    private var lastAt: Date?
    /// What the operator should know now, in the order the cameras were read.
    public private(set) var warnings: [Warning] = []

    public init() {}

    /// Read it also during a take: that is when it learns which cameras answer.
    /// - Parameter waiting: no camera records, and none should.
    public mutating func observe(_ facts: [TakeFacts], waiting: Bool, at now: Date) {
        // A pause of the app is not time without an answer.
        let step = lastAt.map { min(max(0, now.timeIntervalSince($0)), 2) } ?? 0
        lastAt = now
        let present = Set(facts.map(\.entry))
        cameras = cameras.filter { present.contains($0.key) }
        if waiting != self.waiting {
            self.waiting = waiting
            for entry in Array(cameras.keys) {
                cameras[entry]?.heard = false
                cameras[entry]?.quiet = false
                cameras[entry]?.quietSaid = false
                cameras[entry]?.low = false
            }
        }
        for fact in facts {
            var camera = cameras[fact.entry] ?? Camera()
            if fact.isStale(at: now) {
                camera.quietFor += step
                if camera.quietFor >= Self.quietAfter {
                    if waiting, camera.heard, !camera.quietSaid,
                        camera.answeredFor >= Self.readyAfter
                    {
                        (camera.quiet, camera.quietSaid) = (true, true)
                    }
                    camera.answeredFor = 0
                }
            } else {
                camera.quietFor = 0
                camera.answeredFor += step
                if camera.quiet {
                    if camera.answeredFor >= Self.backAfter { camera.quiet = false }
                } else {
                    // While it is said to be quiet, the hour stays the one of its last real word.
                    camera.heardAt = fact.updatedAt
                }
                if waiting { camera.heard = true }
                follow(&camera, fact, step)
            }
            cameras[fact.entry] = camera
        }
        warnings = facts.flatMap { shown($0.entry) }
    }

    /// The operator has seen it: not said again in this wait.
    public mutating func acknowledge(_ entry: MonitorEntryID, _ cause: Cause) {
        switch cause {
        case .quiet: cameras[entry]?.quiet = false
        case .battery: cameras[entry]?.low = false
        }
        warnings.removeAll { $0.entry == entry && $0.cause == cause }
    }

    private func follow(_ camera: inout Camera, _ fact: TakeFacts, _ step: TimeInterval) {
        guard let percent = fact.batteryPercent else { return }
        if percent >= Self.charged { camera.lowSaid = false }
        guard fact.charging != true, percent < Self.lowBattery else {
            camera.lowFor = 0
            if fact.charging == true || percent >= Self.charged { camera.low = false }
            return
        }
        camera.lowFor += step
        // The take's own warnings start at twenty: from there on it has been told.
        if !waiting, percent <= (TakeForecast.batterySteps.first ?? 0) { camera.lowSaid = true }
        // Once until it is charged, also over several waits: ten songs are not ten warnings.
        if waiting, !camera.lowSaid, camera.lowFor >= Self.lowAfter,
            camera.answeredFor >= Self.readyAfter
        {
            (camera.low, camera.lowSaid) = (true, true)
        }
    }

    private func shown(_ entry: MonitorEntryID) -> [Warning] {
        guard let camera = cameras[entry] else { return [] }
        var shown: [Warning] = []
        if camera.quiet {
            shown.append(Warning(entry: entry, cause: .quiet, since: camera.heardAt))
        }
        if camera.low { shown.append(Warning(entry: entry, cause: .battery)) }
        return shown
    }
}
