import Foundation

/// The group's screen in points, top to bottom: the take's time with the mark button, one line per
/// camera, a few words when there are any, and the button that stops them all. Between the smallest
/// watch and the largest there are some forty points, so what gives way is decided here, where a
/// test can add it up: first the cameras' lines get lower, then the words take their place for a
/// moment. The two buttons never move or shrink because of what is being said.
public struct WatchGroupLayout: Equatable, Sendable {
    public static let gap = 4.0
    public static let bottom = 4.0
    public static let margin = 8.0
    /// Fixed, so the number of a mark that has just been noted moves nothing.
    public static let markWidth = 62.0
    public static let bell = 12.0
    public static let headerGap = 6.0
    static let fullRow = 24.0
    /// Below this the names cannot be read at a glance.
    static let lowestRow = 15.0
    static let noticeLine = 14.5
    /// Width of a letter of the words, with the little they may shrink.
    static let noticeLetter = 5.6

    /// Height of the first line: as tall as the mark button when there is one.
    public let header: Double
    public let row: Double
    public let rowGap: Double
    /// Between the first line and the record button: what the cameras and the words share, and the
    /// place of the silence check while it asks.
    public let room: Double
    /// The place of the record button, square. Zero while the watch is dimmed: it shows none.
    public let button: Double
    public let noticeLines: Int
    /// The words do not fit under the cameras: they cover them while they last.
    public let noticeCovers: Bool
    private let cameras: Int

    /// - Parameters:
    ///   - width, height: from under the clock to the bottom edge of the screen.
    ///   - marks: the mark button is there.
    ///   - notice: how many letters there are to say.
    ///   - buttons: false while the watch is dimmed.
    public init(
        width: Double, height: Double, cameras: Int, marks: Bool, notice: Int, buttons: Bool = true
    ) {
        self.cameras = cameras
        header = marks ? 34 : 26
        button = !buttons ? 0 : height >= 175 ? 52 : 46
        rowGap = height >= 175 ? 3 : 2
        let count = Double(max(1, cameras))
        let gaps = rowGap * (count - 1)
        room = max(0, height - header - 2 * Self.gap - button - Self.bottom)
        let line = max(1, width - 2 * Self.margin)
        let lines = notice == 0 ? 0 : min(3, Int((Double(notice) * Self.noticeLetter / line).rounded(.up)))
        let words = lines == 0 ? 0 : Double(lines) * Self.noticeLine + Self.gap
        let beside = (room - words - gaps) / count
        noticeLines = lines
        noticeCovers = lines > 0 && beside < Self.lowestRow
        row = min(Self.fullRow, max(0, noticeCovers ? (room - gaps) / count : beside))
    }

    static let askedLine = 16.0
    /// The silence check's own buttons.
    public static let answer = 30.0
    /// The silence check: its words and its buttons under them.
    public static func question(lines: Int) -> Double { Double(lines) * askedLine + gap + answer }

    /// Height of the cameras' block.
    public var rows: Double {
        cameras == 0 ? 0 : row * Double(cameras) + rowGap * Double(cameras - 1)
    }

    /// Everything, down to the edge of the screen.
    public var total: Double {
        let words = noticeLines == 0 || noticeCovers ? 0 : Double(noticeLines) * Self.noticeLine + Self.gap
        return header + Self.gap + rows + words + Self.gap + button + Self.bottom
    }

    /// Letters shrink with their line.
    public func font(_ full: Double) -> Double { (full * min(1, (row + 2) / Self.fullRow)).rounded(.down) }

    /// The take's time: past the hour it needs two more digits, and a narrow watch has no room
    /// for them beside the mark button.
    public static func clock(width: Double, hours: Bool) -> Double { hours && width < 180 ? 19 : 22 }
}
