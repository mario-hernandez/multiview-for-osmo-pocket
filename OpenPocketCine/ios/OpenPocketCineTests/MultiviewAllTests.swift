import OpenCineDJIApple
import OpenPocketViewCore
import XCTest

@testable import OpenPocketCine

/// The page that sets the light of every camera: what it chooses and remembers, its words, and the
/// reading of the ISO ceiling it leans on. What it sends is in `MultiviewAllSendTests`.
@MainActor final class MultiviewAllTests: XCTestCase {
    /// The session of the tile under test, alive while it is.
    private var stage: MultiviewSession?

    private func status(_ change: (inout CameraStatus) -> Void = { _ in }) -> CameraStatus {
        var status = CameraStatus()
        status.shootingMode = Int(ShootingMode.video.rawValue)
        status.colorMode = .dLog
        status.expoMode = .auto
        status.isoIndex = .auto
        status.iso = 1250
        status.isoLimit = .max6400
        status.shutterDenom = 50
        status.whiteBalance = .custom(kelvin: 5600, tint: 0)
        change(&status)
        return status
    }

    private func store() throws -> UserDefaults {
        let name = "MultiviewAllTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }

    // MARK: The choice

    func testAFixedISOAndACeilingAreNeverSentTogether() {
        var choice = MultiviewAllChoice()
        XCTAssertTrue(choice.values.isEmpty)
        choice.balance = MultiviewAllChoice.byHand(4400)
        choice.shutter = 50
        choice.iso = .native
        let balance = CameraMatchValue.whiteBalance(.custom(kelvin: 4400, tint: 0))
        XCTAssertEqual(choice.values, [.nativeISO, .shutter(50), balance])
        XCTAssertNil(choice.ceiling)
        choice.iso = .upTo(.max1600)
        XCTAssertEqual(choice.values, [.isoLimit(.max1600), .shutter(50), balance])
        XCTAssertEqual(choice.ceiling, 1600)
    }

    func testTheDegreesStayOnTheCamerasOwnLadder() {
        XCTAssertNil(MultiviewAllChoice.byHand(0))
        XCTAssertNil(MultiviewAllChoice.byHand(1900))
        XCTAssertNil(MultiviewAllChoice.byHand(10_100))
        XCTAssertNil(MultiviewAllChoice.byHand(4050))
        XCTAssertEqual(MultiviewAllChoice.byHand(2000), .custom(kelvin: 2000, tint: 0))
    }

    func testLikeAIsWhatAUsesNowWithItsTint() {
        let fixed = status { $0.whiteBalance = .custom(kelvin: 4100, tint: 12) }
        XCTAssertEqual(
            MultiviewAllChoice.balance(like: fixed), .custom(kelvin: 4100, tint: 12),
            "A is already there: it is not touched")
        let automatic = status {
            $0.whiteBalance = .auto(tint: 3)
            $0.whiteBalanceTint = 3
            $0.autoWhiteBalanceKelvin = 4130
        }
        XCTAssertEqual(
            MultiviewAllChoice.balance(like: automatic), .custom(kelvin: 4100, tint: 3))
    }

    /// An automatic balance carries zero degrees of its own: they must never go to a camera.
    func testLikeAIsNothingWhileADoesNotSayItsDegrees() {
        let silent = status {
            $0.whiteBalance = .auto
            $0.autoWhiteBalanceKelvin = -1
        }
        XCTAssertNil(MultiviewAllChoice.balance(like: silent))
        XCTAssertNil(MultiviewAllChoice.balance(like: status { $0.whiteBalance = nil }))
        var choice = MultiviewAllChoice()
        choice.balance = .auto
        XCTAssertTrue(choice.values.isEmpty)
    }

    // MARK: Between sessions

    func testTheLastChoiceIsKept() throws {
        let defaults = try store()
        XCTAssertEqual(MultiviewAllChoice.load(defaults), MultiviewAllChoice())
        var choice = MultiviewAllChoice()
        choice.iso = .native
        choice.shutter = 100
        choice.balance = .custom(kelvin: 4100, tint: -7)
        choice.save(defaults)
        XCTAssertEqual(MultiviewAllChoice.load(defaults), choice, "«native», not a number")
        choice = MultiviewAllChoice()
        choice.iso = .upTo(.max3200)
        choice.save(defaults)
        XCTAssertEqual(MultiviewAllChoice.load(defaults), choice, "and what he leaves is gone")
        XCTAssertEqual(MultiviewAllChoice.load(nil), MultiviewAllChoice())
    }

    func testAKeptValueThatIsNoLongerAChoiceIsLeftOut() throws {
        let defaults = try store()
        defaults.set("12800", forKey: "multiview.all.iso")
        defaults.set(60, forKey: "multiview.all.shutter")
        defaults.set(0, forKey: "multiview.all.kelvin")
        XCTAssertEqual(MultiviewAllChoice.load(defaults), MultiviewAllChoice())
        defaults.set(12_000, forKey: "multiview.all.kelvin")
        XCTAssertNil(MultiviewAllChoice.load(defaults).balance)
    }

    func testTheCeilingHeWantsIsTheLastOneSent() {
        let session = MultiviewUIReview.makeSession(count: 3)
        XCTAssertNil(session.chosenISOCeiling)
        var choice = MultiviewAllChoice()
        choice.iso = .upTo(.max1600)
        session.keepAll(choice)
        XCTAssertEqual(session.chosenISOCeiling, 1600)
        choice.iso = .native
        session.keepAll(choice)
        XCTAssertNil(session.chosenISOCeiling)
    }

    // MARK: The words

    func testACameraSaysItsColorAndWhatItHas() {
        XCTAssertEqual(
            MultiviewAllCopy.title("A", .dLog), "A \u{00B7} D-Log \u{00B7} native 400 \u{2605}")
        XCTAssertEqual(MultiviewAllCopy.title("B", nil), "B")
        XCTAssertFalse(
            MultiviewAllCopy.title("C", .normal).contains("native"), "none is published")
        XCTAssertEqual(
            MultiviewAllCopy.now(status()),
            "Now: ISO 1250 \u{00B7} up to 6400 \u{00B7} 1/50 \u{00B7} 5600K")
        let automatic = status {
            $0.isoLimit = nil
            $0.whiteBalance = .auto
            $0.autoWhiteBalanceKelvin = 4100
        }
        XCTAssertEqual(
            MultiviewAllCopy.now(automatic),
            "Now: ISO 1250 \u{00B7} ceiling not known yet \u{00B7} 1/50 \u{00B7} automatic (4100K)")
    }

    func testItIsAtItsCeilingOnlyWhileItsISOMoves() {
        XCTAssertFalse(MultiviewAllCopy.isAtCeiling(status()))
        XCTAssertTrue(MultiviewAllCopy.isAtCeiling(status { $0.iso = 6400 }))
        XCTAssertFalse(MultiviewAllCopy.isAtCeiling(status { $0.isoLimit = nil }))
        let fixed = status {
            $0.expoMode = .manual
            $0.isoIndex = .iso6400
            $0.iso = 6400
        }
        XCTAssertFalse(MultiviewAllCopy.isAtCeiling(fixed))
    }

    func testHowDarkItGoesIsCountedInWholeStops() {
        XCTAssertEqual(MultiviewAllCopy.drop(iso: 6400, ceiling: 1600), 2)
        XCTAssertNil(MultiviewAllCopy.drop(iso: 1250, ceiling: 1600))
        XCTAssertNil(MultiviewAllCopy.drop(iso: 1600, ceiling: 1600))
        XCTAssertNil(MultiviewAllCopy.drop(iso: 2500, ceiling: 1600), "less than one")
        XCTAssertEqual(MultiviewAllCopy.over(1600, base: 400), "+2 stops")
        XCTAssertEqual(MultiviewAllCopy.over(800, base: 400), "+1 stop")
        XCTAssertNil(MultiviewAllCopy.over(1600, base: 1600))
        XCTAssertNil(MultiviewAllCopy.over(1600, base: nil), "they do not share one")
    }

    func testTheQuestionSaysHowTheLightWillJump() {
        func stops(_ values: [CameraMatchValue], _ status: CameraStatus) -> Int {
            MultiviewAllCopy.stops(
                values.map { .init(value: $0, before: nil, verdict: .change) }, on: status)
        }
        XCTAssertEqual(stops([.isoLimit(.max1600)], status { $0.iso = 6400 }), -2)
        XCTAssertEqual(stops([.isoLimit(.max1600)], status()), 0)
        let manual = status {
            $0.expoMode = .manual
            $0.isoIndex = .iso1600
            $0.iso = 1600
        }
        XCTAssertEqual(stops([.nativeISO], manual), -2)
        XCTAssertEqual(stops([.nativeISO, .shutter(100)], manual), -3)
        XCTAssertEqual(stops([.shutter(100)], manual), -1)
        var climbing = manual
        climbing.isoIndex = .auto
        XCTAssertEqual(stops([.shutter(100)], climbing), 0, "its ISO makes up for it")
        var low = manual
        low.colorMode = .dLog2
        low.isoIndex = .iso400
        low.iso = 400
        XCTAssertEqual(stops([.nativeISO], low), 2)

        XCTAssertNil(MultiviewAllCopy.jump("B", 0))
        XCTAssertEqual(MultiviewAllCopy.jump("B", -1), "B will go 1 stop darker at once.")
        XCTAssertEqual(MultiviewAllCopy.jump("B", -2), "B will go 2 stops darker at once.")
        XCTAssertEqual(MultiviewAllCopy.jump("C", 2), "C will go 2 stops brighter at once.")
    }

    func testANativeISOIsSaidWithItsNumberAndWhyItIsNotSent() {
        let manual = status {
            $0.expoMode = .manual
            $0.isoIndex = .iso800
            $0.iso = 800
        }
        let native = MultiviewMatcher.Step(
            value: .nativeISO, before: .iso(.iso800), verdict: .change)
        XCTAssertEqual(MultiviewAllCopy.change(native, on: manual), "ISO 800 \u{2192} ISO 400")
        XCTAssertNil(MultiviewAllCopy.note(native))
        func note(_ value: CameraMatchValue, _ why: CameraMatchSkip) -> String? {
            MultiviewAllCopy.note(.init(value: value, before: nil, verdict: .blocked(why)))
        }
        XCTAssertEqual(
            note(.nativeISO, .staysAutomatic),
            "Its exposure is automatic: the ISO cannot be fixed. Choose a ceiling instead")
        XCTAssertEqual(
            note(.shutter(50), .staysAutomatic), "Its shutter is on automatic: not sent")
        XCTAssertEqual(
            note(.isoLimit(.max1600), .isoIsFixed), "Its ISO is fixed: it does not climb by itself")
    }

    // MARK: The reading of the ceiling

    /// A tile with its link up, whose camera answers a reading only when the test does.
    private func linked(
        _ reads: @escaping @MainActor () -> Void
    ) -> MultiviewSession.Tile {
        let session = MultiviewUIReview.makeSession(count: 1)
        stage = session
        let tile = session.tiles[0]
        tile.driver = DjiAppleDatalink(port: 9004, tcpPoke: false, pairingToken: "")
        tile.controlLinkUp = true
        tile.latestSettings = status { $0.isoLimit = nil }
        tile.readIsoLimit = { _ in
            reads()
            return 7
        }
        return tile
    }

    private func borrowed(_ tile: MultiviewSession.Tile) -> AppModel {
        AppModel(session: OpenPocketCine.CameraSession(borrowing: tile.decoder, controlsOnly: true))
    }

    private func say(_ limit: IsoLimit, _ tile: MultiviewSession.Tile) {
        tile.updateSettings(
            Duml.Frame(
                sender: 0, receiver: 0, seq: 7, flags: 0x80, cmdSet: 2, cmdId: 0x8E,
                payload: [0, 0, 1, 0x0F, 0, 1, limit.rawValue]))
    }

    func testTheCeilingIsReadOnceInFiveSeconds() {
        var reads = 0
        let tile = linked { reads += 1 }
        tile.pollIsoLimit()
        say(.max1600, tile)
        XCTAssertEqual(tile.latestSettings.isoLimit, .max1600)
        for _ in 0..<4 { tile.pollIsoLimit() }
        XCTAssertEqual(reads, 1)
        tile.pollIsoLimit()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(tile.latestSettings.isoLimit, .max1600)
    }

    func testThreeReadingsWithoutAnAnswerAndItIsNotKnown() {
        var reads = 0
        let tile = linked { reads += 1 }
        tile.pollIsoLimit()
        say(.max1600, tile)
        for _ in 0..<4 { tile.pollIsoLimit() }
        // It is not waited five seconds more for each one.
        for _ in 0..<3 { tile.pollIsoLimit() }
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(tile.latestSettings.isoLimit, .max1600)
        tile.pollIsoLimit()
        XCTAssertNil(tile.latestSettings.isoLimit)
        for _ in 0..<10 { tile.pollIsoLimit() }
        XCTAssertEqual(reads, 6, "one in five seconds again, not one each second for ever")
        say(.max800, tile)
        tile.pollIsoLimit()
        XCTAssertEqual(tile.latestSettings.isoLimit, .max800)
    }

    func testAnotherColorForgetsItAndAsksAtOnce() {
        var reads = 0
        let tile = linked { reads += 1 }
        tile.pollIsoLimit()
        say(.max6400, tile)
        tile.latestSettings.colorMode = .normal
        tile.pollIsoLimit()
        XCTAssertEqual(reads, 2)
        XCTAssertNil(tile.latestSettings.isoLimit)
    }

    func testAFixedISOIsNotAsked() {
        var reads = 0
        let tile = linked { reads += 1 }
        tile.latestSettings.expoMode = .manual
        tile.latestSettings.isoIndex = .iso400
        tile.latestSettings.isoLimit = .max6400
        for _ in 0..<6 { tile.pollIsoLimit() }
        XCTAssertEqual(reads, 0)
        XCTAssertNil(tile.latestSettings.isoLimit, "what it said before is old when it moves again")
    }

    func testAnOpenEditorOrLiveViewIsLeftAlone() {
        var reads = 0
        let tile = linked { reads += 1 }
        tile.controlsModel = borrowed(tile)
        tile.pollIsoLimit()
        XCTAssertEqual(reads, 0)
        tile.retireControls()
        tile.liveModel = borrowed(tile)
        tile.pollIsoLimit()
        XCTAssertEqual(reads, 0)
        tile.liveModel = nil
        tile.pollIsoLimit()
        XCTAssertEqual(reads, 1)
    }

    func testAnEditorThatClosesIsFollowedByAReading() {
        var reads = 0
        let tile = linked { reads += 1 }
        tile.pollIsoLimit()
        say(.max6400, tile)
        tile.pollIsoLimit()
        tile.controlsModel = borrowed(tile)
        tile.retireControls()
        XCTAssertEqual(tile.latestSettings.isoLimit, .max6400, "the copier closes its own here")
        tile.pollIsoLimit()
        XCTAssertEqual(reads, 2)
    }

    func testForgettingItAsksNowAndAgainUntilItAnswers() {
        var reads = 0
        let tile = linked { reads += 1 }
        tile.pollIsoLimit()
        say(.max6400, tile)
        tile.forgetIsoLimit()
        XCTAssertNil(tile.latestSettings.isoLimit)
        XCTAssertEqual(reads, 2)
        tile.pollIsoLimit()
        XCTAssertEqual(reads, 3, "it has not answered yet")
        say(.max1600, tile)
        tile.pollIsoLimit()
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(tile.latestSettings.isoLimit, .max1600)
    }
}
