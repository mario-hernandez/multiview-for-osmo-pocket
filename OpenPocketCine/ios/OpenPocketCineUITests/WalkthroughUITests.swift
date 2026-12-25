import OpenCineAppUITesting
import XCTest

/// A walk through what somebody filming with three cameras sees, with the made-up cameras running
/// (`OPV_UI_REVIEW_MULTIVIEW_SCENARIO`) and the app in Spanish. It taps every new button, keeps a
/// screenshot of each screen and checks that the buttons of a take do not cover one another.
///
/// To run it, from the folder that holds `OpenPocketCine.xcodeproj`:
///
///     xcodebuild test -project OpenPocketCine.xcodeproj -scheme OpenPocketCineUIReview \
///         -destination "platform=iOS Simulator,name=iPhone 18 Pro Max" \
///         -only-testing OpenPocketCineUITests/WalkthroughUITests
///
/// The screenshots stay in the test's result bundle.
final class WalkthroughUITests: SharedAppUITestCase {
    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    /// The gallery of the public repository is in English; everything else, in Spanish.
    private var inEnglish = false

    /// The app in one of its two languages, with the cameras' pictures if this test bundle has them.
    private func prepareApp() {
        app = XCUIApplication()
        app.launchArguments =
            inEnglish
            ? ["-AppleLanguages", "(en-US)", "-AppleLocale", "en_GB"]
            : ["-AppleLanguages", "(es-ES)", "-AppleLocale", "es_ES"]
        if let picture = Bundle(for: Self.self).url(forResource: "camara-a", withExtension: "jpg") {
            app.launchEnvironment["OPV_UI_REVIEW_PICTURES"] = picture.deletingLastPathComponent().path
        }
    }

    private func openStage(_ scenario: String, _ orientation: UIDeviceOrientation) {
        prepareApp()
        app.launchEnvironment["OPV_UI_REVIEW_MULTIVIEW"] = "1"
        app.launchEnvironment["OPV_UI_REVIEW_MULTIVIEW_SCENARIO"] = scenario
        app.launch()
        rotate(orientation, settling: app.buttons["multiview.display"])
    }

    private func sideName(_ orientation: UIDeviceOrientation) -> String {
        orientation.isLandscape ? "horizontal" : "vertical"
    }

    /// The buttons somebody needs during a take, and the notices that come up over them.
    private func checkButtons(_ moment: String) {
        let ids = [
            "multiview.ready", "multiview.mark", "multiview.recordAll", "multiview.display",
            "multiview.close", "multiview.recordMissing", "multiview.recordAlert.dismiss",
            "multiview.takeWarning.dismiss",
        ]
        let shown = ids.compactMap { id -> (String, CGRect)? in
            let button = app.buttons[id].firstMatch
            return button.exists && !button.frame.isEmpty ? (id, button.frame) : nil
        }
        for (index, one) in shown.enumerated() {
            XCTAssertTrue(
                app.frame.insetBy(dx: -1, dy: -1).contains(one.1), "\(moment): \(one.0) leaves the screen \(one.1)")
            for other in shown.dropFirst(index + 1) {
                let overlap = one.1.intersection(other.1)
                XCTAssertFalse(
                    overlap.width > 2 && overlap.height > 2, "\(moment): \(one.0) and \(other.0) overlap")
            }
        }
        let record = app.buttons["multiview.recordAll"]
        XCTAssertTrue(record.exists && record.isHittable, "\(moment): the red button cannot be tapped")
    }

    /// If the button is in sight, taps its center without asking `isHittable`: in Settings it says no
    /// for one that shows whole. The caller checks that what had to come up did.
    private func tapButton(_ id: String, _ moment: String) -> Bool {
        let button = app.buttons[id].firstMatch
        let exists = button.waitForExistence(timeout: 6)
        if exists, isInSight(button) {
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else if exists, button.isHittable {
            button.tap()  // It peeks in at the edge: the test scrolls the sheet to it.
        } else {
            XCTFail("\(moment): \(id) cannot be tapped")
            return false
        }
        return true
    }

    private func isInSight(_ button: XCUIElement) -> Bool {
        guard button.exists, !button.frame.isEmpty else { return false }
        return app.frame.insetBy(dx: 0, dy: 34).contains(button.frame)
    }

    private func readyCheck(_ scenario: String, _ orientation: UIDeviceOrientation, match: Bool) {
        openStage(scenario, orientation)
        let side = sideName(orientation)
        XCTAssertTrue(app.buttons["multiview.ready"].waitForExistence(timeout: 10))
        checkButtons("ready check \(scenario) \(side)")
        capture("\(side)-1-escena-\(scenario)")
        guard tapButton("multiview.ready", "ready check \(side)") else { return }
        XCTAssertTrue(
            app.descendants(matching: .any)["multiview.readiness"].waitForExistence(timeout: 5),
            "the \"Ready?\" sheet does not open")
        capture("\(side)-2-listas-\(scenario)")
        guard match, tapButton("multiview.ready.match", "match \(side)") else { return }
        XCTAssertTrue(app.buttons["multiview.match.run"].waitForExistence(timeout: 5))
        capture("\(side)-3-igualar-\(scenario)")
    }

    private func recordTake(_ orientation: UIDeviceOrientation) {
        openStage("grabando+tarjeta+bateria+mudo", orientation)
        let side = sideName(orientation)
        let mark = app.buttons["multiview.mark"]
        XCTAssertTrue(mark.waitForExistence(timeout: 12), "no mark button during the take")
        checkButtons("take \(side)")
        capture("\(side)-4-toma")
        if mark.isHittable { mark.tap() }
        capture("\(side)-5-marca")
        XCTAssertTrue(
            app.descendants(matching: .any)["multiview.recordAlerts"].waitForExistence(timeout: 25),
            "B stops and the red band does not come up")
        checkButtons("red band \(side)")
        capture("\(side)-6-franja-roja")
        let warning = app.descendants(matching: .any)["multiview.takeWarnings"]
        if warning.waitForExistence(timeout: 40) {
            checkButtons("amber warning \(side)")
            capture("\(side)-7-aviso-ambar")
        } else {
            XCTFail("no amber warning in the whole take \(side)")
        }
    }

    func testReadyCheckInPortrait() {
        readyCheck("iguales", .portrait, match: false)
        readyCheck("fps+vertical+tarjeta", .portrait, match: true)
    }

    func testReadyCheckInLandscape() {
        readyCheck("iguales", .landscapeLeft, match: false)
        readyCheck("fps+vertical+tarjeta", .landscapeLeft, match: true)
    }

    func testTakeInPortrait() { recordTake(.portrait) }

    func testTakeInLandscape() { recordTake(.landscapeLeft) }

    // MARK: For live events (24 Dec 2026)

    private func anyElement(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// The panel "All": ISO, shutter and white balance. It sends nothing: made-up cameras do not answer.
    private func allPanel(_ orientation: UIDeviceOrientation) {
        openStage("techo", orientation)
        let side = sideName(orientation)
        let settings = app.buttons["multiview.settings"].firstMatch
        if !settings.waitForExistence(timeout: 5) { app.buttons["multiview.toolbar.expand"].tap() }
        guard tapButton("multiview.settings", "all \(side)"),
            tapButton("multiview.settings.camera.all", "all \(side)")
        else { return }
        let send = app.buttons["multiview.all.run"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 5), "the panel \"All\" does not come up")
        capture("\(side)-12-todas")
        XCTAssertFalse(send.isEnabled, "with nothing picked there is nothing to send")
        for choice in ["iso.1600", "kelvin.4000"] {
            let button = app.buttons["multiview.all.\(choice)"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 3), "\(side): \(choice) is missing")
            if button.exists { button.tap() }
        }
        XCTAssertTrue(isInSight(send), "\(side): the send button does not show whole \(send.frame)")
        XCTAssertTrue(send.isEnabled, "\(side): with something picked it can be sent")
        capture("\(side)-13-todas-elegido")
    }

    func testAllPanelInPortrait() { allPanel(.portrait) }

    func testAllPanelInLandscape() { allPanel(.landscapeLeft) }

    /// Holding DISP darkens the screen; the red band brings it back, and so does a swipe. While a red band
    /// is up the app does not darken, so the second half waits until B records again.
    func testDarkRoom() {
        openStage("grabando", .portrait)
        XCTAssertTrue(app.buttons["multiview.mark"].waitForExistence(timeout: 12))
        let veil = anyElement("multiview.darkRoom")
        let alarm = anyElement("multiview.recordAlerts")
        app.buttons["multiview.display"].press(forDuration: 1.2)
        XCTAssertTrue(veil.waitForExistence(timeout: 3), "holding DISP does not darken the screen")
        XCTAssertTrue(alarm.waitForExistence(timeout: 25))
        XCTAssertTrue(veil.waitForNonExistence(timeout: 3), "the red band does not bring the screen back")
        XCTAssertTrue(app.buttons["multiview.recordMissing"].firstMatch.exists, "B cannot be started again")
        XCTAssertTrue(app.buttons["multiview.recordAll"].isHittable, "the take cannot be stopped")
        capture("vertical-15-alarma-sobre-lo-oscuro")
        XCTAssertTrue(alarm.waitForNonExistence(timeout: 20), "B records again and the red band stays")
        app.buttons["multiview.display"].press(forDuration: 1.2)
        XCTAssertTrue(veil.waitForExistence(timeout: 3), "the second hold does not darken the screen")
        capture("vertical-14-sala-a-oscuras")
        app.swipeUp()
        XCTAssertTrue(veil.waitForNonExistence(timeout: 3), "a swipe does not bring the screen back")
    }

    /// A take of just over a minute in which B hardly saves anything: the receipt and the pause.
    func testReceiptAndPause() {
        openStage("pausa+noguarda", .portrait)
        let receipt = anyElement("multiview.receipt.short")
        XCTAssertTrue(receipt.waitForExistence(timeout: 110), "no receipt after the take")
        checkButtons("receipt")
        capture("vertical-16-recibo")
        XCTAssertTrue(
            anyElement("multiview.pauseNote").waitForExistence(timeout: 80),
            "\"Nothing records\" does not come up")
        checkButtons("pause")
        capture("vertical-17-no-graba-ninguna")
    }

    /// The list of songs or speakers, typed in the "Ready?" sheet.
    func testRunSheet() {
        openStage("iguales", .portrait)
        guard tapButton("multiview.ready", "run sheet") else { return }
        let sheet = anyElement("multiview.readiness")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        app.swipeUp()
        capture("vertical-18-listas-abajo")
        let field = anyElement("multiview.ready.runsheet")
        for _ in 0..<4 where !isInSight(field) { app.swipeUp() }
        guard field.exists else { return XCTFail("the run sheet's field is missing") }
        field.tap()
        field.typeText("Primera\nSegunda\nTercera")
        capture("vertical-19-escaleta")
        XCTAssertTrue(app.buttons["multiview.ready.runsheet.done"].exists, "nothing closes the keyboard")
    }

    // MARK: The gallery of the public repository

    // The README's screens, in English and just as they come out: nothing is retouched here. These tests
    // only take pictures; the ones above check whether something is covered or does not answer.

    private func openForGallery(_ scenario: String, _ orientation: UIDeviceOrientation, grid: Bool = false) {
        inEnglish = true
        prepareApp()
        app.launchEnvironment["OPV_UI_REVIEW_MULTIVIEW"] = "1"
        app.launchEnvironment["OPV_UI_REVIEW_MULTIVIEW_SCENARIO"] = scenario
        if grid { app.launchEnvironment["OPV_UI_REVIEW_MULTIVIEW_LAYOUT"] = "grid" }
        app.launch()
        rotate(orientation, settling: app.buttons["multiview.display"])
    }

    private func pickOnAllPanel(_ moment: String) {
        let settings = app.buttons["multiview.settings"].firstMatch
        if !settings.waitForExistence(timeout: 5) { app.buttons["multiview.toolbar.expand"].tap() }
        guard tapButton("multiview.settings", moment),
            tapButton("multiview.settings.camera.all", moment)
        else { return }
        for id in ["multiview.all.iso.1600", "multiview.all.kelvin.4000"] {
            let button = app.buttons[id].firstMatch
            if button.waitForExistence(timeout: 3) { button.tap() } else { XCTFail("\(moment): \(id) is missing") }
        }
        XCTAssertTrue(app.buttons["multiview.all.run"].firstMatch.isEnabled, "\(moment): nothing was picked")
    }

    func testGalleryBeforeRecording() {
        openForGallery("matching", .portrait)
        XCTAssertFalse(anyElement("multiview.pauseNote").exists, "en-01-stage-portrait: the note of another take")
        capture("en-01-stage-portrait")
        if tapButton("multiview.ready", "gallery") {
            XCTAssertTrue(anyElement("multiview.readiness").waitForExistence(timeout: 5))
            capture("en-02-ready")
            let field = anyElement("multiview.ready.runsheet")
            for _ in 0..<5 where !isInSight(field) { app.swipeUp() }
            if field.exists {
                field.tap()
                // The first time a simulator shows its keyboard, iOS may explain it on top.
                let tip = app.buttons["Continue"].firstMatch
                if tip.waitForExistence(timeout: 1) { tip.tap() }
                field.typeText("Prelude\nSarabande\nGigue")
                capture("en-03-run-sheet")
            } else {
                XCTFail("gallery: no run sheet field")
            }
        }
        openForGallery("fps+vertical+card", .portrait)
        if tapButton("multiview.ready", "gallery") {
            XCTAssertTrue(anyElement("multiview.readiness").waitForExistence(timeout: 5))
            XCTAssertFalse(anyElement("multiview.pauseNote").exists, "en-04-not-ready: the note of another take")
            capture("en-04-not-ready")
            if tapButton("multiview.ready.match", "gallery") {
                XCTAssertTrue(app.buttons["multiview.match.run"].waitForExistence(timeout: 5))
                capture("en-05-match")
            }
        }
        openForGallery("ceiling", .portrait)
        pickOnAllPanel("gallery")
        capture("en-06-all")
    }

    /// The table that compares the cameras is at the end of the "Ready?" sheet.
    func testGalleryOfTheComparison() {
        openForGallery("fps+vertical+card", .portrait)
        guard tapButton("multiview.ready", "gallery of the comparison") else { return }
        XCTAssertTrue(anyElement("multiview.readiness").waitForExistence(timeout: 5))
        app.swipeUp()
        capture("en-07-comparison")
        app.swipeUp()
        capture("en-08-comparison-below")
    }

    func testGalleryInLandscape() {
        openForGallery("matching", .landscapeLeft)
        XCTAssertFalse(anyElement("multiview.pauseNote").exists, "en-11-stage-landscape: the note of another take")
        capture("en-11-stage-landscape")
        openForGallery("matching", .landscapeLeft, grid: true)
        XCTAssertFalse(anyElement("multiview.pauseNote").exists, "en-12-grid-landscape: the note of another take")
        capture("en-12-grid-landscape")
        openForGallery("ceiling", .landscapeLeft)
        pickOnAllPanel("landscape gallery")
        capture("en-13-all-landscape")
    }

    /// First B, which stops by itself; then a take in which nobody stops.
    func testGalleryDuringTheTake() {
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            let side = orientation.isLandscape ? "landscape" : "portrait"
            openForGallery("rolling", orientation)
            let alarm = anyElement("multiview.recordAlerts")
            XCTAssertTrue(alarm.waitForExistence(timeout: 25), "\(side): no red band")
            XCTAssertTrue(app.buttons["multiview.recordMissing"].firstMatch.exists, "\(side): B cannot be started again")
            capture("en-23-stopped-\(side)")
            openForGallery("rolling+steady", orientation)
            let mark = app.buttons["multiview.mark"]
            XCTAssertTrue(mark.waitForExistence(timeout: 12), "\(side): the take does not start")
            Thread.sleep(forTimeInterval: 9)
            XCTAssertFalse(alarm.exists, "\(side): a red band in a take that goes well")
            capture("en-21-rolling-\(side)")
            if mark.isHittable { mark.tap() } else { XCTFail("\(side): the mark cannot be tapped") }
            capture("en-22-mark-\(side)")
            guard orientation == .portrait else { continue }
            app.buttons["multiview.display"].press(forDuration: 1.2)
            XCTAssertTrue(anyElement("multiview.darkRoom").waitForExistence(timeout: 3), "it does not darken")
            capture("en-25-dark-room")
        }
    }

    /// The amber warnings, once the red band has gone.
    func testGalleryOfTheWarnings() {
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            let side = orientation.isLandscape ? "landscape" : "portrait"
            openForGallery("rolling+card+battery", orientation)
            let alarm = anyElement("multiview.recordAlerts")
            XCTAssertTrue(alarm.waitForExistence(timeout: 25), "\(side): no red band")
            XCTAssertTrue(alarm.waitForNonExistence(timeout: 20), "\(side): the red band stays")
            XCTAssertTrue(
                anyElement("multiview.takeWarnings").waitForExistence(timeout: 20), "\(side): no amber warning")
            capture("en-24-warning-\(side)")
        }
    }

    /// The receipt of a take that went well, with what each camera saved, and the pause.
    func testGalleryOfTheReceipt() {
        openForGallery("pause+space", .portrait)
        XCTAssertTrue(anyElement("multiview.receipt").waitForExistence(timeout: 110), "no receipt")
        capture("en-31-receipt")
        XCTAssertTrue(anyElement("multiview.pauseNote").waitForExistence(timeout: 80), "no pause note")
        capture("en-32-pause")
    }

    /// A sample concert with three takes, its songs and what went wrong.
    func testGalleryOfTheReport() throws {
        inEnglish = true
        let sample = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "parte-galeria", withExtension: "json"))
        prepareApp()
        app.launchEnvironment["OPV_UI_REVIEW_SCREEN"] = "settings"
        app.launchEnvironment["OPV_UI_REVIEW_SETTINGS_TAB"] = "Link"
        app.launchEnvironment["OPV_UI_REVIEW_TAKE_LOGS"] = "1"
        app.launchEnvironment["OPV_UI_REVIEW_TAKE_LOG"] = try String(contentsOf: sample, encoding: .utf8)
        app.launch()
        let row = app.cells.firstMatch
        if !row.waitForExistence(timeout: 10) {
            // Without the shortcut, through its row in Settings.
            let reports = app.buttons["settings.shootReports"]
            for _ in 0..<8 where !isInSight(reports) { app.swipeUp() }
            guard tapButton("settings.shootReports", "gallery of the report") else { return }
            XCTAssertTrue(row.waitForExistence(timeout: 6), "the list of reports is empty")
        }
        // The sheet comes up by itself: wait until it stops moving.
        var last = CGRect.zero
        for _ in 0..<10 where row.frame != last {
            last = row.frame
            Thread.sleep(forTimeInterval: 0.5)
        }
        capture("en-41-reports")
        guard row.exists else { return }
        row.tap()
        XCTAssertTrue(app.buttons["shootReports.share"].waitForExistence(timeout: 6))
        capture("en-42-report")
        app.swipeUp()
        capture("en-43-report-below")
    }

    /// The shoot report, with the sample that the app and `cuadra` share.
    func testReport() throws {
        let sample = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "parte-v1", withExtension: "json"))
        prepareApp()
        app.launchEnvironment["OPV_UI_REVIEW_SCREEN"] = "settings"
        app.launchEnvironment["OPV_UI_REVIEW_SETTINGS_TAB"] = "Link"
        app.launchEnvironment["OPV_UI_REVIEW_TAKE_LOG"] = try String(contentsOf: sample, encoding: .utf8)
        app.launch()
        let reports = app.buttons["settings.shootReports"]
        for _ in 0..<8 where !isInSight(reports) { app.swipeUp() }
        capture("vertical-8-ajustes")
        guard tapButton("settings.shootReports", "report") else { return }
        let row = app.cells.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), "the list of reports is empty")
        capture("vertical-9-partes")
        guard row.exists else { return }
        row.tap()
        XCTAssertTrue(app.buttons["shootReports.share"].waitForExistence(timeout: 6))
        capture("vertical-10-parte")
        app.swipeUp()
        capture("vertical-11-parte-abajo")
    }
}
