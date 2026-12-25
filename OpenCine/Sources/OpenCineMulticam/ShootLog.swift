import Foundation
import OpenCineCore

// The shoot's report: takes, stretches per camera, incidents, marks. `ShootReport` is the file
// (`parte-v1.json`, the contract with the Mac's tool); `ShootLog` writes it from what the cameras
// say. Neither sends anything to a camera, and no network name, password or serial number is in it.

// MARK: The file

/// A moment as the report writes it: to the millisecond, with the offset of the place.
public struct ShootMoment: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    /// Since 1970.
    public let milliseconds: Int64
    /// Seconds east of Greenwich, there and then.
    public let offset: Int

    public init(_ date: Date, in zone: TimeZone = .current) {
        milliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded())
        offset = zone.secondsFromGMT(for: date)
    }

    /// `2026-12-23T18:40:12.345+01:00`; also without fractions, or with a `Z`.
    public init?(_ text: String) {
        let halves = text.split(separator: "T")
        guard halves.count == 2 else { return nil }
        let day = halves[0].split(separator: "-").compactMap { Int($0) }
        var clock = halves[1]
        var east = 0
        if clock.last == "Z" {
            clock.removeLast()
        } else if let sign = clock.lastIndex(where: { $0 == "+" || $0 == "-" }) {
            let parts = clock[clock.index(after: sign)...].split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            east = (parts[0] * 3600 + parts[1] * 60) * (clock[sign] == "-" ? -1 : 1)
            clock = clock[..<sign]
        } else {
            return nil
        }
        let fraction = clock.split(separator: ".")
        let time = (fraction.first ?? "").split(separator: ":").compactMap { Int($0) }
        let decimals = fraction.count > 1 ? Int("\(fraction[1])000".prefix(3)) : 0
        guard day.count == 3, time.count == 3, let thousandths = decimals,
            let whole = Self.calendar.date(
                from: DateComponents(
                    year: day[0], month: day[1], day: day[2], hour: time[0], minute: time[1],
                    second: time[2]))
        else { return nil }
        milliseconds =
            Int64(whole.timeIntervalSince1970.rounded()) * 1000 + Int64(thousandths)
            - Int64(east) * 1000
        offset = east
    }

    public var date: Date { Date(timeIntervalSince1970: Double(milliseconds) / 1000) }

    public var description: String {
        let local = milliseconds + Int64(offset) * 1000
        let thousandths = ((local % 1000) + 1000) % 1000
        let whole = Date(timeIntervalSince1970: Double((local - thousandths) / 1000))
        let parts = Self.calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: whole)
        let minutes = abs(offset) / 60
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03d", parts.year ?? 0, parts.month ?? 0,
            parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0, Int(thousandths))
            + (offset < 0 ? "-" : "+")
            + String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// `2026-12-23`, in the place's own time.
    public var day: String { String(description.prefix(10)) }
    /// `18:40:12`, in the place's own time.
    public var clock: String { String(description.dropFirst(11).prefix(8)) }

    public static func < (a: Self, b: Self) -> Bool {
        (a.milliseconds, a.offset) < (b.milliseconds, b.offset)
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let moment = Self(text) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "not a moment: \(text)"))
        }
        self = moment
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(description)
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
}

/// One shoot, as `parte-v1.json` holds it. The names on disk are the contract's, in Spanish. What
/// is not known is written as `null`, never as a zero; a field added later is left out instead, so
/// that a report from before goes in and out unchanged.
public struct ShootReport: Hashable, Sendable, Codable, Identifiable {
    public static let format = "multiview-take-log"
    public static let version = 1

    /// The app's version.
    public var app: String
    public var created: ShootMoment
    /// The time zone's name.
    public var zone: String
    public let id: UUID
    public var takes: [Take]

    public init(app: String, created: ShootMoment, zone: String, id: UUID = UUID(), takes: [Take] = []) {
        self.app = app
        self.created = created
        self.zone = zone
        self.id = id
        self.takes = takes
    }

    public struct Take: Hashable, Sendable, Codable {
        public var number: Int
        public var start: ShootMoment
        /// Nil while it runs, and when nobody saw it end.
        public var end: ShootMoment?
        /// The app finished writing it. False: it runs, or the app was closed while it did.
        public var closed: Bool
        public var cameras: [Camera] = []
        public var incidents: [Incident] = []
        public var marks: [Mark] = []
        public var health: [Health] = []

        public init(number: Int, start: ShootMoment, end: ShootMoment? = nil, closed: Bool = false) {
            self.number = number
            self.start = start
            self.end = end
            self.closed = closed
        }

        public var seconds: TimeInterval? {
            end.map { TimeInterval($0.milliseconds - start.milliseconds) / 1000 }
        }

        /// The last thing it knows happened.
        public var lastMoment: ShootMoment {
            var moments = [start]
            if let end { moments.append(end) }
            for stretch in cameras.flatMap(\.stretches) { moments.append(stretch.end ?? stretch.start) }
            moments += incidents.map(\.at)
            moments += marks.map(\.at)
            moments += health.map(\.at)
            return moments.max() ?? start
        }

        enum CodingKeys: String, CodingKey {
            case number = "numero", start = "inicio", end = "fin", closed = "cerrada"
            case cameras = "camaras", incidents = "incidencias", marks = "marcas", health = "salud"
        }

        public func encode(to encoder: Encoder) throws {
            var file = encoder.container(keyedBy: CodingKeys.self)
            try file.encode(number, forKey: .number)
            try file.encode(start, forKey: .start)
            try file.encode(end, forKey: .end)
            try file.encode(closed, forKey: .closed)
            try file.encode(cameras, forKey: .cameras)
            try file.encode(incidents, forKey: .incidents)
            try file.encode(marks, forKey: .marks)
            try file.encode(health, forKey: .health)
        }
    }

    public struct Camera: Hashable, Sendable, Codable {
        /// The letter it had when it joined the take.
        public var letter: String
        public var name: String
        public var model: String?
        /// Empty for a camera that was asked to roll and never did.
        public var stretches: [Stretch] = []
        public var startSheet: Sheet?
        /// Nil while it rolls.
        public var endSheet: Sheet?
        /// What the take took from its card, by the free space it reported before and after. Nil when
        /// that could not be followed, and in reports from before the app wrote it down.
        public var savedBytes: UInt64?

        public init(letter: String, name: String, model: String? = nil, startSheet: Sheet? = nil) {
            self.letter = letter
            self.name = name
            self.model = model
            self.startSheet = startSheet
        }

        /// How long it recorded; nil when the end of a stretch is not known.
        public var seconds: TimeInterval? {
            stretches.reduce(TimeInterval?(0)) { total, stretch in
                guard let total, let seconds = stretch.seconds else { return nil }
                return total + seconds
            }
        }

        enum CodingKeys: String, CodingKey {
            case letter = "letra", name = "nombre", model = "modelo", stretches = "tramos"
            case startSheet = "ficha_inicio", endSheet = "ficha_fin"
            case savedBytes = "guardado_bytes"
        }

        public func encode(to encoder: Encoder) throws {
            var file = encoder.container(keyedBy: CodingKeys.self)
            try file.encode(letter, forKey: .letter)
            try file.encode(name, forKey: .name)
            try file.encode(model, forKey: .model)
            try file.encode(stretches, forKey: .stretches)
            try file.encode(startSheet, forKey: .startSheet)
            try file.encode(endSheet, forKey: .endSheet)
            try file.encodeIfPresent(savedBytes, forKey: .savedBytes)
        }
    }

    public enum Ending: String, Hashable, Sendable, Codable {
        /// The operator asked it to stop.
        case order = "orden"
        case itself = "sola"
        /// It still runs, or nobody saw it stop.
        case unknown = "desconocido"
    }

    /// One camera rolling without a break.
    public struct Stretch: Hashable, Sendable, Codable {
        public var start: ShootMoment
        public var end: ShootMoment?
        public var ending: Ending
        /// The camera's own clock. It reaches the phone with its status, so it is approximate.
        public var startCode: String?
        public var endCode: String?

        public init(
            start: ShootMoment, end: ShootMoment? = nil, ending: Ending = .unknown,
            startCode: String? = nil, endCode: String? = nil
        ) {
            self.start = start
            self.end = end
            self.ending = ending
            self.startCode = startCode
            self.endCode = endCode
        }

        public var seconds: TimeInterval? {
            end.map { TimeInterval($0.milliseconds - start.milliseconds) / 1000 }
        }

        enum CodingKeys: String, CodingKey {
            case start = "inicio", end = "fin", ending = "fin_motivo"
            case startCode = "codigo_inicio", endCode = "codigo_fin"
        }

        public func encode(to encoder: Encoder) throws {
            var file = encoder.container(keyedBy: CodingKeys.self)
            try file.encode(start, forKey: .start)
            try file.encode(end, forKey: .end)
            try file.encode(ending, forKey: .ending)
            try file.encode(startCode, forKey: .startCode)
            try file.encode(endCode, forKey: .endCode)
        }
    }

    /// How a camera was set, from its own report.
    public struct Sheet: Hashable, Sendable, Codable {
        public var mode: String?
        public var resolution: String?
        public var fps: Int?
        public var vertical: Bool?
        public var color: String?
        /// `auto`, or the temperature (`5600K`).
        public var balance: String?
        public var iso: Int?
        /// N of a 1/N shutter.
        public var shutter: Int?
        /// `auto` or `manual`.
        public var exposure: String?
        public var lens: String?
        public var battery: Int?
        public var cardSeconds: Int?

        /// Nil when the camera has gone quiet: old values are not how it is set now.
        public init?(_ facts: TakeFacts, at now: Date) {
            guard !facts.isStale(at: now) else { return nil }
            mode = facts.mode.map {
                switch $0 {
                case .video: "video"
                case .slowMotion: "camara_lenta"
                case .timelapse: "timelapse"
                case .hyperlapse: "hyperlapse"
                case .photo: "foto"
                case .other: "otro"
                }
            }
            resolution = facts.resolution
            fps = facts.fps
            vertical = facts.vertical
            color = facts.color
            balance = facts.balance.map {
                switch $0 {
                case .auto: "auto"
                case .kelvin(let kelvin, _): "\(kelvin)K"
                }
            }
            iso = facts.iso
            shutter = facts.shutter
            exposure = facts.exposure.map { $0 == .auto ? "auto" : "manual" }
            lens = facts.lens?.replacingOccurrences(of: "×", with: "x")
            battery = facts.batteryPercent
            cardSeconds = facts.cardSeconds
        }

        enum CodingKeys: String, CodingKey {
            case mode = "modo", resolution = "resolucion", fps, vertical, color, balance, iso
            case shutter = "obturador", exposure = "exposicion", lens = "lente"
            case battery = "bateria", cardSeconds = "tarjeta_s"
        }

        public func encode(to encoder: Encoder) throws {
            var file = encoder.container(keyedBy: CodingKeys.self)
            try file.encode(mode, forKey: .mode)
            try file.encode(resolution, forKey: .resolution)
            try file.encode(fps, forKey: .fps)
            try file.encode(vertical, forKey: .vertical)
            try file.encode(color, forKey: .color)
            try file.encode(balance, forKey: .balance)
            try file.encode(iso, forKey: .iso)
            try file.encode(shutter, forKey: .shutter)
            try file.encode(exposure, forKey: .exposure)
            try file.encode(lens, forKey: .lens)
            try file.encode(battery, forKey: .battery)
            try file.encode(cardSeconds, forKey: .cardSeconds)
        }
    }

    public struct Incident: Hashable, Sendable, Codable {
        public enum Kind: String, Hashable, Sendable, Codable {
            case stopped = "parada", notStarted = "no_arranco", silent = "sin_respuesta"
            case back = "volvio", card = "tarjeta", battery = "bateria", noSound = "sin_sonido"
            /// The phone was not looking.
            case unseen = "sin_datos"
            /// Its card or its battery may not reach the end of the take.
            case hours = "no_llega"
            /// It was still, and something moved it.
            case moved = "movida"
        }

        public var at: ShootMoment
        /// Nil: it is the phone's, not one camera's.
        public var letter: String?
        public var kind: Kind
        /// In the phone's language when it was written: read `kind`, not this text.
        public var text: String

        public init(at: ShootMoment, letter: String?, kind: Kind, text: String) {
            self.at = at
            self.letter = letter
            self.kind = kind
            self.text = text
        }

        enum CodingKeys: String, CodingKey {
            case at = "hora", letter = "letra", kind = "tipo", text = "texto"
        }

        public func encode(to encoder: Encoder) throws {
            var file = encoder.container(keyedBy: CodingKeys.self)
            try file.encode(at, forKey: .at)
            try file.encode(letter, forKey: .letter)
            try file.encode(kind, forKey: .kind)
            try file.encode(text, forKey: .text)
        }
    }

    public struct Mark: Hashable, Sendable, Codable {
        public enum Origin: String, Hashable, Sendable, Codable {
            case watch = "reloj", phone = "iphone"
        }

        public var at: ShootMoment
        public var origin: Origin
        public var note: String
        /// The camera shown large when it was made; nil when none was.
        public var largeCamera: String?

        public init(at: ShootMoment, origin: Origin, note: String = "", largeCamera: String? = nil) {
            self.at = at
            self.origin = origin
            self.note = note
            self.largeCamera = largeCamera
        }

        enum CodingKeys: String, CodingKey {
            case at = "hora", origin = "origen", note = "nota", largeCamera = "camara_en_grande"
        }

        public func encode(to encoder: Encoder) throws {
            var file = encoder.container(keyedBy: CodingKeys.self)
            try file.encode(at, forKey: .at)
            try file.encode(origin, forKey: .origin)
            try file.encode(note, forKey: .note)
            try file.encode(largeCamera, forKey: .largeCamera)
        }
    }

    /// Once a minute of a take.
    public struct Health: Hashable, Sendable, Codable {
        public struct Camera: Hashable, Sendable, Codable {
            public var letter: String
            /// Its live picture was arriving.
            public var picture: Bool?
            public var battery: Int?
            public var cardSeconds: Int?

            public init(letter: String, picture: Bool?, battery: Int?, cardSeconds: Int?) {
                self.letter = letter
                self.picture = picture
                self.battery = battery
                self.cardSeconds = cardSeconds
            }

            enum CodingKeys: String, CodingKey {
                case letter = "letra", picture = "imagen", battery = "bateria"
                case cardSeconds = "tarjeta_s"
            }

            public func encode(to encoder: Encoder) throws {
                var file = encoder.container(keyedBy: CodingKeys.self)
                try file.encode(letter, forKey: .letter)
                try file.encode(picture, forKey: .picture)
                try file.encode(battery, forKey: .battery)
                try file.encode(cardSeconds, forKey: .cardSeconds)
            }
        }

        public struct Phone: Hashable, Sendable, Codable {
            public enum Heat: String, Hashable, Sendable, Codable {
                case normal, warm = "algo", hot = "alto", critical = "critico"
            }

            public var heat: Heat?
            public var battery: Int?

            public init(_ phone: TakePhone) {
                heat = phone.heat.map { state -> Heat in
                    switch state {
                    case .normal: .normal
                    case .warm: .warm
                    case .hot: .hot
                    case .critical: .critical
                    }
                }
                battery = phone.batteryPercent
            }

            enum CodingKeys: String, CodingKey { case heat = "calor", battery = "bateria" }

            public func encode(to encoder: Encoder) throws {
                var file = encoder.container(keyedBy: CodingKeys.self)
                try file.encode(heat, forKey: .heat)
                try file.encode(battery, forKey: .battery)
            }
        }

        public var at: ShootMoment
        public var cameras: [Camera]
        public var phone: Phone?

        public init(at: ShootMoment, cameras: [Camera], phone: Phone?) {
            self.at = at
            self.cameras = cameras
            self.phone = phone
        }

        enum CodingKeys: String, CodingKey { case at = "hora", cameras = "camaras", phone = "iphone" }

        public func encode(to encoder: Encoder) throws {
            var file = encoder.container(keyedBy: CodingKeys.self)
            try file.encode(at, forKey: .at)
            try file.encode(cameras, forKey: .cameras)
            try file.encode(phone, forKey: .phone)
        }
    }

    enum CodingKeys: String, CodingKey {
        case format = "formato", version, app, created = "creado", zone = "zona", id = "rodaje"
        case takes = "tomas"
    }

    public init(from decoder: Decoder) throws {
        let file = try decoder.container(keyedBy: CodingKeys.self)
        guard try file.decode(String.self, forKey: .format) == Self.format else {
            throw DecodingError.dataCorruptedError(
                forKey: .format, in: file, debugDescription: "not a shoot report")
        }
        guard try file.decode(Int.self, forKey: .version) == Self.version else {
            throw DecodingError.dataCorruptedError(
                forKey: .version, in: file, debugDescription: "another version of the report")
        }
        app = try file.decode(String.self, forKey: .app)
        created = try file.decode(ShootMoment.self, forKey: .created)
        zone = try file.decode(String.self, forKey: .zone)
        id = try file.decode(UUID.self, forKey: .id)
        takes = try file.decode([Take].self, forKey: .takes)
    }

    public func encode(to encoder: Encoder) throws {
        var file = encoder.container(keyedBy: CodingKeys.self)
        try file.encode(Self.format, forKey: .format)
        try file.encode(Self.version, forKey: .version)
        try file.encode(app, forKey: .app)
        try file.encode(created, forKey: .created)
        try file.encode(zone, forKey: .zone)
        try file.encode(id, forKey: .id)
        try file.encode(takes, forKey: .takes)
    }

    /// `12:41`, or `1:12:41`.
    public static func length(_ seconds: TimeInterval) -> String {
        let whole = Int(max(0, seconds))
        let rest = String(format: "%02d", whole % 60)
        return whole >= 3600
            ? "\(whole / 3600):\(String(format: "%02d", whole / 60 % 60)):\(rest)"
            : "\(whole / 60):\(rest)"
    }

    /// `49 GB`, `6.2 GB` or `380 MB`, a thousand at a time, as cards are sold and the Mac counts.
    public static func size(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_000_000_000
        if gigabytes < 0.95 { return "\(Int((gigabytes * 1000).rounded())) MB" }
        return gigabytes < 9.95
            ? "\(gigabytes.formatted(.number.precision(.fractionLength(1)))) GB"
            : "\(Int(gigabytes.rounded())) GB"
    }

    /// `2026-12-23_1840_6F1C`: by date on disk, and never two shoots with one name.
    public var fileName: String {
        "\(created.day)_\(created.clock.prefix(5).filter { $0 != ":" })_\(id.uuidString.prefix(4))"
    }

    public init(json: Data) throws { self = try JSONDecoder().decode(Self.self, from: json) }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

// MARK: The names of the marks

/// The names are put right after the shoot. A mark is told by its take, its hour and where it was
/// pressed: that does not change while the report goes on being written.
extension ShootReport {
    public struct MarkID: Hashable, Sendable {
        public let take: Int
        public let at: ShootMoment
        public let origin: Mark.Origin

        public init(take: Int, at: ShootMoment, origin: Mark.Origin) {
            self.take = take
            self.at = at
            self.origin = origin
        }
    }

    /// Every mark's name, also the empty ones.
    public var markNames: [MarkID: String] {
        Dictionary(
            takes.flatMap { take in
                take.marks.map { (MarkID(take: take.number, at: $0.at, origin: $0.origin), $0.note) }
            }, uniquingKeysWith: { first, _ in first })
    }

    /// Gives those marks those names; the rest keep theirs.
    public mutating func nameMarks(_ names: [MarkID: String]) {
        for take in takes.indices {
            for mark in takes[take].marks.indices {
                let known = takes[take].marks[mark]
                let id = MarkID(take: takes[take].number, at: known.at, origin: known.origin)
                if let name = names[id], name != known.note { takes[take].marks[mark].note = name }
            }
        }
    }

    /// `mark` was one press too many: it stays without a name, and from there on every name goes to
    /// the mark after, across the takes too.
    public mutating func pushMarkNames(from mark: MarkID) {
        shiftMarkNames(from: mark) { [""] + $0.dropLast() }
    }

    /// The name of `mark` was skipped: from there on every name goes to the mark before, across the
    /// takes too, and the last one is left without.
    public mutating func pullMarkNames(from mark: MarkID) {
        shiftMarkNames(from: mark) { $0.dropFirst() + [""] }
    }

    private mutating func shiftMarkNames(from mark: MarkID, _ shift: ([String]) -> [String]) {
        let all = takes.flatMap { take in
            take.marks.map { MarkID(take: take.number, at: $0.at, origin: $0.origin) }
        }
        guard let first = all.firstIndex(of: mark) else { return }
        let ids = all[first...]
        let names = shift(Array(takes.flatMap(\.marks).map(\.note)[first...]))
        nameMarks(Dictionary(zip(ids, names), uniquingKeysWith: { first, _ in first }))
    }
}

// MARK: The writer

/// Writes the report of a shoot from the cameras' own reports. A take opens when the first camera
/// rolls and closes when the last one stops. Hours come from the report that changed, never from
/// the second in which it was read; an end nobody saw stays unknown.
public struct ShootLog: Sendable {
    /// After this long without a take, the next one belongs to another shoot.
    public static let newShootAfter: TimeInterval = 4 * 3600
    /// A take waits this long for its lost cameras, as long as the stage looks for them.
    public static let waitsForLost: TimeInterval = 600
    /// The watch's own limits (`RecordWatch`): older reports are silence, and a single idle one is
    /// not a stop.
    private static let silence = TakeFacts.staleAfter
    private static let oddReport: TimeInterval = 1
    /// How long after a camera is found rolling its count of the clip is read. The first moment
    /// does not count: the number that is there may still be the one from before.
    private static let countArrives: ClosedRange<TimeInterval> = 0.5...5
    /// Stands until the phone looks again, which says from when to when it did not.
    private static var lookedAway: String { say(lookedAwayWords[0], lookedAwayWords[1]) }
    private static let lookedAwayWords = ["The iPhone has stopped looking", "El iPhone ha dejado de mirar"]
    private static func say(_ english: String, _ spanish: String) -> String { OperatorWords.say(english, spanish) }

    /// A warning the operator was given during the take.
    public struct Warning: Hashable, Sendable {
        public enum Cause: Hashable, Sendable {
            case card, battery, noSound
            /// It may not last until the end of the take.
            case hours
            /// Something moved it. The report alone says it: the operator is not warned.
            case moved
        }

        public let entry: MonitorEntryID
        public let cause: Cause
        /// Minutes of card or percent of battery.
        public let level: Int?
        /// The app worked it out; the camera did not say it.
        public let estimated: Bool

        public init(entry: MonitorEntryID, cause: Cause, level: Int? = nil, estimated: Bool = false) {
            self.entry = entry
            self.cause = cause
            self.level = level
            self.estimated = estimated
        }
    }

    /// One second of the stage: everything the report reads.
    public struct Second: Sendable {
        public var at: Date
        public var facts: [TakeFacts]
        public var readings: [RecordWatch.Reading]
        /// False while the app cannot hear the cameras: their silence means nothing.
        public var hearing: Bool
        public var phone: TakePhone?
        public var alerts: [RecordWatch.Alert]
        public var warnings: [Warning]

        public init(
            at: Date, facts: [TakeFacts], readings: [RecordWatch.Reading], hearing: Bool = true,
            phone: TakePhone? = nil, alerts: [RecordWatch.Alert] = [], warnings: [Warning] = []
        ) {
            self.at = at
            self.facts = facts
            self.readings = readings
            self.hearing = hearing
            self.phone = phone
            self.alerts = alerts
            self.warnings = warnings
        }
    }

    /// A mark as the operator is told of it.
    public struct Marked: Hashable, Sendable {
        public let take: Int
        /// Its place in the take, from 1.
        public let number: Int
        /// How far into the take it is.
        public let seconds: Int
        /// The name it got from the run sheet; empty without one.
        public let name: String
        /// False for a press that was already noted.
        public let isNew: Bool
    }

    /// The camera's own count of the clip it records, in seconds. Asked only when nobody saw the
    /// clip begin.
    public typealias ClipSeconds = (MonitorEntryID) -> Int?

    /// A camera inside the open take. Its letter there does not change if the tiles are reordered.
    private struct Key: Hashable {
        let letter: String
        let name: String
        var spoken: String { "\(letter) · \(name)" }
    }

    /// The first idle report after rolling.
    private struct Idle {
        let at: Date
        let code: String?
        let sheet: ShootReport.Sheet?
    }

    /// A camera found rolling that nobody saw start.
    private struct Found {
        let at: Date
        /// When it was last known to roll, if its stretch was already open.
        let before: Date?
    }

    /// What is known of the camera on one tile.
    private struct Heard {
        let name: String
        var recording: Bool?
        var at: Date?
        /// Its place in the open take; nil until it takes part.
        var key: Key?
        /// Its stretch runs, and this is the last report that said so.
        var rolledAt: Date?
        var idle: Idle?
        /// Its own count has not yet said which clip this is.
        var found: Found?
        /// It stopped by itself, or never started: rolling again is news.
        var trouble = false
        /// Written down as not answering.
        var silent = false
    }

    /// A camera of the open take on no tile now, whose stretch nobody saw end.
    private struct Stray {
        let key: Key
        let rolledAt: Date
        let silent: Bool
    }

    private struct Order {
        let direction: RecordDirection
        let at: Date
    }

    private struct Warned: Hashable {
        let entry: MonitorEntryID
        let cause: Warning.Cause
        let level: Int?
    }

    /// The shoot being written; nil until its first take.
    public private(set) var report: ShootReport?
    /// Goes up with every change worth keeping on disk.
    public private(set) var revision = 0

    private let app: String
    private let zone: TimeZone
    /// The last take of the report is still open.
    private var open = false
    /// It was open when the app last closed, and no camera of it has rolled since.
    private var restored = false
    private var heard: [MonitorEntryID: Heard] = [:]
    private var strays: [Stray] = []
    private var orders: [MonitorEntryID: Order] = [:]
    private var ordersBefore: [MonitorEntryID: Order] = [:]
    private var heardAt: Date?
    /// Since when nobody looks.
    private var gapFrom: Date?
    /// Since when no camera of the open take is known to roll.
    private var aloneSince: Date?
    private var nextHealth: Date?
    private var seenAlerts: Set<RecordWatch.Alert> = []
    private var shownWarnings: Set<Warned> = []
    private var writtenWarnings: Set<Warned> = []

    public init(app: String, zone: TimeZone = .current) {
        self.app = app
        self.zone = zone
    }

    /// The take being written; nil while none runs.
    public var runningTake: Int? { open && !restored ? report?.takes.last?.number : nil }

    // MARK: What the operator does

    /// A start or a stop is about to go out: what `entries` do next was asked for.
    public mutating func willSend(_ direction: RecordDirection, to entries: [MonitorEntryID], at now: Date) {
        ordersBefore = orders
        for entry in entries { orders[entry] = Order(direction: direction, at: now) }
    }

    /// That order did not go out.
    public mutating func didNotSend() { orders = ordersBefore }

    /// Marks `moment`, however late it arrives: it goes to the take that was running then. The same
    /// press twice is one mark. `name` is the next one of the run sheet. Nil when no take was running.
    public mutating func mark(
        _ origin: ShootReport.Mark.Origin, at moment: Date, large: MonitorEntryID? = nil,
        name: String = "", now: Date
    ) -> Marked? {
        let at = stamp(min(moment, now))
        // The phone's clock and the watch's may differ a little.
        let slack: Int64 = 2_000
        guard let takes = report?.takes,
            let index = takes.lastIndex(where: { take in
                guard at.milliseconds >= take.start.milliseconds - slack else { return false }
                if open, !restored, take.number == takes.last?.number { return true }
                return at.milliseconds <= (take.end ?? take.lastMoment).milliseconds + slack
            })
        else { return nil }
        let take = takes[index]
        func told(_ position: Int, _ name: String, isNew: Bool) -> Marked {
            Marked(
                take: take.number, number: position + 1,
                seconds: Int(max(0, at.milliseconds - take.start.milliseconds) / 1000), name: name,
                isNew: isNew)
        }
        if let same = take.marks.firstIndex(where: {
            $0.origin == origin && abs($0.at.milliseconds - at.milliseconds) < 400
        }) {
            return told(same, take.marks[same].note, isNew: false)
        }
        let camera = large.flatMap { heard[$0]?.key?.letter }
        let position = take.marks.firstIndex { $0.at > at } ?? take.marks.count
        var marks = take.marks
        marks.insert(
            ShootReport.Mark(at: at, origin: origin, note: name, largeCamera: camera), at: position)
        // The sheet goes by the hours of the marks: one from the watch may arrive after a later one
        // took its name.
        if !name.isEmpty {
            for later in marks.indices.dropFirst(position + 1) {
                guard !marks[later].note.isEmpty else { break }
                let its = marks[later].note
                marks[later].note = marks[later - 1].note
                marks[later - 1].note = its
            }
        }
        report?.takes[index].marks = marks
        revision += 1
        return told(position, marks[position].note, isNew: true)
    }

    /// What `take` took from that camera's card, once settled; nil takes back what was written. It is
    /// told after the take has closed, so the camera is found by its name, and by its letter among
    /// several with one name.
    public mutating func saved(_ bytes: UInt64?, letter: String, name: String, take: Int) {
        guard let index = report?.takes.lastIndex(where: { $0.number == take }),
            let cameras = report?.takes[index].cameras
        else { return }
        let named = cameras.indices.filter { cameras[$0].name == name }
        guard let camera = named.count == 1 ? named[0] : named.first(where: { cameras[$0].letter == letter }),
            cameras[camera].savedBytes != bytes
        else { return }
        report?.takes[index].cameras[camera].savedBytes = bytes
        revision += 1
    }

    // MARK: What the cameras say

    /// One second of the stage.
    public mutating func observe(_ second: Second, clipSeconds: ClipSeconds = { _ in nil }) {
        let now = second.at
        let facts = Dictionary(second.facts.map { ($0.entry, $0) }) { first, _ in first }
        for entry in heard.keys where facts[entry] == nil { lose(entry, at: now) }
        guard second.hearing else {
            if open, gapFrom == nil {
                // Written at once: the app may not come back.
                let from = heardAt ?? now
                gapFrom = from
                incident(.unseen, at: from, nil, Self.lookedAway)
            }
            return
        }
        if open, let heardAt, now.timeIntervalSince(heardAt) >= Self.silence, gapFrom == nil {
            gapFrom = heardAt
        }
        heardAt = now
        for reading in second.readings {
            guard let camera = facts[reading.entry] else { continue }
            hear(reading, camera, at: now, clipSeconds: clipSeconds)
        }
        // A shoot taken up again waits for its cameras: they say when somebody looks.
        if !restored { closeGap(at: now) }
        note(second.alerts, facts, at: now)
        note(second.warnings, at: now)
        settle(at: now)
        sample(second, facts)
    }

    /// One camera's latest report, as soon as there is one.
    public mutating func hear(
        _ reading: RecordWatch.Reading, _ facts: TakeFacts, at now: Date,
        clipSeconds: ClipSeconds = { _ in nil }
    ) {
        guard let recording = reading.recording, let reported = reading.reportedAt,
            now.timeIntervalSince(reported) < Self.silence
        else { return }
        if let known = heard[reading.entry], known.name != facts.name { lose(reading.entry, at: now) }
        var camera = heard[reading.entry] ?? Heard(name: facts.name)
        if let last = camera.at, reported < last { return }
        if camera.rolledAt == nil, let index = strays.firstIndex(where: { $0.key.name == facts.name }) {
            let stray = strays.remove(at: index)
            camera.key = stray.key
            camera.rolledAt = stray.rolledAt
            camera.silent = stray.silent
            closeGap(at: now)
        }
        if recording {
            rolls(&camera, reading, facts, reported, at: now, clipSeconds)
        } else {
            idles(&camera, reading, facts, reported, at: now)
        }
        camera.recording = recording
        camera.at = reported
        heard[reading.entry] = camera
    }

    private mutating func rolls(
        _ camera: inout Heard, _ reading: RecordWatch.Reading, _ facts: TakeFacts, _ reported: Date,
        at now: Date, _ clipSeconds: ClipSeconds
    ) {
        if let order = orders[reading.entry] {
            switch order.direction {
            case .start: orders[reading.entry] = nil
            // The order ended and it still rolls: a later stop is its own.
            case .stop where !reading.commandPending
                && reported.timeIntervalSince(order.at) > Self.silence:
                orders[reading.entry] = nil
            case .stop: break
            }
        }
        if let last = camera.rolledAt {
            camera.idle = nil
            if reported.timeIntervalSince(last) >= Self.silence {
                camera.found = Found(at: reported, before: last)
            }
            if camera.silent {
                camera.silent = false
                incident(.back, at: reported, camera.key,
                    Self.say("answers again and is recording", "vuelve a contestar y está grabando"))
            }
            restored = false
            camera.rolledAt = reported
            readCount(&camera, reading.entry, facts, reported, at: now, clipSeconds)
            return
        }
        let seen =
            camera.recording == false
            && camera.at.map { reported.timeIntervalSince($0) < Self.silence } == true
        let counted = seen ? nil : Self.clipStart(clipSeconds(reading.entry), at: reported)
        begin(&camera, facts, at: counted ?? reported, seen: seen, now: now)
        camera.rolledAt = reported
        if !seen { camera.found = Found(at: reported, before: nil) }
    }

    /// The camera's own count of its clip, once it has had time to arrive: since when it rolls, or
    /// that it is not the clip it was recording when it was last heard.
    private mutating func readCount(
        _ camera: inout Heard, _ entry: MonitorEntryID, _ facts: TakeFacts, _ reported: Date,
        at now: Date, _ clipSeconds: ClipSeconds
    ) {
        guard let found = camera.found else { return }
        let waited = reported.timeIntervalSince(found.at)
        guard waited <= Self.countArrives.upperBound else {
            camera.found = nil
            return
        }
        guard waited >= Self.countArrives.lowerBound,
            let clip = Self.clipStart(clipSeconds(entry), at: reported)
        else { return }
        guard let before = found.before else {
            correctStart(of: camera.key, to: clip)
            return
        }
        guard clip.timeIntervalSince(before) > 5 else { return }
        // It stopped and began another clip while nobody heard it.
        end(&camera, at: nil, .unknown)
        begin(&camera, facts, at: clip, seen: false, now: now)
        camera.rolledAt = reported
        camera.found = Found(at: found.at, before: nil)
    }

    /// When a clip began, by the camera's own count of it.
    private static func clipStart(_ seconds: Int?, at reported: Date) -> Date? {
        guard let seconds, (1...43_200).contains(seconds) else { return nil }
        return reported.addingTimeInterval(-TimeInterval(seconds))
    }

    /// A stretch begins. `seen`: the phone saw it start.
    private mutating func begin(
        _ camera: inout Heard, _ facts: TakeFacts, at start: Date, seen: Bool, now: Date
    ) {
        // What was left of the open take, for a while now, is only cameras nobody hears: this one
        // starts another.
        if open, seen, aloneSince != nil, !someoneRolls(at: now) {
            close()
            camera.key = nil
            camera.trouble = false
            camera.silent = false
        }
        if !open { openTake(at: start, now: now) }
        restored = false
        join(&camera, facts, at: now)
        let moment = stamp(start)
        let first = written(camera.key)?.stretches.isEmpty ?? true
        if camera.trouble || camera.silent {
            incident(.back, at: start, camera.key,
                first ? Self.say("is recording now", "ya graba") : Self.say("is recording again", "vuelve a grabar"))
        } else if !seen {
            incident(
                .unseen, at: now, camera.key,
                first
                    ? Self.say("was already recording when the iPhone began to look", "ya grababa cuando el iPhone empezó a mirar")
                    : Self.say("began another clip that the iPhone did not see start", "ha empezado otro vídeo sin que el iPhone lo viera"))
        }
        camera.trouble = false
        camera.silent = false
        camera.idle = nil
        camera.found = nil
        camera.rolledAt = start
        let code = seen ? facts.timecode : nil
        edit(camera.key) { known in
            known.stretches.append(ShootReport.Stretch(start: moment, startCode: code))
            known.endSheet = nil
            known.savedBytes = nil
        }
        // The cameras of one start report it in any order.
        if let index = report?.takes.indices.last, let first = report?.takes[index].start,
            moment < first, first.milliseconds - moment.milliseconds < 60_000
        {
            report?.takes[index].start = moment
        }
        revision += 1
    }

    /// Its count says when it began. The take follows if this camera opened it.
    private mutating func correctStart(of key: Key?, to start: Date) {
        let moment = stamp(start)
        guard let old = written(key)?.stretches.last?.start,
            abs(old.milliseconds - moment.milliseconds) > 2_000
        else { return }
        edit(key) { known in
            guard let last = known.stretches.indices.last else { return }
            known.stretches[last].start = moment
        }
        if let index = report?.takes.indices.last, report?.takes[index].start == old {
            let starts = (report?.takes[index].cameras ?? []).flatMap(\.stretches).map(\.start)
            report?.takes[index].start = starts.min() ?? moment
        }
        revision += 1
    }

    private mutating func idles(
        _ camera: inout Heard, _ reading: RecordWatch.Reading, _ facts: TakeFacts, _ reported: Date,
        at now: Date
    ) {
        let ordered = orders[reading.entry]?.direction == .stop
        guard let last = camera.rolledAt else {
            if ordered { orders[reading.entry] = nil }
            return
        }
        let idle =
            camera.idle
            ?? Idle(at: reported, code: facts.timecode, sheet: ShootReport.Sheet(facts, at: now))
        let asked = ordered || reading.stoppedElsewhere
        let unseen = idle.at.timeIntervalSince(last) >= Self.silence
        guard asked || unseen || now.timeIntervalSince(idle.at) >= Self.oddReport else {
            camera.idle = idle
            return
        }
        if ordered { orders[reading.entry] = nil }
        finish(&camera, idle, asked: asked, unseen: unseen)
    }

    /// It stopped: when, if somebody saw it, and whether it was asked to.
    private mutating func finish(_ camera: inout Heard, _ idle: Idle, asked: Bool, unseen: Bool) {
        end(
            &camera, at: unseen ? nil : idle.at, asked ? .order : unseen ? .unknown : .itself,
            code: unseen ? nil : idle.code, sheet: idle.sheet)
        if !asked {
            // Nobody looked: it may well have been stopped by hand.
            incident(
                unseen && !camera.silent ? .unseen : .stopped, at: idle.at, camera.key,
                unseen
                    ? Self.say("no longer records, and nobody saw when it stopped", "ya no graba, y no se sabe cuándo se paró")
                    : Self.say("stopped by itself", "se ha parado sola"))
            camera.trouble = !unseen || camera.silent
        } else if camera.silent {
            incident(.back, at: idle.at, camera.key,
                Self.say("answers again and no longer records", "vuelve a contestar y ya no graba"))
        }
        camera.silent = false
        // The phone is back: the cameras that have not answered yet get their time again.
        if unseen { aloneSince = nil }
    }

    private mutating func end(
        _ camera: inout Heard, at moment: Date?, _ ending: ShootReport.Ending, code: String? = nil,
        sheet: ShootReport.Sheet? = nil
    ) {
        let moment = moment.map { stamp($0) }
        edit(camera.key) { known in
            guard let last = known.stretches.indices.last else { return }
            known.stretches[last].end = moment
            known.stretches[last].ending = ending
            known.stretches[last].endCode = code
            known.endSheet = sheet
        }
        camera.rolledAt = nil
        camera.idle = nil
        camera.found = nil
        revision += 1
    }

    /// The tile no longer has this camera. It may go on recording.
    private mutating func lose(_ entry: MonitorEntryID, at now: Date) {
        orders[entry] = nil
        guard var camera = heard.removeValue(forKey: entry), open, let key = camera.key,
            let rolledAt = camera.rolledAt
        else { return }
        if let idle = camera.idle {
            finish(&camera, idle, asked: false, unseen: false)
            return
        }
        if !camera.silent {
            incident(
                .silent, at: camera.at ?? now, key,
                Self.say("is no longer in Multiview: it may still be recording", "ya no está en el Multiview: puede que siga grabando"))
        }
        strays.append(Stray(key: key, rolledAt: rolledAt, silent: true))
    }

    /// The red alarm's own words that no stretch tells: a camera that never started, one that
    /// stopped answering.
    private mutating func note(
        _ alerts: [RecordWatch.Alert], _ facts: [MonitorEntryID: TakeFacts], at now: Date
    ) {
        guard open, !restored else {
            seenAlerts.formIntersection(alerts)
            return
        }
        for alert in alerts where !seenAlerts.contains(alert) {
            guard let told = facts[alert.entry] else { continue }
            var camera = heard[alert.entry] ?? Heard(name: told.name)
            let order = orders[alert.entry]
            // Nothing in a take is older than the take.
            let start = report?.takes.last?.start.date ?? now
            switch alert.problem {
            case .stopped: continue
            case .notStarted:
                guard camera.rolledAt == nil else { continue }
                join(&camera, told, at: now)
                camera.trouble = true
                orders[alert.entry] = nil
                incident(
                    .notStarted, at: max(order?.at ?? now, start), camera.key,
                    Self.say("has not started to record", "no ha empezado a grabar"))
            case .silent:
                guard !camera.silent, camera.rolledAt != nil || order?.direction == .start else {
                    continue
                }
                join(&camera, told, at: now)
                camera.silent = true
                incident(
                    .silent, at: max(camera.at ?? now, start), camera.key,
                    Self.say("has stopped answering: it may still be recording", "ha dejado de contestar: puede que siga grabando"))
            }
            heard[alert.entry] = camera
        }
        seenAlerts = Set(alerts)
    }

    private mutating func note(_ warnings: [Warning], at now: Date) {
        guard open, !restored else {
            shownWarnings = []
            return
        }
        var shown: Set<Warned> = []
        for warning in warnings {
            let id = Warned(entry: warning.entry, cause: warning.cause, level: warning.level)
            guard let key = heard[warning.entry]?.key else { continue }
            shown.insert(id)
            // A step is written once in a take; sound can be lost more than once.
            guard !shownWarnings.contains(id),
                warning.level == nil || writtenWarnings.insert(id).inserted
            else { continue }
            let level = warning.level.map(String.init) ?? "?"
            switch warning.cause {
            case .card:
                incident(
                    .card, at: now, key,
                    warning.estimated
                        ? Self.say(": about \(level) minutes of card left (estimate)", ": tarjeta para unos \(level) minutos (calculado)")
                        : Self.say(": \(level) minutes of card left or less", ": tarjeta para \(level) minutos o menos"))
            case .battery:
                incident(
                    .battery, at: now, key,
                    Self.say(": battery at \(level) % or less", ": batería al \(level) % o menos"))
            case .noSound:
                incident(.noSound, at: now, key, Self.say("can no longer be heard", "ha dejado de oírse"))
            case .hours:
                incident(
                    .hours, at: now, key,
                    Self.say("may not last until the end of the take", "puede no llegar al final de la toma"))
            case .moved: incident(.moved, at: now, key, Self.say("has moved", "se ha movido"))
            }
        }
        shownWarnings = shown
    }

    /// The app looks again: from when to when it did not.
    private mutating func closeGap(at now: Date) {
        guard let from = gapFrom else { return }
        gapFrom = nil
        guard open, let index = report?.takes.indices.last else { return }
        report?.takes[index].incidents.removeAll { Self.lookedAwayWords.contains($0.text) }
        revision += 1
        guard now.timeIntervalSince(from) >= Self.silence else { return }
        incident(
            .unseen, at: from, nil,
            Self.say(
                "The iPhone was not looking from \(stamp(from).clock) to \(stamp(now).clock)",
                "El iPhone no miraba de \(stamp(from).clock) a \(stamp(now).clock)"))
    }

    private func someoneRolls(at now: Date) -> Bool {
        heard.values.contains { camera in
            camera.rolledAt.map { now.timeIntervalSince($0) < Self.silence } == true
        }
    }

    /// Some camera of the open take was seen stopped.
    private var someoneStopped: Bool {
        (report?.takes.last?.cameras ?? []).contains { camera in
            guard let last = camera.stretches.last else { return false }
            return last.end != nil || camera.endSheet != nil
        }
    }

    /// Closes the take when its last camera has stopped, or after waiting for the lost ones. If
    /// they all went quiet while they rolled, it is the phone that is away: they go on, and so does
    /// their take.
    private mutating func settle(at now: Date) {
        guard open else { return }
        if someoneRolls(at: now) {
            aloneSince = nil
            return
        }
        guard !strays.isEmpty || heard.values.contains(where: { $0.rolledAt != nil }) else {
            close()
            return
        }
        let since = aloneSince ?? now
        aloneSince = since
        let wait = someoneStopped ? Self.waitsForLost : Self.newShootAfter
        if now.timeIntervalSince(since) >= wait { close() }
    }

    private mutating func sample(_ second: Second, _ facts: [MonitorEntryID: TakeFacts]) {
        guard open, let due = nextHealth, second.at >= due, someoneRolls(at: second.at),
            let index = report?.takes.indices.last, let cameras = report?.takes[index].cameras
        else { return }
        nextHealth = due.addingTimeInterval(
            60 * ((second.at.timeIntervalSince(due) / 60).rounded(.down) + 1))
        var fresh: [Key: TakeFacts] = [:]
        for (entry, camera) in heard {
            guard let key = camera.key, let told = facts[entry], !told.isStale(at: second.at) else {
                continue
            }
            fresh[key] = told
        }
        var health = ShootReport.Health(
            at: stamp(second.at), cameras: [],
            phone: second.phone.map { ShootReport.Health.Phone($0) })
        for camera in cameras {
            let told = fresh[Key(letter: camera.letter, name: camera.name)]
            health.cameras.append(
                ShootReport.Health.Camera(
                    letter: camera.letter, picture: told?.hasPicture,
                    battery: told?.batteryPercent, cardSeconds: told?.cardSeconds))
        }
        report?.takes[index].health.append(health)
        revision += 1
    }

    // MARK: Takes

    private mutating func openTake(at start: Date, now: Date) {
        if let last = report?.takes.last?.lastMoment.date,
            start.timeIntervalSince(last) > Self.newShootAfter
        {
            report = nil
        }
        let moment = stamp(start)
        var shoot = report ?? ShootReport(app: app, created: moment, zone: zone.identifier)
        shoot.takes.append(ShootReport.Take(number: (shoot.takes.last?.number ?? 0) + 1, start: moment))
        report = shoot
        open = true
        gapFrom = nil
        aloneSince = nil
        writtenWarnings = []
        nextHealth = max(start, now.addingTimeInterval(-59)).addingTimeInterval(60)
    }

    private mutating func close() {
        guard open, let index = report?.takes.indices.last else { return }
        let end = report?.takes[index].cameras.flatMap(\.stretches).compactMap(\.end).max()
        report?.takes[index].end = end
        report?.takes[index].closed = true
        open = false
        restored = false
        strays = []
        gapFrom = nil
        aloneSince = nil
        nextHealth = nil
        // The next take is not this one's trouble.
        for entry in heard.keys {
            heard[entry]?.key = nil
            heard[entry]?.rolledAt = nil
            heard[entry]?.idle = nil
            heard[entry]?.found = nil
            heard[entry]?.trouble = false
            heard[entry]?.silent = false
        }
        revision += 1
    }

    /// Gives the camera its place in the open take.
    private mutating func join(_ camera: inout Heard, _ facts: TakeFacts, at now: Date) {
        guard camera.key == nil, let index = report?.takes.indices.last else { return }
        let taken = Set(heard.filter { $0.key != facts.entry }.values.compactMap(\.key))
        // Removed and added again, it is the same camera.
        if let known = report?.takes[index].cameras.first(where: {
            $0.name == facts.name && !taken.contains(Key(letter: $0.letter, name: $0.name))
        }) {
            camera.key = Key(letter: known.letter, name: known.name)
            return
        }
        let letter = freeLetter(facts.letter, in: report?.takes[index].cameras ?? [])
        camera.key = Key(letter: letter, name: facts.name)
        report?.takes[index].cameras.append(
            ShootReport.Camera(
                letter: letter, name: facts.name, model: facts.model,
                startSheet: ShootReport.Sheet(facts, at: now)))
        report?.takes[index].cameras.sort { $0.letter < $1.letter }
        revision += 1
    }

    /// Its letter, or the next one free: the tiles may have been reordered, or their cameras
    /// changed, since others joined, and two cameras with one letter would be read as one.
    private func freeLetter(_ letter: String, in cameras: [ShootReport.Camera]) -> String {
        let taken = Set(cameras.map(\.letter))
        guard taken.contains(letter) else { return letter }
        return ["A", "B", "C", "D", "E", "F", "G", "H"].first { !taken.contains($0) } ?? letter
    }

    /// A camera of the open take as the report has it.
    private func written(_ key: Key?) -> ShootReport.Camera? {
        guard let key else { return nil }
        return report?.takes.last?.cameras.first { $0.letter == key.letter && $0.name == key.name }
    }

    private mutating func edit(_ key: Key?, _ change: (inout ShootReport.Camera) -> Void) {
        guard let key, let take = report?.takes.indices.last,
            let camera = report?.takes[take].cameras.firstIndex(where: {
                $0.letter == key.letter && $0.name == key.name
            }),
            var known = report?.takes[take].cameras[camera]
        else { return }
        change(&known)
        report?.takes[take].cameras[camera] = known
    }

    private mutating func incident(
        _ kind: ShootReport.Incident.Kind, at moment: Date, _ key: Key?, _ text: String
    ) {
        guard open, let index = report?.takes.indices.last else { return }
        let at = stamp(moment)
        let written = report?.takes[index].incidents ?? []
        let position = written.firstIndex { $0.at > at } ?? written.count
        let said = key.map { "\($0.spoken)\(text.hasPrefix(":") ? "" : " ")\(text)" } ?? text
        report?.takes[index].incidents.insert(
            ShootReport.Incident(at: at, letter: key?.letter, kind: kind, text: said), at: position)
        revision += 1
    }

    private func stamp(_ date: Date) -> ShootMoment { ShootMoment(date, in: zone) }

    // MARK: The app closes and comes back

    /// The stage closes. A camera that still rolls goes on, and nobody will see it stop.
    public mutating func stop(at now: Date) {
        for (entry, camera) in heard {
            guard let idle = camera.idle, camera.rolledAt != nil else { continue }
            var stopped = camera
            finish(&stopped, idle, asked: false, unseen: false)
            heard[entry] = stopped
        }
        if open, !restored {
            let rolls = someoneRolls(at: now)
            let lost = !strays.isEmpty || heard.values.contains { $0.rolledAt != nil }
            if rolls || (lost && !someoneStopped) {
                if rolls {
                    incident(.unseen, at: now, nil,
                        Self.say("Multiview was closed with cameras recording", "El Multiview se cerró con cámaras grabando"))
                }
                for camera in heard.values {
                    guard let key = camera.key, let rolledAt = camera.rolledAt else { continue }
                    strays.append(Stray(key: key, rolledAt: rolledAt, silent: camera.silent))
                }
                gapFrom = now
                restored = true
            } else {
                close()
            }
        }
        heard = [:]
        orders = [:]
        ordersBefore = [:]
        seenAlerts = []
        shownWarnings = []
        heardAt = nil
        aloneSince = nil
    }

    /// Goes on with the report the app was writing when it last closed. False when it belongs to
    /// another shoot, or this one already has a take. A take left open waits for its cameras.
    public mutating func resume(_ earlier: ShootReport, at now: Date) -> Bool {
        guard report == nil, let take = earlier.takes.last else { return false }
        let last = take.lastMoment.date
        guard (0...Self.newShootAfter).contains(now.timeIntervalSince(last)) else { return false }
        report = earlier
        guard !take.closed else { return true }
        open = true
        restored = true
        gapFrom = last
        nextHealth = now.addingTimeInterval(60)
        strays = take.cameras.compactMap { camera in
            // With an end sheet it was seen idle: it stopped, though nobody knows when.
            guard let stretch = camera.stretches.last, stretch.end == nil, camera.endSheet == nil
            else { return nil }
            return Stray(
                key: Key(letter: camera.letter, name: camera.name), rolledAt: last, silent: false)
        }
        if strays.isEmpty { close() }
        return true
    }
}
