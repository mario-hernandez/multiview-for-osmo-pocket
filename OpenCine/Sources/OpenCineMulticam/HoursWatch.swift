import Foundation
import OpenCineCore

/// When to say, during a take, that a camera will not reach the end planned for it. Somebody else
/// works out the hours; this only decides that it is worth saying: once per camera and take, and
/// never for an estimate that comes and goes. It reads, and never sends anything.
public struct HoursWatch: Hashable, Sendable {
    /// What a camera runs out of first.
    public typealias Limit = TakeForecast.Cause

    public struct Short: Hashable, Sendable {
        public let entry: MonitorEntryID
        public let limit: Limit
        public let until: Date

        public init(entry: MonitorEntryID, limit: Limit, until: Date) {
            self.entry = entry
            self.limit = limit
            self.until = until
        }
    }

    /// The question before the take has just said it, and a song ends before the hour matters:
    /// only a take that goes on hears it. What runs out sooner has its own warnings (`TakeForecast`).
    public static let saysAfter: TimeInterval = 5 * 60
    /// How long the estimate must hold to be said, and to be taken back.
    static let confirmedAfter: TimeInterval = 10
    static let clearedAfter: TimeInterval = 30
    /// The hour is said in these steps, always towards the earlier one.
    static let step: TimeInterval = 5 * 60

    private struct Camera: Hashable, Sendable {
        var shortSince: Date?
        var enoughSince: Date?
        var said: Short?
        /// Seen, taken back, or told better by another warning: nothing more in this take.
        var over = false
    }

    private var cameras: [MonitorEntryID: Camera] = [:]
    /// What the operator should know now, in the order the cameras were read.
    public private(set) var warnings: [Short] = []

    public init() {}

    /// - Parameters:
    ///   - short: the cameras that will not reach the planned end, worked out this second.
    ///   - facts: every camera on the stage.
    ///   - taken: how long the take has been running.
    ///   - forecast: the card and battery warnings of the same second.
    public mutating func observe(
        _ short: [Short], facts: [TakeFacts], taken: TimeInterval,
        forecast: [TakeForecast.Warning] = [], at now: Date
    ) {
        let present = Set(facts.map(\.entry))
        cameras = cameras.filter { present.contains($0.key) }
        for fact in facts {
            var camera = cameras[fact.entry] ?? Camera()
            guard !camera.over else { continue }
            let mine = short.first { $0.entry == fact.entry }
            if let mine {
                camera.enoughSince = nil
                let since = camera.shortSince ?? now
                camera.shortSince = since
                if let said = camera.said, said.limit == mine.limit {
                    // An estimate that breathes must not move the hour back and forth.
                    camera.said = Self.rounded(mine, atMost: said.until)
                } else if camera.said != nil
                    || (taken >= Self.saysAfter
                        && now.timeIntervalSince(since) >= Self.confirmedAfter)
                {
                    camera.said = Self.rounded(mine)
                }
            } else if !fact.isStale(at: now) {
                camera.shortSince = nil
                if camera.said != nil {
                    let since = camera.enoughSince ?? now
                    camera.enoughSince = since
                    if now.timeIntervalSince(since) >= Self.clearedAfter { camera.over = true }
                }
            }
            if let limit = camera.said?.limit ?? mine?.limit,
                forecast.contains(where: { $0.entry == fact.entry && $0.cause == limit })
            {
                // The minutes or the percentage left say more than the hour.
                camera.over = true
            }
            if camera.over { camera.said = nil }
            cameras[fact.entry] = camera
        }
        warnings = facts.compactMap { cameras[$0.entry]?.said }
    }

    /// The operator has seen it: not said again in this take.
    public mutating func acknowledge(_ entry: MonitorEntryID) {
        cameras[entry, default: Camera()].over = true
        cameras[entry]?.said = nil
        warnings.removeAll { $0.entry == entry }
    }

    private static func rounded(_ short: Short, atMost limit: Date = .distantFuture) -> Short {
        let seconds = (short.until.timeIntervalSince1970 / step).rounded(.down) * step
        return Short(
            entry: short.entry, limit: short.limit,
            until: min(limit, Date(timeIntervalSince1970: seconds)))
    }
}
