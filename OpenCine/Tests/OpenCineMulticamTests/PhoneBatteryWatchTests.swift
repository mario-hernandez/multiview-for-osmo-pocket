import Foundation
import OpenCineMulticam
import Testing

/// This phone's battery: twenty and ten percent, once each, and only while nothing charges it.
@Suite struct PhoneBatteryWatchTests {
    private struct Phone {
        var watch = PhoneBatteryWatch()
        var now = Date(timeIntervalSince1970: 1_000)

        mutating func run(_ seconds: Int, _ percent: Int?, charging: Bool? = false) {
            for _ in 0..<seconds {
                watch.observe(TakePhone(batteryPercent: percent, charging: charging), at: now)
                now += 1
            }
        }
    }

    @Test func eachStepSpeaksOnce() {
        var phone = Phone()
        phone.run(30, 21)
        #expect(phone.watch.level == nil)
        phone.run(3, 20)
        #expect(phone.watch.level == 20)
        phone.watch.acknowledge()
        #expect(phone.watch.level == nil)
        for percent in [19, 21, 20, 18, 12, 11] { phone.run(5, percent) }
        #expect(phone.watch.level == nil)
        phone.run(3, 10)
        #expect(phone.watch.level == 10)
    }

    @Test func aChargerThatCannotKeepUpIsNoReasonToBeQuiet() {
        var phone = Phone()
        for percent in stride(from: 40, to: 20, by: -1) { phone.run(5, percent, charging: true) }
        #expect(phone.watch.level == nil)
        phone.run(5, 20, charging: true)
        #expect(phone.watch.level == 20)
        phone.watch.acknowledge()
        for percent in stride(from: 19, through: 10, by: -1) { phone.run(5, percent, charging: true) }
        #expect(phone.watch.level == 10)
        for percent in 11...14 { phone.run(5, percent, charging: true) }
        #expect(phone.watch.level == nil, "now it charges")
    }

    @Test func pluggedInOrUnknownItSaysNothing() {
        var phone = Phone()
        phone.run(30, 15, charging: true)
        #expect(phone.watch.level == nil)
        phone.run(5, 15)
        phone.run(1, 15, charging: true)
        phone.run(5, 15)
        #expect(phone.watch.level == nil, "a loose cable")
        phone.run(10, 15)
        #expect(phone.watch.level == 20)
        phone.run(1, 15, charging: true)
        #expect(phone.watch.level == nil, "a cable ends it without a tap")
        phone.run(20, 15, charging: nil)
        #expect(phone.watch.level == nil, "not known to be unplugged")
        phone.run(20, nil)
        #expect(phone.watch.level == nil)
        phone.watch.observe(nil, at: phone.now)
        #expect(phone.watch.level == nil)
    }
}
