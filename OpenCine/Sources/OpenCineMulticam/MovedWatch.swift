import Foundation
import OpenCineCore

/// A camera nobody looks at: it was still during the take and something moved it, or changed its
/// zoom. It only reads the angles and the zoom the camera already sends, and never moves it back.
///
/// It compares with a few seconds ago, never with the start of the take: the angles may wander by
/// themselves. A knock that ends where it began says nothing, nor does a camera that somebody
/// carries, that follows somebody or that the app is turning. The angles are measured from the
/// handle, so a whole tripod turned around is not seen.
public struct MovedWatch: Hashable, Sendable {
    public enum Change: Hashable, Sendable, CaseIterable {
        case aim, zoom
    }

    public struct Moved: Hashable, Sendable {
        public let entry: MonitorEntryID
        public let change: Change

        public init(entry: MonitorEntryID, change: Change) {
            self.entry = entry
            self.change = change
        }
    }

    /// How long it must have been still.
    public static let stillAfter: TimeInterval = 30
    /// Degrees that spoil a shot.
    public static let turned = 4.0
    /// How long it must stay in its new place.
    public static let staysAfter: TimeInterval = 3
    /// How long it is told, unless it goes back or the take ends.
    public static let toldFor: TimeInterval = 120

    /// Degrees within which it is the same place.
    static let still = 1.0
    /// How close to its old place it is back in it.
    static let back = 2.0
    /// A place that wanders this slowly, each second, is followed.
    static let wanders = 0.1
    /// Away for longer without settling, somebody carries it, or it follows somebody.
    static let settlesWithin: TimeInterval = 8
    /// The camera says where it points several times a second.
    static let oldAfter: TimeInterval = 3
    /// The same zoom as the camera counts it, give or take.
    static let sameZoom = 0.02

    private struct Place: Hashable, Sendable {
        var aim: TakeFacts.Aim
        var since: Date
        /// When it left it, having been still; nil while it is there.
        var leftAt: Date?
        /// Where it has gone, and since when it is there.
        var next: TakeFacts.Aim?
        var nextSince: Date?
    }

    private struct Zoom: Hashable, Sendable {
        var value: Double
        var since: Date
        var next: Double?
        var nextSince: Date?
    }

    private struct Note: Hashable, Sendable {
        var change: Change
        var at: Date
        var fromAim: TakeFacts.Aim?
        var fromZoom: Double?
        /// It is back where it was.
        var over = false
    }

    private struct Camera: Hashable, Sendable {
        var place: Place?
        var zoom: Zoom?
        var note: Note?
    }

    private var cameras: [MonitorEntryID: Camera] = [:]
    private var lastAt: Date?
    /// The cameras to look at, in the order they were read.
    public private(set) var moved: [Moved] = []

    public init() {}

    public mutating func observe(_ facts: [TakeFacts], at now: Date) {
        let gap = lastAt.map { now.timeIntervalSince($0) } ?? 0
        lastAt = now
        let present = Set(facts.map(\.entry))
        cameras = cameras.filter { present.contains($0.key) }
        for fact in facts {
            // Between takes the operator frames the shots. In the app's Live View, he sees them.
            if fact.recording == false || fact.drivenByApp == true {
                cameras[fact.entry] = nil
                continue
            }
            var camera = cameras[fact.entry] ?? Camera()
            let known = fact.recording == true && !fact.isStale(at: now) && gap <= Self.oldAfter
            if known, fact.following != true {
                look(&camera, at: fact, now)
                zoom(&camera, at: fact, now)
            } else {
                // Nobody knows what it did meanwhile: it has to be still again.
                (camera.place, camera.zoom) = (nil, nil)
            }
            if let note = camera.note, now.timeIntervalSince(note.at) >= Self.toldFor {
                camera.note = nil
            }
            cameras[fact.entry] = camera
        }
        moved = facts.compactMap { fact in
            guard let note = cameras[fact.entry]?.note, !note.over else { return nil }
            return Moved(entry: fact.entry, change: note.change)
        }
    }

    private func look(_ camera: inout Camera, at fact: TakeFacts, _ now: Date) {
        guard let aim = fact.aim, now.timeIntervalSince(aim.at) < Self.oldAfter else {
            camera.place = nil
            return
        }
        if let from = camera.note?.fromAim, Self.degrees(from, aim) <= Self.back {
            camera.note?.over = true
        }
        guard var place = camera.place else {
            camera.place = Place(aim: aim, since: now)
            return
        }
        let away = Self.degrees(place.aim, aim)
        if away <= Self.still {
            place.aim.pan += Self.turn(from: place.aim.pan, to: aim.pan) * Self.wanders
            place.aim.tilt += Self.turn(from: place.aim.tilt, to: aim.tilt) * Self.wanders
            (place.leftAt, place.next, place.nextSince) = (nil, nil, nil)
            camera.place = place
            return
        }
        guard let leftAt = place.leftAt, let next = place.next, let nextSince = place.nextSince
        else {
            if now.timeIntervalSince(place.since) >= Self.stillAfter {
                (place.leftAt, place.next, place.nextSince) = (now, aim, now)
                camera.place = place
            } else {
                camera.place = Place(aim: aim, since: now)
            }
            return
        }
        if Self.degrees(next, aim) > Self.still {
            (place.next, place.nextSince) = (aim, now)
            // It does not settle: this is no knock.
            camera.place =
                now.timeIntervalSince(leftAt) < Self.settlesWithin
                ? place : Place(aim: aim, since: now)
        } else if now.timeIntervalSince(nextSince) >= Self.staysAfter {
            if away > Self.turned {
                tell(&camera, .aim, at: now, fromAim: place.aim) {
                    $0.fromAim.map { Self.degrees($0, aim) <= Self.back } ?? false
                }
            }
            camera.place = Place(aim: aim, since: now)
        }
    }

    private func zoom(_ camera: inout Camera, at fact: TakeFacts, _ now: Date) {
        guard let value = fact.zoom, value > 0 else {
            camera.zoom = nil
            return
        }
        if let from = camera.note?.fromZoom, Self.same(from, value) { camera.note?.over = true }
        guard var zoom = camera.zoom else {
            camera.zoom = Zoom(value: value, since: now)
            return
        }
        if Self.same(zoom.value, value) {
            (zoom.next, zoom.nextSince) = (nil, nil)
            camera.zoom = zoom
            return
        }
        guard let next = zoom.next, let since = zoom.nextSince, Self.same(next, value) else {
            (zoom.next, zoom.nextSince) = (value, now)
            camera.zoom = zoom
            return
        }
        guard now.timeIntervalSince(since) >= Self.staysAfter else { return }
        if since.timeIntervalSince(zoom.since) >= Self.stillAfter {
            tell(&camera, .zoom, at: now, fromZoom: zoom.value) {
                $0.fromZoom.map { Self.same($0, value) } ?? false
            }
        }
        camera.zoom = Zoom(value: value, since: now)
    }

    /// - Parameter returns: whether this change only undoes the one already told.
    private func tell(
        _ camera: inout Camera, _ change: Change, at now: Date,
        fromAim: TakeFacts.Aim? = nil, fromZoom: Double? = nil, returns: (Note) -> Bool
    ) {
        if let note = camera.note, returns(note) { return }
        camera.note = Note(change: change, at: now, fromAim: fromAim, fromZoom: fromZoom)
    }

    /// The angle between two directions. Near the vertical, a turn hardly moves the picture.
    static func degrees(_ a: TakeFacts.Aim, _ b: TakeFacts.Aim) -> Double {
        let level = abs(cos((a.tilt + b.tilt) / 2 * .pi / 180))
        return hypot(turn(from: a.pan, to: b.pan) * level, turn(from: a.tilt, to: b.tilt))
    }

    /// The short way round: from 179 to -179 there are two degrees.
    private static func turn(from: Double, to: Double) -> Double {
        (to - from).remainder(dividingBy: 360)
    }

    private static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= a * sameZoom }
}
