import OpenCineAppKit
import OpenCineCore
import OpenCineCoreTestSupport
import OpenCineDJIApple
import OpenCineHostedTestSupport
import OpenPocketViewCore
import XCTest

@testable import OpenPocketCine

/// The copier against three made-up Pocket 4 Pro that confirm, refuse, keep quiet, answer through
/// another camera or lose their link, on a clock that moves only with its waits. No camera is used.
@MainActor final class MultiviewMatcherTests: XCTestCase {
    private static let format = VideoFormat(resolution: .p4K, frameRate: .fps25)
    private static let balance = WhiteBalance.custom(kelvin: 5600, tint: 0)
    /// What A has, in the order it is copied.
    private static let everything: [CameraMatchValue] = [
        .format(format), .color(.dLog2), .exposure(.manual), .iso(.iso400), .shutter(50),
        .whiteBalance(balance), .focus(.continuous),
    ]
    /// A camera with nothing in common with A.
    nonisolated private static func other(_ status: inout CameraStatus) {
        let format = VideoFormat(resolution: .p1080, frameRate: .fps50)
        status.videoFormat = format
        status.videoResolution = format.resolution
        status.fps = 50
        status.colorMode = .dLog
        status.expoMode = .auto
        status.isoIndex = .auto
        status.iso = 800
        status.shutterDenom = 100
        status.whiteBalance = .auto
        status.focusMode = .single
    }

    // MARK: What is sent, and when it is done

    func testCopiesOneCameraAtATimeInTheOrderThatDoesNotUndoItself() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.set(2, Self.other)
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.slot), [1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2])
        XCTAssertEqual(cameras.orders.map(\.value), Self.everything + Self.everything)
        XCTAssertEqual(cameras.matcher.report.map(\.letter), ["B", "C"])
        XCTAssertEqual(cameras.outcomes(1), [.done, .done, .done, .done, .done, .done, .done])
        XCTAssertEqual(cameras.outcomes(2), [.done, .done, .done, .done, .done, .done, .done])
        cameras.assertClosed()
    }

    func testAValueIsDoneOnlyWhenItsCameraSaysSo() async {
        let cameras = FakeCameras()
        cameras.set(1) { $0.whiteBalance = .auto }
        cameras.answer = { _ in }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 1, "nothing is repeated by itself")
        XCTAssertEqual(cameras.outcome(1, .whiteBalance), .unconfirmed)
        XCTAssertEqual(cameras.outcome(1, .focus), .already)
        XCTAssertGreaterThanOrEqual(cameras.elapsed, MultiviewMatcher.window)
        cameras.assertClosed()
    }

    func testAWordThatComesLateStillCounts() async {
        let cameras = FakeCameras()
        cameras.set(1) {
            $0.whiteBalance = .auto
            $0.focusMode = .single
        }
        cameras.answer = { [unowned cameras] order in
            guard order.value.setting == .whiteBalance else { return }
            cameras.after(.seconds(9)) { cameras.report(order.value, on: order.slot) }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.outcome(1, .whiteBalance), .done)
        XCTAssertEqual(cameras.outcome(1, .focus), .unconfirmed)
    }

    func testARefusalIsSaidAndTheRestGoesOn() async {
        let cameras = FakeCameras()
        cameras.set(1) {
            $0.whiteBalance = .auto
            $0.focusMode = .single
        }
        cameras.answer = { [unowned cameras] order in
            if order.value.setting == .whiteBalance {
                cameras.refuse(order.value, on: order.slot)
            } else {
                cameras.take(order)
            }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.outcome(1, .whiteBalance), .refused)
        XCTAssertEqual(cameras.outcome(1, .focus), .done)
        XCTAssertLessThan(cameras.elapsed, MultiviewMatcher.window, "a no is not waited out")
    }

    func testAnotherCamerasWordProvesNothing() async {
        let cameras = FakeCameras()
        cameras.set(1) { $0.whiteBalance = .auto }
        cameras.set(2) { $0.whiteBalance = .auto }
        cameras.answer = { [unowned cameras] order in
            cameras.refuse(order.value, on: 2)
            cameras.after(.milliseconds(500)) { cameras.report(order.value, on: 2) }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.slot), [1])
        XCTAssertEqual(cameras.outcome(1, .whiteBalance), .unconfirmed)
        XCTAssertEqual(cameras.outcome(2, .whiteBalance), .already)
    }

    func testAValueMovedByAnotherIsPutBackOnce() async {
        let cameras = FakeCameras()
        cameras.set(1) { $0.colorMode = .dLog }
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            // The new color brings its own ISO, after the ISO had been looked at.
            if order.value.setting == .color {
                cameras.after(.milliseconds(2500)) { cameras.report(.iso(.iso1600), on: 1) }
            }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.value), [.color(.dLog2), .iso(.iso400)])
        XCTAssertEqual(cameras.outcome(1, .iso), .done)
    }

    func testACameraThatInsistsIsNotCalledDone() async {
        let cameras = FakeCameras()
        cameras.set(1) { $0.colorMode = .dLog }
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            let delay: Duration =
                order.value.setting == .color ? .milliseconds(2500) : .milliseconds(1000)
            cameras.after(delay) { cameras.report(.iso(.iso1600), on: 1) }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 2)
        XCTAssertEqual(cameras.outcome(1, .color), .done)
        XCTAssertEqual(cameras.outcome(1, .iso), .unconfirmed)
    }

    /// The exposure is left out on purpose: what a color moves of it is said, not hidden.
    func testWhatAColorMovesIsSaidWhenTheExposureIsLeftOut() async throws {
        let cameras = FakeCameras()
        cameras.set(1) { $0.colorMode = .dLog }
        cameras.set(2) { $0.focusMode = .single }
        cameras.matcher.groups = [.color, .focus]
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            // On B the app's native ISO rule goes with the color; on C somebody turns the ISO.
            cameras.after(.milliseconds(500)) {
                cameras.report(.iso(order.slot == 1 ? .iso1600 : .iso800), on: order.slot)
            }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.value), [.color(.dLog2), .focus(.continuous)])
        XCTAssertEqual(cameras.outcome(1, .color), .done)
        let moved = try XCTUnwrap(cameras.shown(1, .iso))
        XCTAssertEqual(MultiviewMatchCopy.change(moved), "ISO 400 \u{2192} ISO 1600")
        XCTAssertEqual(moved.outcome, .done)
        XCTAssertNil(cameras.shown(1, .shutter), "it did not move")
        XCTAssertNil(cameras.shown(2, .iso), "the copy did not do that")
        cameras.assertClosed()
    }

    // MARK: What stops it

    func testNothingIsSentWhileAnyCameraMayBeRecording() async {
        let states: [(String, @MainActor (MultiviewSession) -> Void)] = [
            ("C records", { $0.tiles[2].recordingObservation = (true, Date()) }),
            ("an order for all is under way", { $0.groupRecordingBusy = true }),
            ("an order for one is under way", { $0.tiles[1].recordingBusy = true }),
            ("B was told to start", { $0.coordinator.reviewRecordAlert(slot: 1, .notStarted) }),
        ]
        for (name, begin) in states {
            let cameras = FakeCameras()
            cameras.set(1, Self.other)
            begin(cameras.session)
            XCTAssertEqual(cameras.matcher.obstacle(cameras.session), .recording, name)
            await cameras.matcher.match(cameras.session)
            XCTAssertTrue(cameras.orders.isEmpty, name)
            XCTAssertTrue(cameras.matcher.report.isEmpty, name)
            cameras.assertClosed()
        }
    }

    func testATakeThatStartsMidwayStopsEverything() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.set(2, Self.other)
        cameras.answer = { [unowned cameras] order in
            if order.value.setting == .exposure {
                cameras.after(.milliseconds(100)) {
                    cameras.session.tiles[0].recordingObservation = (true, Date())
                }
            } else {
                cameras.take(order)
            }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 3)
        let left = CameraMatchOutcome.skipped(.recording)
        XCTAssertEqual(cameras.outcomes(1), [.done, .done, .unconfirmed, left, left, left, left])
        XCTAssertEqual(cameras.outcomes(2), [left, left, left, left, left, left, left])
        cameras.assertClosed()
    }

    func testALostLinkCostsThatCameraOnly() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.set(2, Self.other)
        cameras.answer = { [unowned cameras] order in
            if order.slot == 1, order.value.setting == .color {
                cameras.after(.milliseconds(300)) {
                    cameras.session.tiles[1].driver = FakeCameras.link(9)
                }
            } else {
                cameras.take(order)
            }
        }
        await cameras.matcher.match(cameras.session)
        let left = CameraMatchOutcome.skipped(.noControl)
        XCTAssertEqual(cameras.outcomes(1), [.done, .unconfirmed, left, left, left, left, left])
        XCTAssertEqual(cameras.outcomes(2), [.done, .done, .done, .done, .done, .done, .done])
        XCTAssertEqual(cameras.orders.map(\.slot), [1, 1, 2, 2, 2, 2, 2, 2, 2])
        cameras.assertClosed()
    }

    func testStopLeavesTheRestUnsent() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.set(2, Self.other)
        cameras.answer = { [unowned cameras] order in
            if order.value.setting == .color {
                cameras.matcher.stop()
            } else {
                cameras.take(order)
            }
        }
        cameras.matcher.start(cameras.session)
        let ended = await HostedCondition.wait {
            !cameras.matcher.running && !cameras.matcher.report.isEmpty
        }
        XCTAssertTrue(ended)
        XCTAssertEqual(cameras.orders.count, 2)
        let left = CameraMatchOutcome.skipped(.stopped)
        XCTAssertEqual(cameras.outcomes(1), [.done, .unconfirmed, left, left, left, left, left])
        XCTAssertEqual(cameras.outcomes(2), [left, left, left, left, left, left, left])
        cameras.assertClosed()
    }

    func testADoubleTapIsOnePress() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            guard order.value.setting == .color else { return }
            XCTAssertTrue(cameras.matcher.press(cameras.session), "this one stops it")
        }
        XCTAssertTrue(cameras.matcher.press(cameras.session))
        XCTAssertFalse(cameras.matcher.press(cameras.session), "it would stop at once")
        let stopped = await HostedCondition.wait {
            !cameras.matcher.running && !cameras.matcher.report.isEmpty
        }
        XCTAssertTrue(stopped)
        XCTAssertEqual(cameras.orders.count, 2)
        XCTAssertFalse(cameras.matcher.press(cameras.session), "it would send the rest after all")

        cameras.pass(.seconds(1))
        cameras.answer = { [unowned cameras] in cameras.take($0) }
        XCTAssertTrue(cameras.matcher.press(cameras.session))
        let copied = await HostedCondition.wait {
            !cameras.matcher.running
                && cameras.outcomes(1).allSatisfy { $0?.isConfirmed == true }
        }
        XCTAssertTrue(copied)
    }

    func testLeavingTheAppEndsTheCopyForAll() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.set(2, Self.other)
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            cameras.session.applicationActive = false
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 1)
        let left = CameraMatchOutcome.skipped(.stopped)
        XCTAssertEqual(cameras.outcomes(1), [.done, left, left, left, left, left, left])
        XCTAssertEqual(
            cameras.outcomes(2), [left, left, left, left, left, left, left],
            "C is connected: it is the app that is not there")
        cameras.assertClosed()
    }

    func testAGlanceAwayOnlyMakesItWait() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            guard order.value.setting == .format else { return }
            cameras.session.applicationActive = false
            cameras.after(.seconds(5)) { cameras.session.applicationActive = true }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.outcomes(1), [.done, .done, .done, .done, .done, .done, .done])
    }

    func testAPhoneThatSleptSendsNothingMore() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.set(2, Self.other)
        cameras.answer = { [unowned cameras] _ in cameras.asleep = .seconds(60) }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 1, "a camera may be recording since")
        XCTAssertEqual(cameras.outcome(1, .format), .unconfirmed)
        XCTAssertEqual(cameras.outcome(1, .color), .skipped(.stopped))
        XCTAssertEqual(cameras.outcome(2, .format), .skipped(.stopped))
        cameras.assertClosed()
    }

    func testRemovingOneAndReorderingMidwayMixesNoCameras() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.set(2, Self.other)
        cameras.answer = { [unowned cameras] order in
            if order.slot == 1, order.value.setting == .color {
                cameras.after(.milliseconds(300)) {
                    cameras.session.tiles[1].camera = nil
                    cameras.session.presentation.move(2, to: 0)
                }
            } else {
                cameras.take(order)
            }
        }
        await cameras.matcher.match(cameras.session)
        let left = CameraMatchOutcome.skipped(.noControl)
        XCTAssertEqual(cameras.outcomes(1), [.done, .unconfirmed, left, left, left, left, left])
        // C still takes what A had when it was pressed, though C is the first one now.
        XCTAssertEqual(cameras.orders.filter { $0.slot == 2 }.map(\.value), Self.everything)
        XCTAssertEqual(cameras.outcomes(2), [.done, .done, .done, .done, .done, .done, .done])
        cameras.assertClosed()
    }

    func testSettingsOpenedMeanwhileAreTheOperators() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.set(2, Self.other)
        cameras.answer = { [unowned cameras] _ in
            cameras.after(.milliseconds(100)) {
                cameras.session.openCameraSettings(cameras.session.tiles[0])
            }
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 1)
        XCTAssertEqual(cameras.outcome(1, .format), .unconfirmed)
        XCTAssertEqual(cameras.outcome(1, .color), .skipped(.stopped))
        XCTAssertEqual(cameras.outcome(2, .format), .skipped(.stopped))
        XCTAssertNotNil(cameras.session.tiles[0].controlsModel, "it stays open")
        XCTAssertNil(cameras.session.tiles[1].controlsModel)
        cameras.session.closeCameraSettings()
    }

    // MARK: What is not sent

    func testEqualCamerasOpenNoEditor() async throws {
        let cameras = FakeCameras()
        let open = try XCTUnwrap(
            cameras.session.openCameraSettings(cameras.session.tiles[0]))
        await cameras.matcher.match(cameras.session)
        XCTAssertTrue(cameras.orders.isEmpty)
        XCTAssertTrue(cameras.matcher.report.allSatisfy { !$0.hasChanges })
        XCTAssertEqual(Set(cameras.outcomes(1)), [.already])
        XCTAssertTrue(
            cameras.session.tiles[0].controlsModel === open,
            "opening another one would have closed it")
        cameras.session.closeCameraSettings()
    }

    func testAShootingModeIsNeverChanged() async {
        let slow = Int(ShootingMode.slowMo.rawValue)
        let cameras = FakeCameras()
        cameras.set(1) {
            Self.other(&$0)
            $0.shootingMode = slow
        }
        cameras.set(2) { $0.focusMode = .single }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.slot), [2])
        XCTAssertEqual(Set(cameras.outcomes(1)), [.skipped(.notInVideo)])
        XCTAssertEqual(cameras.session.tiles[1].latestSettings.shootingMode, slow)

        cameras.set(0) { $0.shootingMode = slow }
        XCTAssertEqual(cameras.matcher.obstacle(cameras.session), .notInVideo)
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 1, "nor is a camera in slow motion copied")
    }

    func testDLog2IsLeftOutOnATeleAndTheRestIsCopied() async {
        let cameras = FakeCameras()
        cameras.set(1) {
            $0.colorMode = .dLog
            $0.focusMode = .single
            $0.zoomFactorOverride = 3
        }
        XCTAssertEqual(cameras.matcher.otherLenses(cameras.session), ["B"])
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.value), [.focus(.continuous)])
        XCTAssertEqual(cameras.outcome(1, .color), .skipped(.dLog2NeedsWide))
        XCTAssertEqual(cameras.outcome(1, .focus), .done)
    }

    func testACameraWithoutItsLinkIsLeftOut() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.session.tiles[1].controlHost = nil
        cameras.set(2) { $0.focusMode = .single }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.slot), [2])
        XCTAssertEqual(Set(cameras.outcomes(1)), [.skipped(.noControl)])
    }

    func testACameraThatIsQuietIsNotCalledEqual() async {
        let cameras = FakeCameras()
        // Its last values are A's, and they are old.
        cameras.session.tiles[1].recordingAvailable = false
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(Set(cameras.outcomes(1)), [.skipped(.noControl)])
        XCTAssertEqual(Set(cameras.outcomes(2)), [.already])
    }

    func testACameraThatIsNotAnsweringIsNotCopied() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.session.tiles[0].recordingObservation = (false, Date().addingTimeInterval(-10))
        XCTAssertEqual(cameras.matcher.obstacle(cameras.session), .silent)
        await cameras.matcher.match(cameras.session)
        XCTAssertTrue(cameras.orders.isEmpty)
    }

    // MARK: What is chosen

    func testOnlyWhatIsTickedIsCopied() async {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        cameras.matcher.groups = [.whiteBalance]
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.value), [.whiteBalance(Self.balance)])
    }

    func testAnyCameraCanBeTheOneToCopy() async {
        let cameras = FakeCameras()
        let warm = WhiteBalance.custom(kelvin: 4300, tint: 5)
        cameras.set(2) { $0.whiteBalance = warm }
        cameras.matcher.reference = cameras.session.tiles[2].id
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.slot), [0, 1])
        XCTAssertEqual(
            cameras.orders.map(\.value), [.whiteBalance(warm), .whiteBalance(warm)])
        XCTAssertEqual(cameras.matcher.report.map(\.letter), ["A", "B"])
    }

    func testWhatAHasOnAutomaticIsFixedOnItFirst() async {
        let cameras = FakeCameras()
        cameras.set(0) {
            $0.expoMode = .auto
            $0.isoIndex = .auto
            $0.whiteBalance = .auto
            $0.whiteBalanceTint = 0
            $0.autoWhiteBalanceKelvin = 5600
        }
        XCTAssertTrue(cameras.matcher.hasAutomatic(cameras.session))
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.slot), [0, 0, 0], "B and C already had them")
        XCTAssertEqual(
            cameras.orders.map(\.value),
            [.exposure(.manual), .iso(.iso400), .whiteBalance(Self.balance)])
        XCTAssertEqual(cameras.matcher.report.map(\.letter), ["A", "B", "C"])
        XCTAssertFalse(cameras.matcher.hasAutomatic(cameras.session))

        cameras.set(0) { $0.expoMode = .auto }
        cameras.matcher.fixesAutomatic = false
        XCTAssertTrue(cameras.matcher.report.isEmpty, "another choice, another page")
        XCTAssertEqual(cameras.matcher.cameras(cameras.session).map(\.letter), ["B", "C"])
    }

    // MARK: The page

    func testTheResultFollowsWhatTheCameraSaysLater() async throws {
        let cameras = FakeCameras()
        cameras.set(1) { $0.whiteBalance = .auto }
        cameras.set(2) { $0.whiteBalance = .auto }
        cameras.answer = { [unowned cameras] in if $0.slot == 1 { cameras.take($0) } }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.shown(1, .whiteBalance)?.outcome, .done)
        XCTAssertEqual(cameras.shown(2, .whiteBalance)?.outcome, .unconfirmed)

        cameras.report(.whiteBalance(.custom(kelvin: 4000, tint: 0)), on: 1)
        cameras.report(.whiteBalance(Self.balance), on: 2)
        let b = try XCTUnwrap(cameras.shown(1, .whiteBalance))
        XCTAssertNil(b.outcome, "it is no longer done")
        XCTAssertEqual(b.verdict, .change)
        XCTAssertEqual(cameras.shown(2, .whiteBalance)?.outcome, .already)
    }

    func testAReasonThatIsOverIsNotRepeated() async throws {
        let cameras = FakeCameras()
        cameras.set(1) {
            $0.colorMode = .dLog
            $0.zoomFactorOverride = 3
        }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.shown(1, .color)?.outcome, .skipped(.dLog2NeedsWide))

        cameras.set(1) { $0.zoomFactorOverride = 1 }
        let b = try XCTUnwrap(cameras.shown(1, .color))
        XCTAssertNil(b.outcome, "it is at 1× now")
        XCTAssertEqual(b.verdict, .change)
    }

    func testAResultIsOnlyAboutTheValueThatWasCopied() async throws {
        let cameras = FakeCameras()
        cameras.set(1) { $0.whiteBalance = .auto }
        cameras.answer = { _ in }
        await cameras.matcher.match(cameras.session)
        XCTAssertEqual(cameras.shown(1, .whiteBalance)?.outcome, .unconfirmed)

        let warm = WhiteBalance.custom(kelvin: 4300, tint: 0)
        cameras.report(.whiteBalance(warm), on: 0)
        let b = try XCTUnwrap(cameras.shown(1, .whiteBalance))
        XCTAssertNil(b.outcome)
        XCTAssertEqual(b.value, .whiteBalance(warm))
    }

    func testAReasonForTheWholeCameraIsSaidOnce() {
        func steps(_ skip: CameraMatchSkip) -> [MultiviewMatcher.Step] {
            Self.everything.map { .init(value: $0, before: nil, verdict: .blocked(skip)) }
        }
        XCTAssertEqual(MultiviewMatchCopy.onlyReason(steps(.notInVideo)), .notInVideo)
        XCTAssertEqual(MultiviewMatchCopy.onlyReason(steps(.noControl)), .noControl)
        XCTAssertNil(MultiviewMatchCopy.onlyReason(steps(.dLog2NeedsWide)), "that names a value")
        XCTAssertNil(MultiviewMatchCopy.onlyReason([]))
        var mixed = steps(.stopped)
        mixed[0].outcome = .done
        XCTAssertNil(MultiviewMatchCopy.onlyReason(mixed))
    }

    // MARK: The real editor

    func testEachValueGoesThroughTheEditorsOwnMethods() throws {
        let cameras = FakeCameras()
        cameras.set(1, Self.other)
        let model = try XCTUnwrap(
            cameras.session.openCameraSettings(cameras.session.tiles[1]))
        defer { cameras.session.closeCameraSettings() }
        let editor = model.session
        for value in Self.everything { MultiviewMatcher.send(value, through: editor) }
        XCTAssertNotEqual(editor.controlNote, "not live")
        XCTAssertTrue(editor.isFormatPinActive)
        XCTAssertEqual(editor.status.expoMode, .manual)
        XCTAssertEqual(editor.pendingWhiteBalance, Self.balance)
        XCTAssertEqual(editor.status.focusMode, .continuous)
        XCTAssertTrue(
            Self.everything.allSatisfy {
                !$0.isReported(by: cameras.session.tiles[1].latestSettings)
            }, "what the editor shows is not the camera's word")
    }
}

/// The same copier with values picked for every camera (the settings popup's «All»), against the
/// same made-up cameras. Here they start in D-Log on automatic exposure, and may climb to ISO 6400.
@MainActor final class MultiviewAllSendTests: XCTestCase {
    private static let ceiling = CameraMatchValue.isoLimit(.max1600)
    private static let warm = CameraMatchValue.whiteBalance(.custom(kelvin: 4000, tint: 0))

    /// Picks a ceiling of 1600 and 4000K unless the test says otherwise.
    private func automatic(_ picked: [CameraMatchValue]? = nil) -> FakeCameras {
        let cameras = FakeCameras()
        for slot in 0..<3 { cameras.climb(slot, to: .max6400) }
        cameras.all.picked = picked ?? [Self.ceiling, Self.warm]
        return cameras
    }

    private func roll(_ cameras: FakeCameras, _ slots: [Int] = [0, 1, 2]) {
        for slot in slots { cameras.session.tiles[slot].recordingObservation = (true, Date()) }
    }

    // MARK: What is sent, and when it is done

    func testEveryCameraTakesItAndTheFirstOneToo() async {
        let cameras = automatic()
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.slot), [0, 0, 1, 1, 2, 2])
        XCTAssertEqual(
            cameras.orders.map(\.value),
            [Self.ceiling, Self.warm, Self.ceiling, Self.warm, Self.ceiling, Self.warm])
        XCTAssertEqual(cameras.all.report.map(\.letter), ["A", "B", "C"])
        for slot in 0..<3 {
            XCTAssertEqual(cameras.outcomes(slot, in: cameras.all), [.done, .done])
        }
        XCTAssertEqual(MultiviewAllAction.now(cameras.session), .already)
        cameras.assertClosed()
    }

    func testACeilingIsReadBackHalfASecondLaterAndThenEverySecond() async {
        let cameras = automatic([Self.ceiling])
        cameras.set(1) { $0.isoLimit = .max1600 }
        cameras.set(2) { $0.isoLimit = .max1600 }
        cameras.ceilings = [.max6400, .max1600, .max1600]
        var sentAt = Duration.zero
        cameras.answer = { [unowned cameras] order in
            sentAt = cameras.elapsed
            cameras.after(.milliseconds(2200)) { cameras.report(order.value, on: order.slot) }
        }
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.orders.map(\.slot), [0])
        let after = cameras.reads.filter { $0.slot == 0 && $0.at > sentAt }.map { $0.at - sentAt }
        XCTAssertEqual(
            after, [.milliseconds(500), .milliseconds(1500), .milliseconds(2500)],
            "and not once more after it said it")
        XCTAssertEqual(cameras.outcomes(0, in: cameras.all), [.done])
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.already])
    }

    func testAnAcknowledgedCeilingIsNotDoneWhileTheCameraSaysTheOldOne() async {
        let cameras = automatic()
        cameras.answer = { [unowned cameras] order in
            if order.slot == 1, order.value.setting == .isoLimit { return }
            cameras.take(order)
        }
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.unconfirmed, .done])
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [.done, .done])
        XCTAssertGreaterThanOrEqual(cameras.elapsed, MultiviewMatcher.window)
        cameras.assertClosed()
    }

    func testOneThatRefusesDoesNotStopTheOthers() async {
        let cameras = automatic([Self.ceiling])
        cameras.answer = { [unowned cameras] order in
            if order.slot == 1 {
                cameras.refuse(order.value, on: 1)
            } else {
                cameras.take(order)
            }
        }
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.outcomes(0, in: cameras.all), [.done])
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.refused])
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [.done])
        XCTAssertLessThan(cameras.elapsed, MultiviewMatcher.window, "a no is not waited out")
    }

    /// The readings of the ceiling, and of the picture's flip, travel under the same number.
    func testANoToAReadingIsNotANoToTheCeiling() async {
        for mine in [true, false] {
            let cameras = automatic([Self.ceiling])
            cameras.answer = { [unowned cameras] order in
                if mine { cameras.failedReads = 1 } else { cameras.refuse(order.value, on: order.slot) }
                cameras.take(order)
            }
            await cameras.all.match(cameras.session)
            for slot in 0..<3 {
                XCTAssertEqual(cameras.outcomes(slot, in: cameras.all), [.done], "mine: \(mine)")
            }
        }
    }

    /// The operator lowers A in its own tab, goes to «All» and picks what A had before.
    func testACeilingChangedElsewhereIsNotTakenForTheOldOne() async {
        let cameras = automatic([.isoLimit(.max6400)])
        cameras.ceilings[0] = .max1600
        XCTAssertEqual(
            cameras.session.tiles[0].latestSettings.isoLimit, .max6400, "nobody has told the app")
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.orders, [.init(slot: 0, value: .isoLimit(.max6400))])
        XCTAssertEqual(cameras.outcomes(0, in: cameras.all), [.done])
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.already])
    }

    func testACameraThatDoesNotSayItsCeilingIsNotCalledEqual() async {
        let cameras = automatic([.isoLimit(.max6400), Self.warm])
        cameras.ceilings[1] = nil
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.skipped(.notReported), .done])
        XCTAssertNil(cameras.session.tiles[1].latestSettings.isoLimit)
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [.already, .done])
    }

    func testAFixedISOTakesNoCeilingButTakesTheRest() async {
        let cameras = automatic()
        cameras.set(1) {
            $0.colorMode = .dLog2
            $0.expoMode = .manual
            $0.isoIndex = .iso1600
            $0.iso = 1600
        }
        await cameras.all.match(cameras.session)
        XCTAssertEqual(
            cameras.orders.filter { $0.slot == 1 }.map(\.value), [Self.warm])
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.skipped(.isoIsFixed), .done])
        XCTAssertFalse(cameras.reads.contains { $0.slot == 1 }, "there is nothing to read")
    }

    func testATintLeftOnOneCameraGoesAndIsSeenBeforeItDoes() async throws {
        let cameras = automatic([Self.warm])
        cameras.set(1) { $0.whiteBalance = .custom(kelvin: 5600, tint: 12) }
        let id = cameras.session.tiles[1].id
        let shown = cameras.all.shown(cameras.session)
        let step = try XCTUnwrap(shown.first { $0.id == id }?.steps.first)
        XCTAssertEqual(
            MultiviewAllCopy.change(step, on: cameras.session.tiles[1].latestSettings),
            "5600K, tint +12 \u{2192} 4000K")
        await cameras.all.match(cameras.session)
        XCTAssertEqual(
            cameras.session.tiles[1].latestSettings.whiteBalance, .custom(kelvin: 4000, tint: 0))
    }

    // MARK: Native, and the shutter

    func testNativeIsEachCamerasOwn() async {
        let cameras = FakeCameras()
        cameras.set(0) { $0.colorMode = .dLog; $0.isoIndex = .iso800; $0.iso = 800 }
        cameras.set(2) { $0.colorMode = .normal }
        cameras.all.picked = [.nativeISO]
        await cameras.all.match(cameras.session)
        XCTAssertEqual(
            cameras.orders,
            [.init(slot: 0, value: .iso(.iso400)), .init(slot: 1, value: .iso(.iso1600))])
        XCTAssertEqual(cameras.outcomes(0, in: cameras.all), [.done])
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.done])
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [.skipped(.noNativeISO)])
    }

    /// On this camera a tap on 3x goes from D-Log2 to D-Log by itself.
    func testNativeFollowsAColorThatChangesOnTheWay() async {
        let cameras = FakeCameras()
        cameras.set(1) { $0.isoIndex = .iso1600; $0.iso = 1600 }
        cameras.set(2) { $0.isoIndex = .iso1600; $0.iso = 1600 }
        cameras.all.picked = [.nativeISO]
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            if order.slot == 0 { cameras.set(1) { $0.colorMode = .dLog } }
        }
        await cameras.all.match(cameras.session)
        XCTAssertEqual(
            cameras.orders,
            [.init(slot: 0, value: .iso(.iso1600)), .init(slot: 1, value: .iso(.iso400))])
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [.already])
    }

    func testNothingIsFixedOnAutomaticExposureExceptInDLog2() async {
        let cameras = automatic([.nativeISO, .shutter(50)])
        cameras.set(1) {
            $0.colorMode = .dLog2
            $0.isoIndex = .iso800
            $0.iso = 800
        }
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.orders, [.init(slot: 1, value: .iso(.iso1600))])
        let stays = CameraMatchOutcome.skipped(.staysAutomatic)
        XCTAssertEqual(cameras.outcomes(0, in: cameras.all), [stays, stays])
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.done, stays])
        for slot in 0..<3 {
            XCTAssertEqual(
                cameras.session.tiles[slot].latestSettings.expoMode, .auto, "it never changes it")
        }
    }

    func testTheShutterGoesToCamerasOnManual() async {
        let cameras = FakeCameras()
        cameras.set(1) { $0.shutterDenom = 60 }
        cameras.all.picked = [.shutter(50)]
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.orders, [.init(slot: 1, value: .shutter(50))])
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.done])
    }

    // MARK: During a take

    func testWithoutAYesNothingIsSentDuringATake() async {
        let cameras = automatic()
        roll(cameras)
        XCTAssertNil(cameras.all.obstacle(cameras.session), "the button has to answer")
        XCTAssertTrue(cameras.all.needsYes(cameras.session))
        XCTAssertEqual(
            MultiviewAllAction.now(cameras.session), .send(["A", "B", "C"], rolling: true))
        await cameras.all.match(cameras.session)
        XCTAssertTrue(cameras.orders.isEmpty)
        cameras.assertClosed()
    }

    func testAYesIsForOneSendingAlone() async {
        let cameras = automatic([Self.warm])
        roll(cameras)
        await cameras.all.match(cameras.session, whileRolling: true)
        XCTAssertEqual(cameras.orders.map(\.slot), [0, 1, 2])
        cameras.all.picked = [.whiteBalance(.custom(kelvin: 3200, tint: 0))]
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 3, "the next one asks again")
    }

    /// The yes came too soon after the last tap, or with an order on its way: it is spent.
    func testAYesThatStartsNothingIsNotKept() async {
        let cameras = automatic([Self.warm])
        roll(cameras)
        cameras.session.groupRecordingBusy = true
        XCTAssertEqual(MultiviewAllAction.now(cameras.session), .ordering)
        await cameras.all.match(cameras.session, whileRolling: true)
        XCTAssertTrue(cameras.orders.isEmpty, "nothing goes out with an order to record")
        cameras.session.groupRecordingBusy = false
        await cameras.all.match(cameras.session)
        XCTAssertTrue(cameras.orders.isEmpty)
    }

    func testAYesNeverStopsWhatIsBeingSent() async {
        let cameras = automatic([Self.warm])
        roll(cameras)
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            cameras.pass(.seconds(1))
            XCTAssertFalse(cameras.all.press(cameras.session, whileRolling: true))
        }
        XCTAssertTrue(cameras.all.press(cameras.session, whileRolling: true))
        let sent = await HostedCondition.wait {
            !cameras.all.running && cameras.all.report.count == 3
        }
        XCTAssertTrue(sent)
        XCTAssertEqual(cameras.orders.map(\.slot), [0, 1, 2])
    }

    /// B fell in the take and the others stopped: nothing records, and B may still be.
    func testACameraThatMayStillBeRecordingAsksForAYesToo() async {
        let cameras = automatic([Self.warm])
        cameras.session.coordinator.reviewRecordAlert(slot: 1, .notStarted)
        XCTAssertFalse(cameras.session.anyRecording)
        XCTAssertEqual(
            MultiviewAllAction.now(cameras.session), .send(["A", "B", "C"], rolling: true))
        await cameras.all.match(cameras.session)
        XCTAssertTrue(cameras.orders.isEmpty)
        await cameras.all.match(cameras.session, whileRolling: true)
        XCTAssertEqual(cameras.orders.map(\.slot), [0, 1, 2])
    }

    func testACameraThatStopsCutsItForAll() async {
        let cameras = automatic()
        roll(cameras)
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            cameras.after(.milliseconds(100)) {
                cameras.session.tiles[1].recordingObservation = (false, Date())
            }
        }
        await cameras.all.match(cameras.session, whileRolling: true)
        XCTAssertEqual(cameras.orders.map(\.slot), [0])
        let left = CameraMatchOutcome.skipped(.recording)
        XCTAssertEqual(cameras.outcomes(0, in: cameras.all).last, left)
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [left, left])
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [left, left])
        cameras.assertClosed()
    }

    func testACameraThatStartsCutsItForAll() async {
        let cameras = automatic([Self.warm])
        roll(cameras, [0, 1])
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            if order.slot == 0 {
                cameras.session.tiles[2].recordingObservation = (true, Date())
            }
        }
        await cameras.all.match(cameras.session, whileRolling: true)
        XCTAssertEqual(cameras.orders.map(\.slot), [0])
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [.skipped(.recording)])
    }

    /// B was coming back when he pressed, and it never stopped recording.
    func testACameraThatComesBackRollingIsNotAnotherTake() async {
        let cameras = automatic([Self.warm])
        roll(cameras, [0, 2])
        cameras.session.tiles[1].recordingObservation = nil
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            if order.slot == 0 {
                cameras.after(.milliseconds(100)) {
                    cameras.session.tiles[1].recordingObservation = (true, Date())
                }
            }
        }
        await cameras.all.match(cameras.session, whileRolling: true)
        XCTAssertEqual(cameras.orders.map(\.slot), [0, 1, 2])
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [.done])
    }

    func testALinkLostDuringATakeCostsThatCameraOnly() async {
        let cameras = automatic([Self.warm])
        roll(cameras)
        cameras.answer = { [unowned cameras] order in
            if order.slot == 1 {
                cameras.after(.milliseconds(100)) {
                    cameras.session.tiles[1].driver = FakeCameras.link(9)
                    cameras.session.tiles[1].controlHost = nil
                }
            } else {
                cameras.take(order)
            }
        }
        await cameras.all.match(cameras.session, whileRolling: true)
        XCTAssertEqual(cameras.orders.map(\.slot), [0, 1, 2])
        XCTAssertEqual(cameras.outcomes(1, in: cameras.all), [.unconfirmed])
        XCTAssertEqual(cameras.outcomes(2, in: cameras.all), [.done])
        cameras.assertClosed()
    }

    // MARK: Beside the copy of one camera

    func testOnlyOneOfTheTwoSendsAtATime() async {
        let cameras = automatic([Self.warm])
        cameras.answer = { [unowned cameras] order in
            cameras.take(order)
            XCTAssertTrue(cameras.session.setsAllNow)
            XCTAssertFalse(cameras.session.copiesSettings, "the wrist has other words for it")
        }
        XCTAssertFalse(cameras.session.setsAllNow)
        await cameras.all.match(cameras.session)
        XCTAssertEqual(cameras.orders.count, 3)
        XCTAssertFalse(cameras.session.setsAllNow)
    }

    // MARK: The page

    /// What was sent at the last shoot is there, and one press sends it.
    func testThePageOpensOnWhatWasLastSentAndSendsNothing() throws {
        let cameras = automatic([])
        let name = "MultiviewAllSendTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var last = MultiviewAllChoice()
        last.iso = .upTo(.max1600)
        last.balance = MultiviewAllChoice.byHand(4000)
        last.save(defaults)
        cameras.session.takeValues = defaults
        XCTAssertEqual(MultiviewAllAction.now(cameras.session), .choose)

        XCTAssertEqual(cameras.session.openAll(), last)
        XCTAssertEqual(cameras.session.chosenISOCeiling, 1600)
        cameras.pass(.milliseconds(100))
        XCTAssertEqual(
            MultiviewAllAction.now(cameras.session), .send(["A", "B", "C"], rolling: false))
        XCTAssertTrue(cameras.orders.isEmpty)
        XCTAssertEqual(cameras.reads.map { $0.slot }, [0, 1, 2], "each one is asked for its ceiling")
    }

    func testTheButtonSaysTheyHaveItOnlyIfTheySaySo() {
        let cameras = automatic([.isoLimit(.max6400)])
        XCTAssertEqual(MultiviewAllAction.now(cameras.session), .already)
        cameras.set(1) { $0.isoLimit = nil }
        XCTAssertEqual(MultiviewAllAction.now(cameras.session), .nothing)
        cameras.all.picked = []
        XCTAssertEqual(MultiviewAllAction.now(cameras.session), .choose)
    }
}

/// Three Pocket 4 Pro that are all alike until a test says otherwise. They answer an order 200 ms
/// later unless `answer` does something else with it; time passes only while the copier waits.
@MainActor private final class FakeCameras {
    struct Order: Equatable {
        let slot: Int
        let value: CameraMatchValue
    }

    let session = MultiviewUIReview.makeSession(count: 3)
    var matcher: MultiviewMatcher { session.matcher }
    var all: MultiviewMatcher { session.forAll }
    /// The ceiling each camera really has: it only says it when it is asked. Nil never answers.
    var ceilings: [IsoLimit?] = [nil, nil, nil]
    /// Every reading of a ceiling, with the time it was asked at.
    private(set) var reads: [(slot: Int, at: Duration)] = []
    /// The next readings are answered with an error.
    var failedReads = 0
    private(set) var orders: [Order] = []
    var answer: @MainActor (Order) -> Void = { _ in }
    /// The next wait takes this much longer: the phone slept through it.
    var asleep: Duration = .zero
    private let time = ManualHostClock()
    private var events: [(at: Duration, run: @MainActor () -> Void)] = []
    private var sequence: UInt16 = 0

    static func link(_ index: Int) -> DjiAppleDatalink {
        DjiAppleDatalink(port: UInt16(9004 + index), tcpPoke: false, pairingToken: "")
    }

    init() {
        for (index, tile) in session.tiles.prefix(3).enumerated() {
            let name = "OsmoPocket4P-\(index)"
            tile.camera = DjiAppleSighting(
                id: UUID(), name: name, model: .resolve(modelId: 0x22, name: name), modelId: 0x22)
            tile.driver = Self.link(index)
            tile.controlHost = "192.0.2.\(index + 1)"
            tile.recordingAvailable = true
            tile.recordingObservation = (false, Date())
            set(index) {
                $0.shootingMode = Int(ShootingMode.video.rawValue)
                $0.videoFormat = VideoFormat(resolution: .p4K, frameRate: .fps25)
                $0.videoResolution = .p4K
                $0.fps = 25
                $0.availableVideoFormats = [
                    VideoFormat(resolution: .p4K, frameRate: .fps25),
                    VideoFormat(resolution: .p1080, frameRate: .fps50),
                ]
                $0.colorMode = .dLog2
                $0.zoomFactorOverride = 1
                $0.expoMode = .manual
                $0.isoIndex = .iso400
                $0.iso = 400
                $0.shutterDenom = 50
                $0.whiteBalance = .custom(kelvin: 5600, tint: 0)
                $0.focusMode = .continuous
            }
        }
        answer = { [unowned self] in self.take($0) }
        let clock = time.clock
        for copier in [matcher, all] {
            copier.transmit = { [unowned self] in self.receive($0, through: $1) }
        }
        for index in ceilings.indices {
            session.tiles[index].readIsoLimit = { [unowned self] _ in self.read(index) }
        }
        let manual = HostClock(
            now: clock.now, date: clock.date,
            sleep: { [weak self] duration in
                try Task.checkCancellation()
                await self?.pass(duration)
                try Task.checkCancellation()
            })
        matcher.clock = manual
        all.clock = manual
    }

    var elapsed: Duration { time.elapsed }

    func set(_ slot: Int, _ change: (inout CameraStatus) -> Void) {
        var status = session.tiles[slot].latestSettings
        change(&status)
        session.tiles[slot].settings = status
        session.tiles[slot].latestSettings = status
    }

    /// D-Log on automatic exposure, at ISO 1250 and free to go up to `limit`.
    func climb(_ slot: Int, to limit: IsoLimit) {
        ceilings[slot] = limit
        set(slot) {
            $0.colorMode = .dLog
            $0.expoMode = .auto
            $0.isoIndex = .auto
            $0.iso = 1250
            $0.isoLimit = limit
        }
    }

    /// The camera answers a reading of its ceiling 50 ms later.
    private func read(_ slot: Int) -> UInt16 {
        sequence += 1
        let asked = sequence
        reads.append((slot: slot, at: time.elapsed))
        let fails = failedReads > 0
        if fails { failedReads -= 1 }
        after(.milliseconds(50)) { [unowned self] in
            guard let limit = self.ceilings[slot] else { return }
            let reply = Duml.Frame(
                sender: 0, receiver: 0, seq: asked, flags: 0x80, cmdSet: 2, cmdId: 0x8E,
                payload: fails ? [0xE3] : [0, 0, 1, 0x0F, 0, 1, limit.rawValue])
            self.session.tiles[slot].responses[asked] = reply
            self.session.tiles[slot].updateSettings(reply)
        }
        return asked
    }

    func after(_ delay: Duration, _ run: @escaping @MainActor () -> Void) {
        events.append((at: time.elapsed + delay, run: run))
    }

    func pass(_ duration: Duration) {
        time.advance(by: duration + asleep)
        asleep = .zero
        let now = time.elapsed
        let due = events.filter { $0.at <= now }
        events.removeAll { $0.at <= now }
        for event in due { event.run() }
    }

    private func receive(_ value: CameraMatchValue, through editor: OpenPocketCine.CameraSession) {
        guard let slot = session.tiles.firstIndex(where: { $0.controlsModel?.session === editor })
        else { return XCTFail("an order without its editor") }
        XCTAssertTrue(editor.controlLinkReady)
        XCTAssertEqual(session.tiles.filter { $0.controlsModel != nil }.count, 1)
        let order = Order(slot: slot, value: value)
        orders.append(order)
        answer(order)
    }

    /// The camera does what it was asked and reports it.
    func take(_ order: Order) {
        after(.milliseconds(200)) { [unowned self] in self.report(order.value, on: order.slot) }
    }

    /// The camera answers `value`'s command with a no.
    func refuse(_ value: CameraMatchValue, on slot: Int) {
        after(.milliseconds(100)) { [unowned self] in
            self.sequence += 1
            self.session.tiles[slot].responses[self.sequence] = Duml.Frame(
                sender: 0, receiver: 0, seq: self.sequence, flags: 0x80, cmdSet: 2,
                cmdId: value.command, payload: [0xE3])
        }
    }

    /// The camera's own report, as it comes on the wire.
    func report(_ value: CameraMatchValue, on slot: Int) {
        let status = session.tiles[slot].latestSettings
        switch value {
        case .format(let format):
            push(
                "cam_video_param_v2", [format.resolution.rawValue, format.frameRate.rawValue],
                slot)
        case .color(let mode): image(mode, status.whiteBalance ?? .auto, slot)
        case .whiteBalance(let balance): image(status.colorMode ?? .normal, balance, slot)
        case .exposure(let mode): exposure(slot) { $0.expoMode = mode }
        case .iso(let index):
            exposure(slot) {
                $0.isoIndex = index
                $0.iso = index.isoValue ?? $0.iso
            }
        case .nativeISO: XCTFail("a camera is given a number")
        // It has it now, and says so only when it is asked.
        case .isoLimit(let limit): ceilings[slot] = limit
        case .shutter(let denominator): exposure(slot) { $0.shutterDenom = denominator }
        case .focus(let mode): push("cam_lens_state", [mode == .single ? 0xB1 : 0xB2], slot)
        }
    }

    private func image(_ color: ColorMode, _ balance: WhiteBalance, _ slot: Int) {
        push("cam_image_effect", [0, 0, color.rawValue, 0] + balance.setPayload, slot)
    }

    private func exposure(_ slot: Int, _ change: (inout CameraStatus) -> Void) {
        var status = session.tiles[slot].latestSettings
        change(&status)
        let shutter = UInt16(status.shutterDenom) | 0x8000
        let iso = UInt16(status.iso)
        var value = [UInt8](repeating: 0, count: 23)
        for at in [2, 20] {
            value[at] = UInt8(shutter & 0xFF)
            value[at + 1] = UInt8(shutter >> 8)
        }
        value[5] = status.isoIndex?.rawValue ?? 0
        value[6] = 0x10
        value[7] = status.expoMode?.rawValue ?? 0
        value[16] = UInt8(iso & 0xFF)
        value[17] = UInt8(iso >> 8)
        push("cam_expo_param", value, slot)
    }

    private func push(_ name: String, _ value: [UInt8], _ slot: Int) {
        session.tiles[slot].updateSettings(
            Duml.Frame(
                sender: 0, receiver: 0, seq: 0, flags: 0, cmdSet: 0, cmdId: 0x99,
                payload: SubscribePush.pack(name: name, value: value)))
    }

    // MARK: What the copier says

    func outcomes(_ slot: Int, in copier: MultiviewMatcher? = nil) -> [CameraMatchOutcome?] {
        let id = session.tiles[slot].id
        return (copier ?? matcher).report.first { $0.id == id }?.steps.map(\.outcome) ?? []
    }

    func outcome(_ slot: Int, _ setting: CameraMatchSetting) -> CameraMatchOutcome? {
        let id = session.tiles[slot].id
        return matcher.report.first { $0.id == id }?.steps.first { $0.id == setting }?.outcome
    }

    func shown(_ slot: Int, _ setting: CameraMatchSetting) -> MultiviewMatcher.Step? {
        let id = session.tiles[slot].id
        return matcher.shown(session).first { $0.id == id }?.steps.first { $0.id == setting }
    }

    /// No editor is left open, and nobody is said to be answering.
    func assertClosed(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            session.tiles.allSatisfy { $0.controlsModel == nil }, file: file, line: line)
        for copier in [matcher, all] {
            XCTAssertFalse(copier.running, file: file, line: line)
            XCTAssertNil(copier.asking, file: file, line: line)
        }
    }
}
