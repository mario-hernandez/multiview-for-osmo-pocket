import Foundation

/// The battery of the phone that carries the stage: 20 and 10 percent, once each, and only while
/// it is known to be unplugged, or to go down with a charger that is too weak. Without the phone
/// the cameras go on recording, and nobody watches them.
public struct PhoneBatteryWatch: Hashable, Sendable {
    /// Percent left, loosest first.
    public static let steps = [20, 10]
    /// A loose cable must not make the warning come and go.
    static let unpluggedAfter: TimeInterval = 10

    private var battery = WarningSteps()
    private var charge = ChargeTrend()
    private var unpluggedAt: Date?
    private var unplugged = false

    public init() {}

    /// The step to tell now; nil while there is nothing to say.
    public var level: Int? {
        (unplugged || charge.falls) && !battery.dismissed ? battery.reached : nil
    }

    /// Read it also between takes: what was seen in one song is not news in the next.
    public mutating func observe(_ phone: TakePhone?, at now: Date) {
        guard let percent = phone?.batteryPercent, let charging = phone?.charging else {
            // It does not say: nothing to warn of.
            (unpluggedAt, unplugged, charge) = (nil, false, ChargeTrend())
            return
        }
        battery.read(Double(percent), steps: Self.steps, at: now)
        if charging {
            unpluggedAt = nil
            charge.read(percent)
        } else if unpluggedAt == nil {
            unpluggedAt = now
        }
        unplugged = unpluggedAt.map { now.timeIntervalSince($0) >= Self.unpluggedAfter } ?? false
        if unplugged { charge = ChargeTrend() }
    }

    /// The operator has seen it: quiet until the next, tighter step.
    public mutating func acknowledge() { battery.dismissed = true }
}
