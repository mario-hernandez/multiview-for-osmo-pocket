import Foundation
import OpenCineCore

/// Several cameras on the wrist: what the iPhone's Multiview knows about each one and what the
/// record button would do now. The iPhone decides everything; the watch shows it and asks.
public struct WatchGroup: Codable, Equatable, Sendable {
    /// Why a camera cannot take a record press now.
    public enum Block: String, Codable, Sendable { case busy, unknown, mode, disconnected }

    /// A camera that needs the operator during a take.
    public enum Problem: String, Codable, Sendable { case stopped, notStarted, silent }

    public struct Camera: Codable, Equatable, Sendable, Identifiable {
        /// The camera's tile letter on the iPhone ("A").
        public let id: String
        public let name: String
        /// Nil while the camera is not reporting whether it records.
        public let recording: Bool?
        public let problem: Problem?
        public let batteryPercent: Int?
        /// Why it cannot take the group's press now.
        public let block: Block?
        /// What will go wrong if nobody does anything ("card <10 min"), already in words: a
        /// watch or a phone one version older skips the field, where a new `Problem` would make it
        /// lose the whole state. Nil when all is well.
        public let warnings: [String]?

        public init(
            id: String, name: String, recording: Bool?, problem: Problem? = nil,
            batteryPercent: Int? = nil, block: Block? = nil, warnings: [String] = []
        ) {
            self.id = id
            self.name = name
            self.recording = recording
            self.problem = problem
            self.batteryPercent = batteryPercent
            self.block = block
            self.warnings = warnings.isEmpty ? nil : warnings
        }

        /// Its line on the wrist has room for one thing: what blocks it, its trouble or a warning.
        /// With more, the rest has to be said somewhere else.
        public var fitsItsLine: Bool {
            let trouble = problem != nil || (block != nil && block != .busy)
            return (warnings?.count ?? 0) + (trouble ? 1 : 0) <= 1
        }
    }

    /// The phone's answer to a tap on the wrist's mark button.
    public struct Mark: Codable, Equatable, Sendable {
        /// The tap it answers.
        public let id: UUID
        /// Its place in the take, from 1. Nil when there was no take to mark.
        public let number: Int?

        public init(id: UUID, number: Int?) {
            self.id = id
            self.number = number
        }
    }

    /// What a press on the record button can do now.
    public enum Press: String, Codable, Sendable {
        /// Every camera can take it.
        case all
        /// Some cannot (`Camera.block`); the others can.
        case some
        /// No camera can.
        case none
        /// An order is on its way.
        case waiting
    }

    public let cameras: [Camera]
    public let press: Press
    /// The press would stop: at least one camera is rolling.
    public let stops: Bool
    /// Cameras a press would command.
    public let ready: Int
    /// Some cameras roll, others do not and can be started.
    public let canStartMissing: Bool
    /// When the longest running take began. The watch counts from here by itself.
    public let rollingSince: Date?
    /// The Multiview is on screen on the iPhone: only then does it hear the cameras.
    public let phoneActive: Bool
    /// Marks in the take that is open. Nil when there is no take to mark, and from a phone too old
    /// to take marks: the wrist offers the button only with a number here.
    public private(set) var marks: Int?
    /// The last mark the phone answered. It travels in every state because a reply can get lost.
    public private(set) var lastMark: Mark?
    /// Something to know about the take the wrist has just started, or stops, in words.
    public private(set) var advice: String?
    /// It sounds like the last take and no camera records. Nil when not, and from an older phone.
    public private(set) var soundsUnrecorded: Bool?
    public let sentAt: Date

    public init(
        cameras: [Camera], press: Press, stops: Bool, ready: Int, canStartMissing: Bool = false,
        rollingSince: Date? = nil, phoneActive: Bool = true, marks: Int? = nil,
        lastMark: Mark? = nil, advice: String? = nil, soundsUnrecorded: Bool = false, sentAt: Date
    ) {
        self.cameras = cameras
        self.press = press
        self.stops = stops
        self.ready = ready
        self.canStartMissing = canStartMissing
        self.rollingSince = rollingSince
        self.phoneActive = phoneActive
        self.marks = marks
        self.lastMark = lastMark
        self.advice = advice
        self.soundsUnrecorded = soundsUnrecorded ? true : nil
        self.sentAt = sentAt
    }

    /// The iPhone repeats an unchanged state this often, so silence means it is gone.
    public static let heartbeat: TimeInterval = 4
    /// Older than this, the state no longer says what the cameras do: two heartbeats are missing.
    public static let staleAfter: TimeInterval = 9

    public var anyRecording: Bool { cameras.contains { $0.recording == true } }
    public var alerts: [Camera] { cameras.filter { $0.problem != nil } }
    /// Cameras `Start missing` would start.
    public var missing: [Camera] { canStartMissing ? cameras.filter { $0.recording == false } : [] }

    public func isStale(at now: Date) -> Bool { now.timeIntervalSince(sentAt) > Self.staleAfter }

    /// Nothing the watch shows changed and no heartbeat is due.
    public func matches(_ other: WatchGroup) -> Bool {
        cameras == other.cameras && press == other.press && stops == other.stops
            && ready == other.ready && canStartMissing == other.canStartMissing
            && rollingSince == other.rollingSince && phoneActive == other.phoneActive
            && marks == other.marks && lastMark == other.lastMark && advice == other.advice
            && soundsUnrecorded == other.soundsUnrecorded
            && abs(sentAt.timeIntervalSince(other.sentAt)) < Self.heartbeat
    }

    /// The take's start for the wrist's own counter. Cameras report whole seconds, so a new
    /// reading within a couple of seconds of `previous` is the same take, not a new one.
    /// - Parameter seconds: the take length of each rolling camera, zero while it reports none.
    public static func rollingSince(seconds: [Int], previous: Date?, now: Date) -> Date? {
        guard !seconds.isEmpty else { return nil }
        guard let longest = seconds.max(), longest > 0 else { return previous ?? now }
        let start = now.addingTimeInterval(-Double(longest))
        if let previous, abs(previous.timeIntervalSince(start)) < 2.5 { return previous }
        return start
    }

    /// The last start's `advice` while it still speaks of this take: from the order until the take
    /// ends, or until the order does with nothing rolling. The next take may be another one, with
    /// everything put right in between.
    public static func advice(previous: WatchGroup?, press: Press, rolling: Bool) -> String? {
        guard let previous, let advice = previous.advice else { return nil }
        if rolling { return advice }
        let over = previous.rollingSince != nil || (previous.press == .waiting && press != .waiting)
        return over ? nil : advice
    }

    /// This state with what became of an order: the next ones carry it on (`previous`), so the
    /// wrist hears of it even if the reply never arrives.
    public func after(_ command: WatchGroupCommand, _ result: WatchCommandResult) -> WatchGroup {
        var next = self
        switch command {
        case .mark(let mark):
            // The same tap again: it has its answer.
            guard lastMark?.id != mark.id else { return self }
            let number = result.accepted ? result.mark ?? (marks ?? lastMark?.number ?? 0) + 1 : nil
            next.lastMark = Mark(id: mark.id, number: number)
            if let marks, let number { next.marks = max(marks, number) }
        case .startAll, .startReady, .startMissing:
            if result.accepted { next.advice = result.note }
        case .stopAll, .stopReady:
            // Told while the last cameras still roll; without a note the take keeps its own words.
            if result.accepted, let note = result.note { next.advice = note }
        case .dismissAlerts: break
        }
        return next
    }
}

/// One tap on the wrist's mark button: a moment to find later in the edit. It says how long ago the
/// tap was, never at what time: the two clocks need not agree, and it may arrive late.
public struct WatchMark: Codable, Equatable, Sendable {
    /// The same every time one tap is sent, so the phone notes it once.
    public let id: UUID
    /// Seconds between the tap and the sending of this message.
    public let elapsed: Double

    public init(id: UUID = UUID(), elapsed: Double) {
        self.id = id
        self.elapsed = elapsed
    }
}

/// What the wrist can ask of the group. Start and stop are separate orders on purpose: a late or
/// repeated tap can never turn into the opposite one.
public enum WatchGroupCommand: CaseIterable, Equatable, Sendable {
    case startAll, stopAll
    /// The same for the cameras that can take it, when some cannot.
    case startReady, stopReady
    /// Starts only the cameras that are not rolling.
    case startMissing
    /// The operator has seen the alerts.
    case dismissAlerts
    /// Notes a moment of the take in its report. It never reaches a camera.
    case mark(WatchMark)

    public static let allCases: [WatchGroupCommand] = [
        .startAll, .stopAll, .startReady, .stopReady, .startMissing, .dismissAlerts,
        .mark(WatchMark(elapsed: 0)),
    ]

    public var stops: Bool { self == .stopAll || self == .stopReady }
    public var isMark: Bool { if case .mark = self { true } else { false } }

    /// For the log and the development script.
    public var name: String {
        switch self {
        case .startAll: "startAll"
        case .stopAll: "stopAll"
        case .startReady: "startReady"
        case .stopReady: "stopReady"
        case .startMissing: "startMissing"
        case .dismissAlerts: "dismissAlerts"
        case .mark: "mark"
        }
    }
}

/// The wrist's words for several cameras.
public enum WatchGroupCopy: Sendable {
    private static func say(_ english: String, _ spanish: String) -> String {
        OperatorWords.say(english, spanish)
    }

    public static var openPhone: String {
        say("Open the app on the iPhone", "Abre Multiview en el iPhone")
    }
    public static var openMultiview: String {
        say("Open Multiview on the iPhone", "Abre el Multiview en el iPhone")
    }
    public static var noCameras: String {
        say("Add the cameras on the iPhone", "Añade las cámaras en el iPhone")
    }
    public static var lost: String {
        say("The iPhone is not answering. The cameras may still be recording", "El iPhone no contesta. Las cámaras pueden seguir grabando")
    }
    public static var closed: String {
        say("Multiview was closed. The cameras may still be recording", "Se ha cerrado el Multiview. Las cámaras pueden seguir grabando")
    }
    public static var notStarted: String { say("No camera has started", "No ha empezado ninguna") }
    public static var noneRolling: String { say("No camera is recording", "No está grabando ninguna") }
    public static var unguarded: String {
        say("No alerts with your wrist down", "Sin avisos con la muñeca bajada")
    }
    public static var hourEnding: String {
        say("Look at the watch to keep the alerts on", "Mira el reloj para seguir con los avisos")
    }
    public static var hourEnded: String {
        say("Alerts off: open the app", "Avisos apagados: abre Multiview")
    }
    public static var waiting: String {
        say("One moment: another order is under way", "Un momento: hay otra orden en marcha")
    }
    public static var noAnswer: String {
        say("The iPhone has not answered. Look at the cameras", "El iPhone no ha contestado. Mira las cámaras")
    }
    public static var alreadyRolling: String {
        say("There are cameras recording already", "Ya hay cámaras grabando")
    }
    public static var alreadyStopped: String { say("They are stopped already", "Ya están paradas") }
    public static var nothingMissing: String { say("No camera is missing", "No falta ninguna por grabar") }
    public static var mark: String { say("Mark", "Marca") }
    public static var nothingToMark: String {
        say("There is no take to mark", "No hay ninguna toma que marcar")
    }
    public static var markLost: String {
        say("One mark has not reached the iPhone", "Una marca no ha llegado al iPhone")
    }
    public static var soundsUnrecorded: String {
        say("There is sound and nothing is recording", "Suena y no graba ninguna")
    }

    // The silence check: the watch has just given one touch on purpose.
    public static var didItSound: String { say("Did it beep?", "¿Ha sonado?") }
    public static var itSounded: String { say("Yes", "Sí") }
    public static var itDidNot: String { say("No", "No") }
    public static var howToSilence: String {
        say("Silence it: side button, then the bell", "Ponlo en silencio: botón lateral y campana")
    }
    public static var tryAgain: String { say("Try again", "Probar otra vez") }

    public static func problem(_ problem: WatchGroup.Problem) -> String {
        switch problem {
        case .stopped: say("has stopped", "se ha parado")
        case .notStarted: say("has not started", "no ha empezado")
        case .silent: say("is not answering", "no contesta")
        }
    }

    public static func block(_ block: WatchGroup.Block) -> String {
        switch block {
        case .busy: say("busy", "ocupada")
        case .unknown: say("no data", "sin datos")
        case .mode: say("not in Video", "no está en vídeo")
        case .disconnected: say("disconnected", "desconectada")
        }
    }

    /// "Mark 3"
    public static func marked(_ number: Int) -> String { "\(mark) \(number)" }

    // The amber warnings: short, because they go on the camera's own line. They stay there while
    // the minutes and the charge go on falling, so they never say that more is left than there is.
    /// A question when the app worked it out and the camera did not say it.
    public static func card(minutes: Int, estimated: Bool) -> String {
        let left = say("card <\(minutes) min", "tarjeta <\(minutes) min")
        return estimated ? say("\(left)?", "¿\(left)?") : left
    }
    /// Without the figure: the line already ends with the charge there is now.
    public static func battery(percent: Int) -> String {
        percent <= 5
            ? say("battery nearly out", "batería al límite")
            : percent <= 10 ? say("battery very low", "batería muy baja") : say("battery low", "batería baja")
    }
    public static var noSound: String { say("no sound", "sin sonido") }
    /// Its card or its battery may run out before the end of the take.
    public static var hours: String { say("may not last", "puede no llegar") }

    /// "B: card <10 min · C: no sound"
    public static func warnings(_ cameras: [(id: String, texts: [String])]) -> String {
        cameras.filter { !$0.texts.isEmpty }
            .map { "\($0.id): \($0.texts.joined(separator: ", "))" }.joined(separator: " · ")
    }

    /// What was not right when the wrist asked for the take. The take starts all the same.
    public enum Doubt: Equatable, Sendable, CaseIterable {
        case silent, clips, mode, speed, position, color, card
    }

    /// "C is at 30 fps", "A and B are not at the same fps"
    /// - Parameter value: what those cameras say, when they all say the same.
    public static func doubt(_ doubt: Doubt, _ letters: [String], value: String? = nil) -> String {
        let one = letters.count == 1
        let what: String
        switch doubt {
        case .silent:
            what = one ? say("is not answering", "no contesta") : say("are not answering", "no contestan")
        case .clips:
            what = one
                ? say("is showing clips", "está enseñando clips") : say("are showing clips", "están enseñando clips")
        case .mode:
            if let value {
                what = (one ? say("is in ", "está en ") : say("are in ", "están en ")) + value
            } else {
                what = one ? say("is not in Video", "no está en vídeo") : say("are not in Video", "no están en vídeo")
            }
        case .speed:
            if let value {
                what = (one ? say("is at ", "va a ") : say("are at ", "van a ")) + value + " fps"
            } else {
                what = one ? say("is at a different frame rate", "va a otros fps") : say("are not at the same frame rate", "no van a los mismos fps")
            }
        case .position:
            if let value {
                what = (one ? say("is in ", "está en ") : say("are in ", "están en ")) + value
            } else {
                what = one
                    ? say("is turned another way", "está girada de otra forma")
                    : say("are not turned the same way", "no están giradas igual")
            }
        case .color:
            if let value {
                what = (one ? say("records in ", "graba en ") : say("record in ", "graban en ")) + value
            } else {
                what = one
                    ? say("records in another color", "graba con otro color")
                    : say("do not record in the same color", "no graban con el mismo color")
            }
        case .card:
            what = (one ? say("lacks card space for ", "no tiene tarjeta para ") : say("lack card space for ", "no tienen tarjeta para "))
                + (value ?? say("the whole take", "toda la toma"))
        }
        return "\(names(letters)) \(what)"
    }

    /// The take cut the copy of one camera's settings to the others: some have it and some do not.
    public static var matchCut: String {
        say("Recording, but Match was left half done. Look at the iPhone", "Grabando, pero Igualar se ha quedado a medias. Mira el iPhone")
    }
    /// The order cut the sending of the same settings to every camera, which also goes out during a
    /// take: a stop can cut it too.
    public static func allCut(stopping: Bool) -> String {
        stopping
            ? say(
                "Stopping. The settings for all of them were left half done. Look at the iPhone",
                "Parando. Los ajustes de todas se han quedado a medias. Mira el iPhone")
            : say(
                "Recording, but the settings for all of them were left half done. Look at the iPhone",
                "Grabando, pero los ajustes de todas se han quedado a medias. Mira el iPhone")
    }

    /// One thing, the worst; the phone has the rest.
    public static func startedAnyway(_ doubts: [String]) -> String? {
        guard let worst = doubts.first else { return nil }
        return say("Recording, but \(worst)", "Grabando, pero \(worst)")
            + (doubts.count > 1 ? say(". There is more on the iPhone", ". Hay más en el iPhone") : "")
    }

    /// "B has stopped · C is not answering"
    public static func alerts(_ cameras: [WatchGroup.Camera]) -> String {
        cameras.compactMap { camera in camera.problem.map { "\(camera.id) \(problem($0))" } }
            .joined(separator: " · ")
    }

    /// "B: disconnected · C: busy"
    public static func blocks(_ cameras: [WatchGroup.Camera]) -> String {
        cameras.compactMap { camera in camera.block.map { "\(camera.id): \(block($0))" } }
            .joined(separator: " · ")
    }

    public static func stillRolling(_ cameras: [WatchGroup.Camera]) -> String {
        guard !cameras.isEmpty else { return "" }
        return names(cameras.map(\.id)) + (cameras.count == 1 ? say(" is still recording", " sigue grabando") : say(" are still recording", " siguen grabando"))
    }

    public static func mayRoll(_ cameras: [WatchGroup.Camera]) -> String {
        guard !cameras.isEmpty else { return "" }
        return names(cameras.map(\.id))
            + (cameras.count == 1
                ? say(" is not answering: it may still be recording", " no contesta: puede seguir grabando")
                : say(" are not answering: they may still be recording", " no contestan: pueden seguir grabando"))
    }

    private static func names(_ letters: [String]) -> String {
        guard letters.count > 1 else { return letters.first ?? "" }
        return letters.dropLast().joined(separator: ", ") + say(" and ", " y ") + letters.last!
    }

    public static func startMissing(_ cameras: [WatchGroup.Camera]) -> String {
        let what = cameras.count == 1 ? cameras[0].id : "\(cameras.count)"
        return say("Record \(what)", "Grabar \(what)")
    }

    /// The question before starting without every camera.
    public static func startReady(_ count: Int) -> String {
        say("Record with", "Grabar con") + " " + Self.count(count)
    }

    public static func count(_ cameras: Int) -> String {
        cameras == 1 ? say("1 camera", "1 cámara") : say("\(cameras) cameras", "\(cameras) cámaras")
    }
}

/// Turns the group's states into what the operator should feel on the wrist: each event once.
/// It only reads; it never asks anything of the cameras.
public struct WatchGroupMonitor: Equatable, Sendable {
    public enum Cue: Equatable, Sendable {
        /// The first camera rolls. Not felt: `rolling` follows once the others have had their time.
        case started
        /// A start has settled and this many cameras say that they roll: as many touches.
        case rolling(Int)
        case stopped
        /// New trouble during the take, in words.
        case alarm(String)
        /// Something will go wrong if nobody does anything, in words. Never more than one touch.
        case warning(String)
        /// The take the wrist asked for rolls, and there is something to know about it.
        case advice(String)
        /// A start finished and nothing rolls.
        case notStarted
        /// A stop finished and these cameras roll, or may roll.
        case stillRolling(String)
        /// The iPhone went silent during a take.
        case lost
        /// The iPhone's Multiview was closed during a take.
        case closed

        /// It goes on until it is seen to or runs out: nothing smaller is told meanwhile.
        public var rings: Bool {
            switch self {
            case .alarm, .notStarted, .stillRolling, .lost, .closed: true
            case .started, .rolling, .stopped, .warning, .advice: false
            }
        }
    }

    private struct Order: Equatable, Sendable {
        let stops: Bool
        let sentAt: Date
        var underWay = false
        var endedAt: Date?
    }

    /// A start whose cameras are being counted.
    private struct Count: Equatable, Sendable {
        /// When the last camera joined the take.
        let joinedAt: Date
        var rolling = 0
        /// Since when that number stands, with no order on its way.
        var since: Date
    }

    /// Each camera's last answer: one without data keeps it until the operator is told.
    private var known: [String: Bool] = [:]
    /// Cameras without data the operator already knows about: they no longer count as rolling.
    private var told: Set<String> = []
    private var problems: [String: WatchGroup.Problem] = [:]
    /// The warnings the operator has already felt, by camera name: a letter changes when the tiles
    /// are reordered, and that is not news.
    private var warned: [String: [String]] = [:]
    private var advised: String?
    private var soundTold = false
    private var count: Count?
    private var rolling = false
    private var seen = false
    private var order: Order?
    private var staleSince: Date?
    public private(set) var isLost = false

    /// Reading an old state for this long means the phone is gone. A watch that has just woken up
    /// reads the state it slept with, and the fresh one is already on its way.
    public static let lostAfter: TimeInterval = 5
    /// How long the number of cameras must stand still before it is told.
    public static let countAfter: TimeInterval = 3
    /// Past this the start is old news: touches out of nowhere would only raise questions.
    public static let countLasts: TimeInterval = 20

    public init() {}

    /// There may be a take in course, as far as the wrist knows.
    public var isWatching: Bool { rolling || told.contains { known[$0] == true } }

    /// An order left the wrist: its result is reported when it ends.
    public mutating func noteOrder(stops: Bool, at now: Date) { order = Order(stops: stops, sentAt: now) }
    public var hasOrder: Bool { order != nil }
    /// A start has not been told yet: its touches may still come.
    public var isCounting: Bool { count != nil }
    /// The phone refused the order: there is no result to wait for.
    public mutating func forgetOrder() { order = nil }

    /// Reads the latest state; call it on every new state and once a second.
    /// - Parameter ringing: the wrist is still busy with something: a warning, or the count of a
    ///   start, waits its turn.
    public mutating func observe(_ group: WatchGroup?, at now: Date, ringing: Bool = false) -> [Cue] {
        guard let group else {
            let cues: [Cue] = isWatching && !isLost ? [.closed] : []
            self = WatchGroupMonitor()
            return cues
        }
        if group.isStale(at: now) || !group.phoneActive {
            let since = staleSince ?? now
            staleSince = since
            // Only a take in course, or one just asked for, deserves the alarm.
            guard isWatching || order?.stops == false, !isLost,
                !group.phoneActive || now.timeIntervalSince(since) >= Self.lostAfter
            else { return [] }
            isLost = true
            order = nil
            count = nil
            return [.lost]
        }
        staleSince = nil
        isLost = false
        var cues: [Cue] = []

        let before = known
        let present = Set(group.cameras.map(\.id))
        known = known.filter { present.contains($0.key) }
        told.formIntersection(present)
        for camera in group.cameras {
            if let recording = camera.recording {
                known[camera.id] = recording
                told.remove(camera.id)
            } else if camera.problem == .silent {
                told.insert(camera.id)
            }
        }
        let nowRolling = group.cameras.contains { known[$0.id] == true && !told.contains($0.id) }
        // The first state describes what was already happening: nothing to announce.
        if seen, nowRolling != rolling {
            if nowRolling, group.cameras.contains(where: { $0.recording == true && before[$0.id] != true }) {
                cues.append(.started)
            } else if !nowRolling, group.cameras.contains(where: { $0.recording == false && before[$0.id] == true }) {
                cues.append(.stopped)
            }
        }
        // By number and not by letter: dragging the tiles changes letters, not cameras. A camera
        // that was only silent keeps its last answer, so its return adds none.
        let joined = known.values.filter { $0 }.count > before.values.filter { $0 }.count
        if seen, joined || cues.contains(.started) { count = Count(joinedAt: now, since: now) }
        rolling = nowRolling
        seen = true

        let fresh = group.alerts.filter { problems[$0.id] != $0.problem }
        problems = Dictionary(uniqueKeysWithValues: group.alerts.map { ($0.id, $0.problem!) })
        // Once it rolls, not before: the words say that it does. The alarm's come after and stay.
        let advice = nowRolling ? group.advice : nil
        if let advice, advice != advised { cues.append(.advice(advice)) }
        advised = advice
        if !fresh.isEmpty { cues.append(.alarm(WatchGroupCopy.alerts(fresh))) }
        if let result = finishOrder(group, at: now) { cues.append(result) }
        let held = ringing || cues.contains(where: \.rings)
        // While a start is being counted no other touch may pass for one more camera.
        let counting = count != nil
        if let told = finishCount(group, at: now, held: held) { cues.append(told) }
        // Held back, a warning stays unread: it is told afterwards, if it still holds.
        if !held, !counting, let warning = freshWarnings(group) { cues.append(.warning(warning)) }
        return cues
    }

    /// Only the cameras that say now that they roll are counted: the number is never hopeful.
    private mutating func finishCount(_ group: WatchGroup, at now: Date, held: Bool) -> Cue? {
        guard var current = count else { return nil }
        guard rolling, now.timeIntervalSince(current.joinedAt) <= Self.countLasts else {
            count = nil
            return nil
        }
        let confirmed = group.cameras.filter { $0.recording == true }.count
        if confirmed != current.rolling || group.press == .waiting {
            current.rolling = confirmed
            current.since = now
        }
        count = current
        guard !held, confirmed > 0, now.timeIntervalSince(current.since) >= Self.countAfter else {
            return nil
        }
        count = nil
        return .rolling(confirmed)
    }

    /// What is new among the warnings.
    private mutating func freshWarnings(_ group: WatchGroup) -> String? {
        let fresh = group.cameras.map { camera in
            let told = warned[camera.name] ?? []
            return (id: camera.id, texts: (camera.warnings ?? []).filter { !told.contains($0) })
        }
        warned = Dictionary(group.cameras.map { ($0.name, $0.warnings ?? []) }, uniquingKeysWith: +)
        let sounds = group.soundsUnrecorded == true
        let sound = sounds && !soundTold ? WatchGroupCopy.soundsUnrecorded : ""
        soundTold = sounds
        let text = [sound, WatchGroupCopy.warnings(fresh)].filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    private mutating func finishOrder(_ group: WatchGroup, at now: Date) -> Cue? {
        guard var current = order else { return nil }
        if group.press == .waiting {
            current.underWay = true
            current.endedAt = nil
            order = current
            return nil
        }
        // It ends when the phone stops being busy with it, or when it never was.
        guard current.underWay || now.timeIntervalSince(current.sentAt) > 5 else { return nil }
        if current.stops {
            order = nil
            let left = group.cameras.filter { $0.recording == true }
            let unknown = group.cameras.filter {
                $0.recording == nil && known[$0.id] == true && !told.contains($0.id)
            }
            told.formUnion(unknown.map(\.id))
            rolling = !left.isEmpty
            let text = [WatchGroupCopy.stillRolling(left), WatchGroupCopy.mayRoll(unknown)]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            return text.isEmpty ? nil : .stillRolling(text)
        }
        // The cameras' own "did not start" takes a moment longer than the order, and says more.
        let ended = current.endedAt ?? now
        current.endedAt = ended
        order = current
        if group.anyRecording || !group.alerts.isEmpty {
            order = nil
            return nil
        }
        guard now.timeIntervalSince(ended) >= 3 else { return nil }
        order = nil
        return .notStarted
    }
}
