// Modified in 2026. See CHANGES.md at the top of the repository.
import OpenCineCore
import OpenCineDJIApple

#if DEBUG
    import MonitorUI
    import OpenCineAppKit
    import OpenPocketViewCore
    import SwiftUI

    /// An explicit development-only route to the production stage. It bypasses app
    /// startup, camera discovery and persistence, including on a physical review device.
    @MainActor enum MultiviewUIReview {
        static var isActive: Bool {
            ProcessInfo.processInfo.environment["OPV_UI_REVIEW_MULTIVIEW"] == "1"
        }

        /// What the made-up cameras do, if they do anything.
        static var scenario: String? {
            let environment = ProcessInfo.processInfo.environment
            let asked = environment["OPV_UI_REVIEW_MULTIVIEW_SCENARIO"]
            return asked?.isEmpty == false ? asked : nil
        }

        /// With a scenario the cameras count as connected, so the buttons look as they do with real ones.
        /// Nothing is sent: there is no link behind them.
        static let camerasAnswer = isActive && scenario != nil

        static func prepareIfRequested() {
            guard isActive,
                let defaults = UserDefaults(suiteName: "opc.multiview.presentation.review")
            else { return }
            AppDiagnostics.consent.defaults = defaults
            AppDiagnostics.consent.setOptedIn(false)
        }

        static func sessionFromEnvironment() -> MultiviewSession? {
            guard isActive else { return nil }
            let environment = ProcessInfo.processInfo.environment
            let count = Int(environment["OPV_UI_REVIEW_MULTIVIEW_COUNT"] ?? "3") ?? 3
            let session = makeSession(
                count: count,
                layout: environment["OPV_UI_REVIEW_MULTIVIEW_LAYOUT"] == "grid"
                    ? .grid : .centerStage,
                recovering: environment["OPV_UI_REVIEW_MULTIVIEW_RECOVERY"] == "1")
            if MultiviewReviewPhotos.areShown { dress(session) }
            // stopped | notStarted | silent: the take's alert on the second camera.
            switch environment["OPV_UI_REVIEW_MULTIVIEW_ALERT"] {
            case "stopped": session.coordinator.reviewRecordAlert(slot: 1, .stopped)
            case "notStarted": session.coordinator.reviewRecordAlert(slot: 1, .notStarted)
            case "silent": session.coordinator.reviewRecordAlert(slot: 1, .silent)
            default: break
            }
            // The cameras only come alive when a case is asked for: without one the demonstration
            // stays still, as before.
            if let value = scenario {
                MultiviewReviewShoot(session: session, faults: MultiviewReviewFault.named(value))
                    .start()
            }
            return session
        }

        /// With photographs the made-up cameras are the ones of a real shoot: the same body on every
        /// tripod, under the name each one gives over Bluetooth, which is what a tile shows.
        private static func dress(_ session: MultiviewSession) {
            let names = ["4A17", "7C2E", "B903", "51D8"].map { "OsmoPocket4P-\($0)" }
            for (index, tile) in session.tiles.enumerated()
            where tile.camera != nil && index < names.count {
                tile.camera = DjiAppleSighting(
                    id: UUID(), name: names[index],
                    model: .resolve(modelId: 0x22, name: names[index]), modelId: 0x22)
                tile.settings.focusMode = .continuous
                tile.settings.colorMode = .dLog
                tile.latestSettings = tile.settings
            }
        }

        static func makeSession(
            count: Int = 3, layout: MultiviewLayout = .centerStage, recovering: Bool = false
        ) -> MultiviewSession {
            let session = MultiviewSession(
                resetCamera: { _ in true }, saveStage: { _ in true }, loadNetwork: { _, _ in nil },
                lastNetwork: { nil })
            session.takeValues = nil
            session.networkConfigured = true
            session.ssid = "Review network"
            session.layout = layout
            let names = ["Wide", "Close-up", "Side angle", "Overhead"]
            let models = [0x22, 0x20, 0x19, 0x21]
            for index in 0..<min(4, max(0, count)) {
                let tile = session.tiles[index]
                tile.camera = DjiAppleSighting(
                    id: UUID(), name: names[index],
                    model: .resolve(modelId: models[index], name: names[index]),
                    modelId: models[index])
                tile.hasPicture = true
                tile.networkVerified = true
                tile.status = MultiviewCopy.live
                tile.settings.iso = [400, 800, 200, 1600][index]
                // One ISO report sets both, as on a camera; the controls read the index.
                tile.settings.isoIndex = [.iso400, .iso800, .iso200, .iso1600][index]
                tile.settings.shutterDenom = 50
                tile.settings.shootingMode = Int(ShootingMode.video.rawValue)
                tile.settings.whiteBalance = .custom(kelvin: 5600, tint: 0)
                tile.settings.whiteBalanceKelvin = 5600
                tile.settings.whiteBalanceTint = 0
                tile.settings.focusMode = index == 2 ? nil : .continuous
                tile.settings.timecodeValue =
                    index == 2
                    ? nil : CameraTimecode(hours: 14, minutes: 32, seconds: 8, frames: 12)
                tile.settings.batteryPercent = [87, 72, 64, 91][index]
                tile.settings.storageTotalMb = 128 * 1024
                tile.settings.storageFreeMb = [96, 73, 52, 110][index] * 1024
                tile.settings.videoResolution = VideoResolution(rawValue: 0x10)
                tile.settings.fps = 25
                tile.settings.colorMode = index == 2 ? .dLogM : .dLog2
                tile.recordingObservation = (index == 0, Date())
                tile.settings.recordElapsedSec = index == 0 ? 24 : 0
                tile.latestSettings = tile.settings
                // No driver or control host: hardware actions stay unavailable.
                tile.recordingAvailable = false
            }
            if recovering, count > 1 {
                session.tiles[1].recovering = true
                session.tiles[1].status = "Restoring picture…"
            }
            return session
        }
    }

    /// What is wrong with one of the made-up cameras: `OPV_UI_REVIEW_MULTIVIEW_SCENARIO`, one or
    /// several joined with "+", by its name here or by its Spanish one. Every other value is the same on
    /// all of them.
    enum MultiviewReviewFault: String, CaseIterable {
        /// Nothing: the cameras match.
        case matching = "iguales"
        /// B records 30p.
        case fps
        /// B is in slow motion.
        case slowMotion = "lenta"
        /// C records upright.
        case vertical
        /// B has minutes of card left.
        case card = "tarjeta"
        /// C runs out of battery, and does not charge.
        case battery = "bateria"
        /// C is heard for five seconds and then goes flat, while the others hear a voice.
        case mute = "mudo"
        /// The cameras record, one after the other; B stops by itself after eight seconds and
        /// comes back ten later; an order stops them all. Then again.
        case rolling = "grabando"
        /// With the one above, nobody stops: the whole take goes well.
        case steady = "limpia"
        /// Automatic ISO on all of them; B may climb to 6400 and the others to 1600.
        case ceiling = "techo"
        /// C, still until then, points eight degrees aside from the second 40 on.
        case nudged = "giro"
        /// Nothing more: the cards always fill while the cameras record.
        case space = "espacio"
        /// The same, but B hardly writes anything.
        case unsaved = "noguarda"
        /// One take like the ones of `rolling`, and nothing records after it: the room only murmurs.
        case pause = "pausa"
        /// The same, and half a minute after the stop it sounds again as in the take.
        case unrecorded = "suena"

        static func named(_ value: String) -> Set<Self> {
            Set(value.lowercased().split(whereSeparator: { "+, ".contains($0) }).compactMap { word in
                allCases.first { $0.rawValue == word || "\($0)".lowercased() == word }
            })
        }
    }

    /// The demonstration's heartbeat: once a second it writes what each made-up camera would
    /// report and lets the stage read it, so warnings, report and «Ready?» work without cameras.
    @MainActor final class MultiviewReviewShoot {
        private weak var session: MultiviewSession?
        private let faults: Set<MultiviewReviewFault>

        init(session: MultiviewSession, faults: Set<MultiviewReviewFault>) {
            self.session = session
            self.faults = faults
        }

        /// Runs while the stage lives; the first second is there before the stage is drawn.
        func start() {
            beat(0)
            Task { @MainActor in
                var second = 1
                while true {
                    try? await Task.sleep(for: .seconds(1))
                    guard session != nil else { return }
                    beat(second)
                    second += 1
                }
            }
        }

        /// The seconds of one round in which a camera records.
        private static let round = 90
        /// One take and no more.
        private var takesOnce: Bool { !faults.isDisjoint(with: [.pause, .unrecorded]) }
        private var takes: Bool { takesOnce || faults.contains(.rolling) }
        private func place(_ second: Int) -> Int { takesOnce ? second : second % Self.round }
        private func rolls(_ index: Int, at second: Int) -> Bool {
            guard takes else { return false }
            let second = place(second)
            switch index {
            case 0: return (2..<70).contains(second)
            case 1 where !faults.contains(.steady):
                return (3..<11).contains(second) || (21..<70).contains(second)
            default: return (3..<70).contains(second)
            }
        }

        func beat(_ second: Int, at now: Date = Date()) {
            guard let session else { return }
            if takes {
                switch place(second) {
                case 2: session.coordinator.reviewOrder(.start)
                case 70: session.coordinator.reviewOrder(.stop)
                default: break
                }
            }
            for (index, tile) in session.tiles.enumerated() where tile.camera != nil {
                var status = tile.settings
                report(&status, index: index, second: second, now: now)
                tile.settings = status
                tile.latestSettings = status
                let aside = index == 2 && faults.contains(.nudged) && second >= 40
                tile.pose.yawTenthDeg = aside ? 80 : 0
                tile.pose.pitchTenthDeg = -20
                tile.aimedAt = now
                tile.recordingAvailable = true
                // Last: the stage reads the camera when this one changes.
                tile.recordingObservation = (rolls(index, at: second), now)
                tile.reviewPreview(fresh: true)
            }
            session.coordinator.reviewPulse()
        }

        private func report(_ status: inout CameraStatus, index: Int, second: Int, now: Date) {
            let b = index == 1
            let c = index == 2
            let slow = b && faults.contains(.slowMotion)
            status.shootingMode = Int((slow ? ShootingMode.slowMo : .video).rawValue)
            status.videoResolution = c && faults.contains(.vertical) ? .p3K_9x16 : .p4K
            status.fps = slow ? 100 : b && faults.contains(.fps) ? 30 : 25
            // What a camera offers and has: the match page compares them.
            status.availableVideoFormats = [
                VideoFormat(resolution: .p4K, frameRate: .fps25),
                VideoFormat(resolution: .p4K, frameRate: .fps30),
            ]
            status.videoFormat = VideoFrameRate.fromFps(status.fps).map {
                VideoFormat(resolution: status.videoResolution ?? .p4K, frameRate: $0)
            }
            // A Pocket 4 Pro has no D-Log M.
            status.colorMode = MultiviewReviewPhotos.areShown ? .dLog : .dLogM
            status.expoMode = .manual
            status.iso = 400
            status.isoIndex = .iso400
            status.shutterDenom = 50
            if faults.contains(.ceiling) {
                status.colorMode = .dLog
                status.expoMode = .auto
                status.isoIndex = .auto
                status.iso = 1250
                status.isoLimit = b ? .max6400 : .max1600
            }
            status.whiteBalance = .custom(kelvin: 5600, tint: 0)
            status.focusMode = .continuous
            status.zoomFactorOverride = 1
            status.timecodeValue =
                MultiviewReviewPhotos.areShown
                ? timecode(now) : c ? nil : timecode(now.addingTimeInterval(b ? -7 : 0))

            // A minute of a real take in three seconds, so every step is seen in a short capture.
            let taken = (0..<second).filter { rolls(index, at: $0) }.count
            let card = b && faults.contains(.card) ? 700 : [5_400, 8_100, 7_200, 9_000][index]
            status.recordRemainingSec = max(1, card - taken * 20)
            // The gigabytes go with the minutes, at some 105 Mb/s.
            let megabytes = b && faults.contains(.unsaved) ? 10 : 250
            status.storageFreeMb = max(0, card * 25 / 2 - taken * megabytes)
            let battery = c && faults.contains(.battery) ? 23 : [87, 72, 64, 91][index]
            status.batteryPercent = max(1, battery - taken / 3)
            // The clip being recorded: a camera that comes back starts a new one.
            var piece = 0
            while piece < second, rolls(index, at: second - 1 - piece) { piece += 1 }
            status.recordElapsedSec = rolls(index, at: second) ? piece : 0

            let flat = c && faults.contains(.mute) && second >= 5
            // After the only take the room murmurs, until it sounds again.
            let murmurs =
                takesOnce && second >= 70 && !(faults.contains(.unrecorded) && second >= 100)
            let (level, swing): (Double, Double) = murmurs ? (-52, 2) : (-30, 12)
            let voice = level + swing * sin(Double(second) * 1.7 + Double(index) * 0.2)
            let channel =
                flat ? AudioMeterChannel.silent : AudioMeterChannel(levelDB: voice, peakDB: voice + 6)
            status.audioMeters = AudioMeterLevels(left: channel, right: channel)
        }

        private func timecode(_ date: Date) -> CameraTimecode {
            let parts = Calendar.current.dateComponents(
                [.hour, .minute, .second, .nanosecond], from: date)
            return CameraTimecode(
                hours: parts.hour ?? 0, minutes: parts.minute ?? 0, seconds: parts.second ?? 0,
                frames: min(24, (parts.nanosecond ?? 0) / 40_000_000))
        }
    }

    struct MultiviewUIReviewRoot: View {
        @State private var model = AppModel()
        var body: some View { MultiviewView().environment(model) }
    }

    /// `OPV_UI_REVIEW_PICTURES`: a folder with camara-a.jpg, camara-b.jpg… to show as the cameras'
    /// pictures. The UI walk passes the one of its own bundle, so the app never carries them.
    @MainActor enum MultiviewReviewPhotos {
        private static let folder = ProcessInfo.processInfo.environment["OPV_UI_REVIEW_PICTURES"]
        private static let photos: [UIImage?] = ["a", "b", "c", "d"].map { letter in
            folder.flatMap { UIImage(contentsOfFile: "\($0)/camara-\(letter).jpg") }
        }
        static let areShown = photos.contains { $0 != nil }
        static func photo(_ index: Int) -> UIImage? {
            photos.indices.contains(index) ? photos[index] : nil
        }
    }

    /// Static artwork checks picture framing without opening a file or a second
    /// decoder. The real display-layer host remains mounted beneath this fixture.
    struct MultiviewUIReviewPicture: View {
        let index: Int
        let fill: Bool

        var body: some View {
            GeometryReader { geometry in
                let width =
                    fill
                    ? max(geometry.size.width, geometry.size.height * 16 / 9)
                    : min(geometry.size.width, geometry.size.height * 16 / 9)
                Group {
                    if let photo = MultiviewReviewPhotos.photo(index) {
                        Image(uiImage: photo).resizable().scaledToFill()
                    } else {
                        Canvas { context, size in
                            context.fill(
                                Path(CGRect(origin: .zero, size: size)),
                                with: .linearGradient(
                                    Gradient(colors: [Color(red: 0.23, green: 0.36, blue: 0.41), .black]),
                                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                            for column in 0..<7 {
                                let height = size.height * (0.18 + Double((column + index) % 4) * 0.1)
                                let rect = CGRect(
                                    x: CGFloat(column) * size.width / 7, y: size.height * 0.8 - height,
                                    width: size.width / 8, height: height)
                                context.fill(Path(rect), with: .color(.white.opacity(0.16)))
                            }
                            let subject = CGRect(
                                x: size.width * (0.4 + Double(index) * 0.07), y: size.height * 0.37,
                                width: size.width * 0.11, height: size.height * 0.45)
                            context.fill(
                                Path(roundedRect: subject, cornerRadius: size.height * 0.05),
                                with: .color(Color(red: 0.72, green: 0.39, blue: 0.2)))
                        }
                    }
                }
                .frame(width: width, height: width * 9 / 16)
                .clipped()
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
            .background(.black)
            .accessibilityHidden(true)
        }
    }
#endif
