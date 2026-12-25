import Foundation
import OpenCineCore
import OpenCineMulticam
import Testing

/// A camera that something moved during a take: only a jump from a place where it was still.
@Suite struct MovedWatchTests {
    /// One camera, one second at a time.
    private struct Shot {
        let entry = MonitorEntryID()
        var watch = MovedWatch()
        var second = 0
        var pan = 0.0
        var tilt = -2.0
        var zoom: Double? = 1
        var following: Bool?
        var driven: Bool? = false
        var recording = true
        /// Seconds of the last `run` at which it was told.
        var told: [Int] = []

        var now: Date { Date(timeIntervalSince1970: 1_000 + TimeInterval(second)) }
        var changes: [MovedWatch.Change] { watch.moved.map(\.change) }

        mutating func run(_ seconds: Int, _ change: (inout Shot, Int) -> Void = { _, _ in }) {
            told = []
            for index in 0..<seconds {
                second += 1
                change(&self, index)
                let before = watch.moved
                watch.observe(
                    [
                        TakeFacts(
                            entry: entry, letter: "A", name: "Wide", updatedAt: now,
                            recording: recording, zoom: zoom,
                            aim: .init(pan: pan, tilt: tilt, at: now), following: following,
                            drivenByApp: driven)
                    ], at: now)
                if !watch.moved.isEmpty, before.isEmpty { told.append(index) }
            }
        }
    }

    @Test func aJumpThatStaysIsToldInAFewSeconds() {
        var shot = Shot()
        shot.run(60)
        #expect(shot.changes.isEmpty)
        shot.pan = 8
        shot.run(10)
        #expect(shot.told == [3])
        #expect(shot.watch.moved == [.init(entry: shot.entry, change: .aim)])
        shot.run(130)
        #expect(shot.changes.isEmpty, "the new place is the good one now")
        shot.tilt = -9
        shot.run(10)
        #expect(shot.told == [3])
    }

    @Test func aKnockThatEndsWhereItBeganSaysNothing() {
        var shot = Shot()
        shot.run(60)
        shot.run(60) { shot, index in shot.pan = index % 20 < 2 ? 9 : 0 }
        #expect(shot.told.isEmpty)
        shot.pan = 3
        shot.run(20)
        #expect(shot.told.isEmpty, "less than the shot can bear")
    }

    @Test func aPlaceThatWandersIsFollowed() {
        var shot = Shot()
        shot.run(1_200) { shot, index in shot.pan = Double(index) * 0.05 }
        #expect(shot.told.isEmpty)
    }

    @Test func aCameraInTheHandOrThatFollowsSomebodySaysNothing() {
        var hand = Shot()
        hand.run(300) { shot, index in shot.pan = Double(index % 7) * 1.5 }
        #expect(hand.told.isEmpty, "it was never still")

        // Whether it follows is not known: still for a minute, and then it goes after somebody.
        var walk = Shot()
        walk.run(60)
        walk.run(20) { shot, _ in shot.pan += 3 }
        walk.run(20)
        #expect(walk.told.isEmpty, "a knock settles at once")

        var follows = Shot()
        follows.following = true
        follows.run(60)
        follows.pan = 20
        follows.run(20)
        #expect(follows.told.isEmpty)
        follows.following = false
        follows.run(20)
        follows.pan = 0
        follows.run(20)
        #expect(follows.told.isEmpty, "it has to be still again first")
    }

    @Test func theAppsOwnLiveViewSaysNothing() {
        var shot = Shot()
        shot.run(60)
        shot.driven = true
        shot.pan = 20
        shot.run(20)
        shot.driven = false
        shot.run(20)
        #expect(shot.told.isEmpty)
        shot.run(20)
        shot.pan = 0
        shot.run(10)
        #expect(shot.told == [3])
        shot.driven = true
        shot.run(1)
        #expect(shot.changes.isEmpty, "the operator is looking at it")
    }

    @Test func betweenTakesTheOperatorFramesTheShot() {
        var shot = Shot()
        shot.recording = false
        shot.run(60)
        shot.pan = 20
        shot.run(20)
        #expect(shot.told.isEmpty)
        shot.recording = true
        shot.run(60)
        shot.pan = 0
        shot.run(10)
        #expect(shot.told == [3])
        shot.recording = false
        shot.run(1)
        #expect(shot.changes.isEmpty)
    }

    @Test func aZoomThatChangesIsToldAndOneNotYetReportedIsNot() {
        var shot = Shot()
        shot.zoom = nil
        shot.run(40)
        shot.zoom = 1
        shot.run(40)
        #expect(shot.told.isEmpty)
        shot.zoom = 2
        shot.run(2)
        shot.zoom = 1
        shot.run(10)
        #expect(shot.told.isEmpty, "back in two seconds")
        shot.zoom = 2
        shot.run(10)
        #expect(shot.told == [3])
        #expect(shot.changes == [.zoom])
        shot.zoom = 1
        shot.run(40)
        #expect(shot.changes.isEmpty, "put back: nothing more to say")
    }

    @Test func putBackInItsPlaceItIsNotToldAgain() {
        var shot = Shot()
        shot.run(60)
        shot.pan = 10
        shot.run(40)
        #expect(shot.told == [3])
        shot.pan = 0.5
        shot.run(20)
        #expect(shot.changes.isEmpty)
    }

    @Test func halfATurnIsMeasuredTheShortWay() {
        var shot = Shot()
        shot.pan = 179.8
        shot.run(60)
        shot.pan = -179.8
        shot.run(20)
        #expect(shot.told.isEmpty)
    }

    @Test func whatHappenedWhileNobodyLookedIsNotGuessed() {
        var shot = Shot()
        shot.run(60)
        shot.second += 60
        shot.pan = 20
        shot.run(20)
        #expect(shot.told.isEmpty)
    }
}
