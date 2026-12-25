import OpenCineAppKit
import OpenCineCore
import OpenCineDJIApple
import OpenCineMulticam
import OpenPocketViewCore
import XCTest

@testable import OpenPocketCine

/// What the take's rules are told about each camera, and the demonstration that feeds them.
@MainActor final class MultiviewTakeFactsTests: XCTestCase {
    func testFactsCarryWhatTheCameraReportedAndNothingElse() throws {
        let session = MultiviewUIReview.makeSession(count: 3)
        let facts = try XCTUnwrap(session.takeFacts(slot: 0))
        XCTAssertEqual(facts.entry, session.tiles[0].member.entryID)
        XCTAssertEqual(facts.letter, "A")
        XCTAssertEqual(facts.name, "Wide")
        XCTAssertEqual(facts.mode, .video)
        XCTAssertEqual(facts.resolution, "4K")
        XCTAssertEqual(facts.fps, 25)
        XCTAssertEqual(facts.vertical, false)
        XCTAssertEqual(facts.balance, .kelvin(5600, tint: 0))
        XCTAssertEqual(facts.iso, 400)
        XCTAssertEqual(facts.shutter, 50)
        XCTAssertEqual(facts.batteryPercent, 87)
        XCTAssertEqual(facts.timecode, "14:32:08:12")
        XCTAssertEqual(facts.recording, true)
        XCTAssertFalse(facts.isStale(at: Date()))
        // This demonstration never says these.
        XCTAssertNil(facts.exposure)
        XCTAssertNil(facts.cardSeconds, "the wire's zero is not a full card")
        XCTAssertNil(facts.audio)
        XCTAssertNil(facts.charging)
        XCTAssertNil(facts.lens)
        XCTAssertNil(session.takeFacts(slot: 3), "an empty tile has no facts")
    }

    func testACameraThatHasSaidNothingIsUnknownAndStale() throws {
        let session = MultiviewUIReview.makeSession(count: 1)
        let tile = session.tiles[0]
        tile.settings = CameraStatus()
        tile.latestSettings = CameraStatus()
        tile.recordingObservation = nil
        let facts = try XCTUnwrap(session.takeFacts(slot: 0))
        XCTAssertTrue(facts.isStale(at: Date()))
        XCTAssertNil(facts.mode)
        XCTAssertNil(facts.playingBack)
        XCTAssertNil(facts.recording)
        XCTAssertNil(facts.fps)
        XCTAssertNil(facts.vertical)
        XCTAssertNil(facts.batteryPercent)
        XCTAssertNil(facts.freeBytes)
    }

    func testTheLettersFollowTheOperatorsOrder() {
        let session = MultiviewUIReview.makeSession(count: 2)
        XCTAssertEqual(session.tiles.prefix(2).map(\.letter), ["A", "B"])
        session.presentation.move(1, to: 0)
        XCTAssertEqual(session.takeFacts(slot: 1)?.letter, "A")
        XCTAssertEqual(session.tiles.prefix(2).map(\.letter), ["B", "A"])
    }

    func testWhereTheCameraPointsHasTheHourOfItsOwnReport() throws {
        let session = MultiviewUIReview.makeSession(count: 1)
        let tile = session.tiles[0]
        tile.pose.yawTenthDeg = -485
        tile.pose.pitchTenthDeg = 120
        XCTAssertNil(session.takeFacts(slot: 0)?.aim, "an angle without its hour may be old")
        let at = Date(timeIntervalSince1970: 1_000)
        tile.aimedAt = at
        XCTAssertEqual(
            session.takeFacts(slot: 0)?.aim, TakeFacts.Aim(pan: -48.5, tilt: 12, at: at))
        tile.settings.zoomFactorOverride = 2.5
        tile.latestSettings = tile.settings
        XCTAssertEqual(session.takeFacts(slot: 0)?.zoom, 2.5)
    }

    func testFollowingIsUnknownUntilTheCameraHasFollowedSomebody() {
        let session = MultiviewUIReview.makeSession(count: 1)
        XCTAssertNil(session.takeFacts(slot: 0)?.following)
        XCTAssertEqual(session.takeFacts(slot: 0)?.drivenByApp, false)
        session.tiles[0].followedAt = Date()
        XCTAssertEqual(session.takeFacts(slot: 0)?.following, true)
        session.tiles[0].followedAt = Date().addingTimeInterval(-5)
        XCTAssertEqual(session.takeFacts(slot: 0)?.following, false)
    }

    func testTheCeilingIsSaidOnlyWhereTheISOMoves() {
        let session = MultiviewUIReview.makeSession(count: 1)
        let tile = session.tiles[0]
        tile.latestSettings.colorMode = .dLog
        tile.latestSettings.isoLimit = .max1600
        tile.latestSettings.expoMode = .manual
        XCTAssertNil(session.takeFacts(slot: 0)?.isoCeiling, "a fixed ISO has none")
        tile.latestSettings.expoMode = .auto
        XCTAssertEqual(session.takeFacts(slot: 0)?.isoCeiling, 1_600)
    }

    func testTheTakesToolsKeepTheirValuesApartAndTheDemonstrationKeepsNone() throws {
        let session = MultiviewUIReview.makeSession(count: 1)
        session.keepTakeValue(Data([1]), .runSheet)
        XCTAssertNil(session.takeValue(.runSheet))

        let suite = "multiview.tests.takeValues"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        session.takeValues = defaults
        session.keepTakeValue(Data([1]), .runSheet)
        session.keepTakeValue(Data([2]), .pause)
        XCTAssertEqual(session.takeValue(.runSheet), Data([1]))
        XCTAssertNil(session.takeValue(.batteryPace))
        session.keepTakeValue(nil, .runSheet)
        XCTAssertNil(session.takeValue(.runSheet))
        XCTAssertEqual(session.takeValue(.pause), Data([2]))
    }

    func testEveryShootingModeHasItsNeutralName() {
        let expected: [(ShootingMode, TakeFacts.Mode)] = [
            (.video, .video), (.superNight, .video), (.slowMo, .slowMotion),
            (.timeLapse, .timelapse), (.hyperLapse, .hyperlapse), (.photo, .photo),
            (.livePhoto, .photo),
        ]
        for (mode, neutral) in expected {
            XCTAssertEqual(TakeFacts.Mode(shootingMode: Int(mode.rawValue)), neutral)
        }
        XCTAssertEqual(TakeFacts.Mode(shootingMode: 0x7E), .other)
        XCTAssertNil(TakeFacts.Mode(shootingMode: -1), "not reported yet")
    }

    func testTheModeComesBeforeTheFormatOnlyWhenItIsNotPlainVideo() {
        var status = CameraStatus()
        status.videoResolution = .p4K
        status.fps = 25
        status.colorMode = .dLogM
        func format() -> String {
            MultiviewTelemetryPresentation(settings: status, power: .unknown).format
        }
        let plain = "4K 25p · \(ColorMode.dLogM.label)"
        XCTAssertEqual(format(), plain, "an unreported mode is not made up")
        status.shootingMode = Int(ShootingMode.video.rawValue)
        XCTAssertEqual(format(), plain)
        status.shootingMode = Int(ShootingMode.slowMo.rawValue)
        XCTAssertEqual(format(), "SlowMo · \(plain)")
        status.shootingMode = Int(ShootingMode.timeLapse.rawValue)
        XCTAssertEqual(format(), "TimeLapse · \(plain)")
    }

    func testTheTilesShowTheLevelsTheirCameraReports() throws {
        let session = MultiviewUIReview.makeSession(count: 1)
        XCTAssertTrue(session.reportsAudioLevels)
        XCTAssertNil(session.readings(slot: 0)?.audio, "no report is not silence")
        session.tiles[0].settings.audioMeters = AudioMeterLevels(
            left: AudioMeterChannel(levelDB: -20, peakDB: -12),
            right: AudioMeterChannel(levelDB: -24, peakDB: -18))
        let audio = try XCTUnwrap(session.readings(slot: 0)?.audio)
        XCTAssertEqual(audio.left.peak, -12)
        XCTAssertEqual(session.takeFacts(slot: 0)?.audioPeak, -12)
    }

    // MARK: The demonstration

    private func facts(
        _ faults: Set<MultiviewReviewFault>, second: Int = 0
    ) throws -> [TakeFacts] {
        let session = MultiviewUIReview.makeSession(count: 3)
        MultiviewReviewShoot(session: session, faults: faults).beat(second)
        let pulse = try XCTUnwrap(session.coordinator.lastTakePulse)
        XCTAssertEqual(pulse.facts.map(\.letter), ["A", "B", "C"])
        XCTAssertTrue(pulse.facts.allSatisfy { !$0.isStale(at: pulse.at) })
        return pulse.facts
    }

    func testTheDemonstrationsFaultsAreReadFromTheirNames() {
        XCTAssertEqual(MultiviewReviewFault.named("tarjeta+grabando"), [.card, .rolling])
        XCTAssertEqual(MultiviewReviewFault.named("iguales"), [.matching])
        XCTAssertEqual(MultiviewReviewFault.named("otra"), [])
    }

    func testMatchingCamerasMatchAndEachFaultTouchesOneCamera() throws {
        let same = try facts([.matching])
        XCTAssertEqual(Set(same.map(\.fps)), [25])
        XCTAssertEqual(Set(same.map(\.resolution)), ["4K"])
        XCTAssertEqual(Set(same.map(\.mode)), [.video])
        XCTAssertEqual(Set(same.map(\.vertical)), [false])
        XCTAssertEqual(Set(same.map(\.color)).count, 1)
        XCTAssertEqual(same.map(\.recording), [false, false, false])
        XCTAssertTrue(same.allSatisfy { $0.audio != nil && ($0.cardSeconds ?? 0) >= 5_400 })

        XCTAssertEqual(try facts([.fps]).map(\.fps), [25, 30, 25])
        XCTAssertEqual(try facts([.slowMotion]).map(\.mode), [.video, .slowMotion, .video])
        XCTAssertEqual(try facts([.vertical]).map(\.vertical), [false, false, true])
        XCTAssertEqual(try facts([.card]).map { ($0.cardSeconds ?? 0) < 900 }, [false, true, false])
        XCTAssertEqual(try facts([.battery]).map { ($0.batteryPercent ?? 0) < 30 }, [false, false, true])
        let floor = AudioMeterChannel.silent.levelDB
        XCTAssertEqual(try facts([.mute], second: 4).map { $0.audioPeak == floor }, [false, false, false])
        XCTAssertEqual(try facts([.mute], second: 5).map { $0.audioPeak == floor }, [false, false, true])
    }

    func testTheGigCasesTouchOnlyWhatTheyName() throws {
        XCTAssertEqual(try facts([.matching]).map(\.isoCeiling), [nil, nil, nil])
        XCTAssertEqual(try facts([.ceiling]).map(\.isoCeiling), [1_600, 6_400, 1_600])
        XCTAssertEqual(try facts([.nudged], second: 39).map { $0.aim?.pan }, [0, 0, 0])
        XCTAssertEqual(try facts([.nudged], second: 40).map { $0.aim?.pan }, [0, 0, 8])

        /// Megabytes gone from each card thirty seconds into the round.
        func written(_ fault: MultiviewReviewFault) throws -> [Int] {
            let before = try facts([fault, .rolling])
            let after = try facts([fault, .rolling], second: 30)
            return try zip(before, after).map {
                let (full, left) = (try XCTUnwrap($0.freeBytes), try XCTUnwrap($1.freeBytes))
                return Int(full - left) / 1_048_576
            }
        }
        XCTAssertEqual(try written(.space), [7_000, 4_250, 6_750])
        XCTAssertEqual(try written(.unsaved), [7_000, 170, 6_750])
        // Any take spends its card; only «unsaved» has a camera that hardly writes.
        XCTAssertEqual(try written(.battery), [7_000, 4_250, 6_750])
    }

    func testThePauseHasOneTakeAndTheRoomSoundsAgainOnlyWhenAsked() throws {
        XCTAssertEqual(try facts([.pause], second: 30).map(\.recording), [true, true, true])
        for second in [70, 92, 200] {
            XCTAssertEqual(try facts([.pause], second: second).map(\.recording), [false, false, false])
        }
        func loud(_ fault: MultiviewReviewFault, _ second: Int) throws -> [Bool] {
            try facts([fault], second: second).map { ($0.audioPeak ?? -60) > -40 }
        }
        XCTAssertEqual(try loud(.pause, 60), [true, true, true])
        XCTAssertEqual(try loud(.pause, 120), [false, false, false])
        XCTAssertEqual(try loud(.unrecorded, 80), [false, false, false])
        XCTAssertEqual(try loud(.unrecorded, 120), [true, true, true])
    }

    func testTheDemonstrationsTakeStartsInTurnAndBStopsByItself() {
        let session = MultiviewUIReview.makeSession(count: 3)
        let shoot = MultiviewReviewShoot(session: session, faults: [.rolling])
        // The stage keeps real time: these seconds only choose what the cameras say.
        func recording(_ second: Int) -> [Bool?] {
            shoot.beat(second)
            return session.coordinator.lastTakePulse?.facts.map(\.recording) ?? []
        }
        XCTAssertEqual(recording(0), [false, false, false])
        XCTAssertEqual(recording(2), [true, false, false])
        XCTAssertTrue(session.coordinator.recordWatch.isWatching)
        XCTAssertEqual(recording(3), [true, true, true])
        XCTAssertEqual(recording(11), [true, false, true])
        XCTAssertEqual(recording(21), [true, true, true])
        XCTAssertEqual(recording(70), [false, false, false])
        XCTAssertFalse(session.coordinator.recordWatch.isWatching, "an order stopped them")
    }
}
