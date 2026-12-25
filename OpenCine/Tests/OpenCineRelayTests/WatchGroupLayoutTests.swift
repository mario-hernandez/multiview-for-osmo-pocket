import OpenCineRelay
import Testing

/// Three cameras, the button that stops them and the mark, added up on every watch.
@Suite(.inSpanish) struct WatchGroupLayoutTests {
    /// Screens in points, without the two points watchOS keeps on each side.
    private static let watches: [(name: String, width: Double, height: Double)] = [
        ("41 mm", 172, 215), ("42 mm", 183, 223), ("45 mm", 194, 242), ("46 mm", 204, 248),
        ("49 mm (Ultra 2)", 201, 251), ("49 mm (Ultra 3)", 207, 257),
    ]
    /// What the clock takes at the top, measured on a capture of the 46 mm watch. The smaller ones
    /// cannot take more, so counting it whole on all of them is the worst case.
    private static let clock = 60.5

    private func layout(
        _ watch: (name: String, width: Double, height: Double), cameras: Int = 3, marks: Bool = true,
        notice: Int = 0, buttons: Bool = true
    ) -> WatchGroupLayout {
        WatchGroupLayout(
            width: watch.width, height: watch.height - Self.clock, cameras: cameras, marks: marks,
            notice: notice, buttons: buttons)
    }

    @Test func threeCamerasTheStopAndTheMarkFitOnEveryWatch() {
        let words = [
            0, "B: ¿tarjeta <10 min?".count, WatchGroupCopy.lost.count, WatchGroupCopy.closed.count,
        ]
        for watch in Self.watches {
            for marks in [false, true] {
                for notice in words {
                    let place = "\(watch.name), marks \(marks), \(notice) letters"
                    let fit = layout(watch, marks: marks, notice: notice)
                    #expect(fit.total <= watch.height - Self.clock + 0.01, "\(place)")
                    #expect(fit.row >= 15, "\(place)")
                    #expect(fit.button >= 46, "\(place)")
                }
            }
            #expect(layout(watch).row >= 19, "\(watch.name): the names are read at a glance")
            #expect(layout(watch, cameras: 4).row >= 14, "\(watch.name), four cameras")
        }
    }

    @Test func markAndStopAreAtOppositeEndsAndDoNotMoveWithTheWords() {
        for watch in Self.watches {
            let quiet = layout(watch)
            // From the lowest point that marks, eight points under the button, to the stop.
            let stop = watch.height - Self.clock - WatchGroupLayout.bottom - quiet.button
            #expect(stop - (quiet.header + 8) >= 60, "\(watch.name): more than a finger between them")
            #expect(quiet.header >= 34)
            for notice in [20, 60, 120] {
                let said = layout(watch, notice: notice)
                #expect(said.header == quiet.header && said.button == quiet.button, "\(watch.name)")
            }
        }
    }

    @Test func theTimeFitsBesideTheMarkPastTheHour() {
        // Widths of the rounded digits and the colon, against their size.
        func width(_ digits: Double, _ colons: Double, _ size: Double) -> Double {
            (digits * 0.605 + colons * 0.25) * size
        }
        for watch in Self.watches {
            let room = watch.width - 2 * WatchGroupLayout.margin - WatchGroupLayout.markWidth
                - WatchGroupLayout.bell - 2 * WatchGroupLayout.headerGap
            #expect(width(4, 1, WatchGroupLayout.clock(width: watch.width, hours: false)) <= room, "\(watch.name)")
            #expect(width(5, 2, WatchGroupLayout.clock(width: watch.width, hours: true)) <= room, "\(watch.name)")
            // Between the last camera's stop and the end of the take it says "3 cámaras" there, some
            // 4.85 times its size wide, and may shrink to 0.6.
            #expect(4.85 * 22 * 0.6 <= room, "\(watch.name)")
        }
    }

    @Test func wordsCoverTheCamerasOnlyWhereTheyDoNotFitUnderThem() {
        let small = Self.watches[0], usual = Self.watches[3]
        #expect(!layout(usual, notice: 20).noticeCovers)
        #expect(!layout(usual, notice: WatchGroupCopy.lost.count).noticeCovers)
        #expect(layout(small, notice: WatchGroupCopy.lost.count).noticeCovers)
        #expect(layout(small, notice: 60).rows >= 3 * 14.5, "three lines of words fit in their place")
        #expect(!layout(small, notice: 20, buttons: false).noticeCovers, "a dimmed watch has room")
        #expect(layout(small, notice: 0).noticeLines == 0)
    }

    /// Before the first measure the screen has no size: nothing may be negative.
    @Test func noScreenIsNoLayoutAndNeverACrash() {
        let none = WatchGroupLayout(width: 0, height: 0, cameras: 3, marks: true, notice: 57)
        #expect(none.row == 0 && none.rows >= 0 && none.noticeLines <= 3)
        #expect(WatchGroupLayout(width: 204, height: 187.5, cameras: 0, marks: false, notice: 0).rows == 0)
        #expect(none.font(13) >= 1)
    }
}
