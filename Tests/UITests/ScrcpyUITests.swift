import XCTest

final class ScrcpyUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    private func launch() -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = ["--ui-test-reset","-AppleLanguages","(en)","-AppleLocale","en_US"]; app.launch(); return app
    }
    private func replace(_ field: XCUIElement, _ value: String) {
        field.tap()
        let previous=field.value as? String ?? ""
        if previous == value { return }
        if !previous.isEmpty && previous != field.placeholderValue {
            field.press(forDuration:1.1)
            let selectAll=XCUIApplication().descendants(matching:.any).matching(NSPredicate(format:"label == %@","Select All")).firstMatch
            if selectAll.waitForExistence(timeout:2) { selectAll.tap() }
        }
        field.typeText(value)
    }
    private func snapshot(_ app: XCUIApplication, _ name: String) { let attachment = XCTAttachment(screenshot:XCUIScreen.main.screenshot()); attachment.name=name; attachment.lifetime = .keepAlways; add(attachment) }
    func testNewLocalAddressesAndProxyProfile() throws {
        let app=launch();XCTAssertTrue(app.buttons["newProfile"].waitForExistence(timeout:15));XCTAssertEqual(app.buttons["saveProfile"].label,"Save")
        app.textFields["host"].tap();XCTAssertTrue(app.scrollViews["localAddresses"].waitForExistence(timeout:5))
        let address=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","localIP.")).firstMatch
        XCTAssertTrue(address.exists);address.tap();XCTAssertFalse(app.scrollViews["localAddresses"].exists)
        replace(app.textFields["host"],"proxy-target.invalid");XCTAssertEqual(app.textFields["host"].value as? String,"proxy-target.invalid")
        app.buttons["proxyToggle"].tap();XCTAssertTrue(app.switches["proxyEnabled"].waitForExistence(timeout:5));snapshot(app,"proxy-expanded");app.switches["proxyEnabled"].coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.5)).tap();XCTAssertEqual(app.switches["proxyEnabled"].value as? String,"1")
        app.segmentedControls["proxyType"].buttons["SOCKS5"].tap()
        replace(app.textFields["proxyHost"],"proxy.example");replace(app.textFields["proxyPort"],"1080")
        let scroll=app.scrollViews.firstMatch
        for _ in 0..<4 {
            if app.textFields["proxyUsername"].frame.maxY < scroll.frame.maxY-8 { break }
            scroll.swipeUp()
        }
        replace(app.textFields["proxyUsername"],"test-user");replace(app.secureTextFields["proxyPassword"],"test-pass")
        for _ in 0..<3 { app.scrollViews.firstMatch.swipeDown() }
        app.buttons["saveProfile"].tap();replace(app.textFields["profileName"],"Proxy session");app.buttons["saveConfirm"].tap()
        app.buttons["newProfile"].tap();XCTAssertTrue(["","Device IP / hostname"].contains(app.textFields["host"].value as? String ?? ""))
        app.buttons["profilePicker"].tap();app.buttons["profile.Proxy session"].tap();app.buttons["useProfile"].tap()
        XCTAssertEqual(app.textFields["host"].value as? String,"proxy-target.invalid");XCTAssertEqual(app.switches["proxyEnabled"].value as? String,"1")
        XCTAssertEqual(app.textFields["proxyHost"].value as? String,"proxy.example");XCTAssertEqual(app.textFields["proxyPort"].value as? String,"1080")
        snapshot(app,"proxy-profile-restored")
    }
    func testAboutIsInItsOwnPage() {
        let app = launch()
        XCTAssertTrue(app.buttons["appSettings"].waitForExistence(timeout:15))
        app.buttons["appSettings"].tap(); XCTAssertTrue(app.buttons["appAbout"].waitForExistence(timeout:5))
        XCTAssertFalse(app.staticTexts["appVersion"].exists)
        app.buttons["appAbout"].tap()
        XCTAssertTrue(app.staticTexts["appVersion"].waitForExistence(timeout:5))
        snapshot(app,"settings-english")
        app.buttons["aboutDone"].tap()
        XCTAssertTrue(app.buttons["settingsDone"].waitForExistence(timeout:5))
    }

    func testConfigurationAndLanguage() throws {
        let app = launch(); XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:15))
        replace(app.textFields["host"],"draft-device.example")
        app.buttons["appSettings"].tap()
        XCTAssertTrue(app.buttons["appAbout"].waitForExistence(timeout:5))
        app.buttons["languagePicker"].tap(); app.buttons["简体中文"].tap(); app.buttons["settingsDone"].tap()
        XCTAssertEqual(app.textFields["host"].value as? String,"draft-device.example"); XCTAssertTrue(app.staticTexts["远程控制"].exists)
        app.buttons["appSettings"].tap(); app.buttons["languagePicker"].tap(); app.buttons["English"].tap(); app.buttons["settingsDone"].tap()
        app.buttons["saveProfile"].tap(); replace(app.textFields["profileName"],"Test device"); app.buttons["saveConfirm"].tap()
        app.buttons["profilePicker"].tap(); XCTAssertTrue(app.buttons["profile.Test device"].waitForExistence(timeout:5)); app.buttons["profile.Test device"].tap()
        app.buttons["deleteProfile"].tap(); XCTAssertTrue(app.buttons["confirmAction"].exists); app.buttons["confirmAction"].tap()
        XCTAssertTrue(app.staticTexts["No saved profiles"].waitForExistence(timeout:5)); snapshot(app,"profiles-empty")
    }
    func testScrollCueAndPairingEntry() throws {
        let app=launch()
        XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:15))
        XCTAssertLessThanOrEqual(app.buttons["connect"].frame.width,360)
        if app.frame.width > 600 { snapshot(app,"ipad-configuration-portrait"); XCUIDevice.shared.orientation = .landscapeLeft }
        let hint=app.buttons["formScrollHint"]
        snapshot(app,"configuration-layout")
        if hint.exists {
            hint.tap()
            expectation(for:NSPredicate(format:"exists == false"),evaluatedWith:hint); waitForExpectations(timeout:5)
        }
        XCTAssertTrue(app.buttons["connect"].isHittable)
        for _ in 0..<4 { app.scrollViews.firstMatch.swipeDown() }
        app.buttons["pairDevice"].tap()
        XCTAssertTrue(app.images["pairingQRCode"].waitForExistence(timeout:5)); snapshot(app,"wireless-pairing-qr")
        app.buttons["pairModeCode"].tap()
        XCTAssertTrue(app.textFields["pairingCode"].waitForExistence(timeout:5))
        app.buttons["pairCodeConfirm"].tap()
        XCTAssertTrue(app.staticTexts["Enter the six-digit code shown on Android"].waitForExistence(timeout:5)); XCUIDevice.shared.orientation = .portrait
    }
    func testWirelessPairing() throws {
        let env=ProcessInfo.processInfo.environment
        guard let mode=env["PAIRING_MODE"] ?? env["TEST_RUNNER_PAIRING_MODE"] else { throw XCTSkip("Requires an owned wireless-debugging Android and Bonjour test relay") }
        let app=launch()
        if mode == "code" { app.buttons["codec"].tap(); app.buttons["H.265"].tap() }
        app.buttons["appSettings"].tap(); replace(app.textFields["localDeviceName"],"My iPad Client"); app.buttons["settingsDone"].tap()
        app.buttons["pairDevice"].tap()
        if mode == "code" {
            app.buttons["pairModeCode"].tap()
            replace(app.textFields["pairingHost"],"127.0.0.1"); replace(app.textFields["pairingPort"],"15556")
            replace(app.textFields["pairingCode"],env["PAIRING_CODE"] ?? env["TEST_RUNNER_PAIRING_CODE"] ?? "")
            app.buttons["pairCodeConfirm"].tap()
        } else {
            XCTAssertTrue(app.images["pairingQRCode"].waitForExistence(timeout:10)); print("PAIR_QR_READY"); snapshot(app,"pairing-live-qr")
        }
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"pairingSuccess").firstMatch.waitForExistence(timeout:80)); snapshot(app,"wireless-paired")
        XCTAssertEqual(app.textFields["pairedConnectPort"].value as? String,"15555")
        app.buttons["connectPaired"].tap()
        let state=app.staticTexts["connectionState"]
        XCTAssertTrue(state.waitForExistence(timeout:15))
        let deadline=Date().addingTimeInterval(90)
        while state.value as? String != "ready" && Date()<deadline { sleep(1) }
        XCTAssertEqual(state.value as? String,"ready"); snapshot(app,"wireless-tls-video")
        app.buttons["runtimeSettings"].tap(); XCTAssertTrue(app.buttons["runtimeDone"].waitForExistence(timeout:5)); XCTAssertEqual(app.switches["opt.audio"].value as? String,"1"); snapshot(app,"runtime-settings-scroll-cue")
        if app.buttons["settingsScrollHint"].exists { app.buttons["settingsScrollHint"].tap() }
        XCTAssertTrue(app.buttons["languagePicker"].isHittable)
        app.buttons["disconnect"].tap(); app.buttons["confirmAction"].tap(); XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:10))
    }
    func testRealAndroidConnection() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let host = environment["SCRCPY_TEST_HOST"] ?? environment["TEST_RUNNER_SCRCPY_TEST_HOST"], !host.isEmpty else { throw XCTSkip("Set SCRCPY_TEST_HOST to an owned Android target") }
        let app = XCUIApplication(); app.launchArguments = ["--ui-test-reset","--autoconnect","-AppleLanguages","(en)"]
        app.launchEnvironment["SCRCPY_TEST_HOST"] = host
        app.launchEnvironment["SCRCPY_TEST_AUDIO"] = environment["SCRCPY_TEST_AUDIO"] ?? environment["TEST_RUNNER_SCRCPY_TEST_AUDIO"] ?? "0"
        app.launchEnvironment["SCRCPY_TEST_CODEC"] = environment["SCRCPY_TEST_CODEC"] ?? environment["TEST_RUNNER_SCRCPY_TEST_CODEC"] ?? "h264"
        app.launchEnvironment["SCRCPY_TEST_PORT"] = environment["SCRCPY_TEST_PORT"] ?? environment["TEST_RUNNER_SCRCPY_TEST_PORT"] ?? "5555"
        addUIInterruptionMonitor(withDescription:"Local network") { alert in
            if alert.buttons["Allow"].exists { alert.buttons["Allow"].tap(); return true }; return false
        }
        app.launch()
        let state = app.staticTexts["connectionState"]
        XCTAssertTrue(state.waitForExistence(timeout:20))
        let deadline = Date().addingTimeInterval(90)
        while state.value as? String != "ready" && Date() < deadline {
            if app.buttons["connect"].exists && app.otherElements["notice"].exists { XCTFail("Connection failed: " + app.otherElements["notice"].debugDescription); return }
            sleep(1)
        }
        XCTAssertEqual(state.value as? String,"ready")
        let warning=app.staticTexts.matching(identifier:"notice").firstMatch
        if warning.exists {
            snapshot(app,"connection-warning")
            // AVD software HEVC can negotiate a lower supported resolution.
            // Keep the warning visible and still require actual decoded video.
            XCTAssertTrue(warning.label.contains("Applying video encoder constraints"),warning.label)
        }
        snapshot(app,"remote-portrait")
        app.descendants(matching:.any).matching(identifier:"remoteSurface").firstMatch.tap()
        app.buttons["keyboard"].tap(); XCTAssertTrue(app.buttons["key.Ctrl"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["key.Win"].exists || app.otherElements["key.Win"].exists)
        app.buttons["key.Fn"].tap(); app.buttons["key.Menu"].tap()
        snapshot(app,"keyboard-portrait")
        app.buttons["keyboard"].tap()
        app.buttons["runtimeSettings"].tap(); XCTAssertTrue(app.buttons["rotateLeft"].waitForExistence(timeout:5)); XCTAssertTrue(app.buttons["runtimeDone"].isHittable); snapshot(app,"runtime-settings"); app.buttons["rotateRight"].tap(); sleep(2); snapshot(app,"remote-manual-rotation")
        app.buttons["runtimeDone"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(3); snapshot(app,"remote-landscape")
        let surface = app.descendants(matching:.any).matching(identifier:"remoteSurface").firstMatch
        XCTAssertTrue(surface.frame.width > surface.frame.height)
        XCTAssertTrue(app.buttons["runtimeSettings"].isHittable)
        for side in [0.01,0.99] {
            surface.coordinate(withNormalizedOffset:CGVector(dx:side,dy:0.5)).press(forDuration:0.1,thenDragTo:surface.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)))
        }
        let dimensions = (surface.value as? String ?? "").split(separator:"x").compactMap { Double($0) }
        XCTAssertEqual(dimensions.count,2)
        if dimensions.count == 2 {
            let scale = min(surface.frame.width/dimensions[0],surface.frame.height/dimensions[1])
            let margin = (surface.frame.height-dimensions[1]*scale)/2/surface.frame.height
            surface.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:margin+0.01)).press(forDuration:0.1,thenDragTo:surface.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)))
            sleep(1); snapshot(app,"remote-top-gesture")
            let changed = (surface.value as? String ?? "").split(separator:"x").compactMap { Double($0) }
            let latest = changed.count == 2 ? changed : dimensions
            let newScale = min(surface.frame.width/latest[0],surface.frame.height/latest[1])
            let bottomMargin = (surface.frame.height-latest[1]*newScale)/2/surface.frame.height
            surface.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:1-bottomMargin-0.01)).press(forDuration:0.1,thenDragTo:surface.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)))
            sleep(1); snapshot(app,"remote-bottom-gesture")
        }
        XCTAssertEqual(state.value as? String,"ready")
        app.buttons["runtimeSettings"].tap()
        if app.launchEnvironment["SCRCPY_TEST_AUDIO"] == "1" { XCTAssertEqual(app.switches["opt.audio"].value as? String,"1") }
        app.buttons["disconnect"].tap(); app.buttons["confirmAction"].tap()
        XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:10)); XCUIDevice.shared.orientation = .portrait
    }
}
