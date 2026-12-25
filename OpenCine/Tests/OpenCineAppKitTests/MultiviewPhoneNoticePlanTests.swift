import Foundation
import OpenCineAppKit
import Testing

/// What iOS shows by itself: when, and in words that stay true while the app sleeps.
@Suite struct MultiviewPhoneNoticePlanTests {
    @Test func leavingATakeTellsThreeTimesSinceWhenNobodyLooks() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 3_600))
        let left = Date(timeIntervalSince1970: 20 * 3_600 + 14 * 60 + 59)
        let notices = MultiviewPhoneNoticePlan.away(since: left, in: zone)
        #expect(notices.map(\.after) == [20, 120, 300])
        #expect(Set(notices.map(\.title)) == ["I have not watched the cameras since 21:14"])
        #expect(Set(notices.map(\.body)) == ["Tap to go back"])
    }

    @Test func aPauseIsToldAtItsHourAndThreeTimesMore() {
        let notices = MultiviewPhoneNoticePlan.pause(minutes: 15)
        #expect(notices.map(\.after) == [900, 960, 1_020, 1_200])
        #expect(Set(notices.map(\.title)) == ["The 15 min pause is over"])
        #expect(MultiviewPhoneNoticePlan.pauseMinutes == [10, 15, 30])
    }

    @Test func aLengthIsNeverRoundedUp() {
        let lengths = [-3, 0, 59, 60, 119, 3_599, 3_600, 3_900].map(MultiviewPhoneNoticePlan.length)
        #expect(
            lengths == ["0 s", "0 s", "59 s", "1 min", "1 min", "59 min", "1 h 0 min", "1 h 5 min"])
    }
}
