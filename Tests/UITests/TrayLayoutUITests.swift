import XCTest

final class TrayLayoutUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }
    override func tearDownWithError() throws { XCUIDevice.shared.orientation = .portrait }
    private func launch(mirror: Bool = false, viewOnly: Bool = false, reset: Bool = true, ai: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(en)","-AppleLocale","en_US"]
        if reset { app.launchArguments.append("--ui-test-reset") }
        if ai { app.launchArguments.append("--ui-test-ai") }
        if mirror { app.launchArguments.append("--ui-test-mirror") }
        if viewOnly { app.launchArguments.append("--ui-test-view-only") }
        app.launch()
        return app
    }
    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    private func remotePoint(_ app: XCUIApplication) -> XCUICoordinate {
        app.descendants(matching: .any).matching(identifier: "remoteSurface").firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24))
    }

    private func collapseOverview(_ app: XCUIApplication) {
        let pin = app.buttons["zoomMapPin"]
        if ["Unpin overview","取消钉住地图"].contains(pin.label) { pin.tap() }
        remotePoint(app).tap()
        XCTAssertTrue(app.buttons["zoomMapExpand"].waitForExistence(timeout: 5))
    }
    func testOutsideTapAndEdgeHandlePersistence() {
        let app=launch(mirror:true)
        let toggle=app.buttons["trayToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout:15));XCTAssertEqual(toggle.frame.maxX,app.frame.maxX,accuracy:4)
        toggle.tap()
        let panel=app.descendants(matching:.any).matching(identifier:"trayDragHandle").firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout:5))
        app.coordinate(withNormalizedOffset:CGVector(dx:0.03,dy:0.15)).tap()
        expectation(for:NSPredicate(format:"exists == false"),evaluatedWith:panel);waitForExpectations(timeout:4)
        toggle.tap();app.buttons["trayPin"].tap()
        app.coordinate(withNormalizedOffset:CGVector(dx:0.03,dy:0.15)).tap();XCTAssertTrue(panel.exists)
        app.buttons["trayPin"].tap();toggle.tap()
        toggle.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).press(forDuration:0.05,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:0.65)),withVelocity:.slow,thenHoldForDuration:0.1)
        XCTAssertEqual(toggle.frame.minX,app.frame.minX,accuracy:4);XCTAssertFalse(panel.exists)
        toggle.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).press(forDuration:0.05,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.98,dy:0.42)),withVelocity:.slow,thenHoldForDuration:0.1)
        XCTAssertEqual(toggle.frame.maxX,app.frame.maxX,accuracy:4)
        let saved=toggle.frame;app.terminate();let restored=launch(mirror:true,reset:false).buttons["trayToggle"]
        XCTAssertTrue(restored.waitForExistence(timeout:15));XCTAssertEqual(restored.frame.maxX,saved.maxX,accuracy:4);XCTAssertEqual(restored.frame.midY,saved.midY,accuracy:4)
        snapshot("tray-edge-restored")
    }
    func testZoomOverviewControlsViewport() {
        let environment = ProcessInfo.processInfo.environment
        let host = environment["SCRCPY_TEST_HOST"] ?? environment["TEST_RUNNER_SCRCPY_TEST_HOST"]
        let app: XCUIApplication
        if let host {
            app = XCUIApplication()
            app.launchArguments = ["--ui-test-reset", "--autoconnect", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launchEnvironment["SCRCPY_TEST_HOST"] = host
            app.launchEnvironment["SCRCPY_TEST_PORT"] = environment["SCRCPY_TEST_PORT"] ?? environment["TEST_RUNNER_SCRCPY_TEST_PORT"] ?? "5555"
            app.launch()
            let state = app.staticTexts["connectionState"]
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "ready"), object: state)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 65), .completed)
        } else {
            app = launch(mirror: true)
        }
        let map = app.descendants(matching: .any).matching(identifier: "zoomMapViewport").firstMatch
        let expand = app.buttons["zoomMapExpand"]
        XCTAssertFalse(map.isHittable)
        let trayToggle=app.buttons["trayToggle"]
        let trayPin=app.buttons["trayPin"]
        trayToggle.tap()
        if !trayPin.waitForExistence(timeout:3),trayToggle.isHittable { trayToggle.tap() }
        XCTAssertTrue(trayPin.waitForExistence(timeout:5))
        trayPin.tap()
        app.buttons["trayZoomIn"].tap()
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertLessThan(map.frame.midX, app.frame.midX)
        XCTAssertGreaterThan(map.frame.midY, app.frame.midY)
        snapshot("zoom-overview-expanded")
        let start = map.value as? String
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertNotEqual(map.value as? String, start)
        let percent = app.staticTexts["trayZoomPercent"].label
        map.pinch(withScale: 1.6, velocity: 1)
        XCTAssertNotEqual(app.staticTexts["trayZoomPercent"].label, percent)
        let move = app.descendants(matching: .any).matching(identifier: "zoomMapDrag").firstMatch
        let head = move.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let before = map.frame
        head.press(forDuration: 0.1, thenDragTo: head.withOffset(CGVector(dx: 42, dy: -70)))
        XCTAssertEqual(map.frame.minX - before.minX, 42, accuracy: 5)
        XCTAssertEqual(map.frame.minY - before.minY, -70, accuracy: 5)
        collapseOverview(app)
        XCTAssertTrue(expand.exists)
        XCTAssertFalse(map.isHittable)
        expand.tap()
        XCTAssertEqual(map.frame.minX - before.minX, 42, accuracy: 5)
        if host != nil {
            app.buttons["zoomMapPin"].tap()
            app.buttons["trayPin"].tap()
            app.buttons["trayToggle"].tap()
            let surface = app.descendants(matching: .any).matching(identifier: "remoteSurface").firstMatch
            let view = map.value as? String
            surface.pinch(withScale: 1.5, velocity: 1)
            XCTAssertEqual(map.value as? String, view)
            app.buttons["trayToggle"].tap()
        }
        app.buttons["trayFit"].tap()
        XCTAssertFalse(map.isHittable)
        XCTAssertFalse(expand.isHittable)
    }

    func testCollapsedMapHandleMovesAndRemembersEdge() {
        func showMapHandle(_ app: XCUIApplication) -> XCUIElement {
            app.buttons["trayToggle"].tap()
            app.buttons["trayZoomIn"].tap()
            collapseOverview(app)
            return app.buttons["zoomMapExpand"]
        }

        let app = launch(mirror: true)
        let handle = showMapHandle(app)
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        XCTAssertEqual(handle.frame.minX, app.frame.minX, accuracy: 4)
        let before = handle.frame
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = handle.coordinate(withNormalizedOffset: center)
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -110)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertEqual(handle.frame.minX, before.minX, accuracy: 4)
        XCTAssertLessThan(handle.frame.minY, before.minY - 80)

        handle.coordinate(withNormalizedOffset: center).press(forDuration: 0.1,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.23)))
        XCTAssertEqual(handle.frame.maxX, app.frame.maxX, accuracy: 4)
        let saved = handle.frame
        let map = app.descendants(matching: .any).matching(identifier: "zoomMapViewport").firstMatch
        XCTAssertFalse(map.isHittable)
        handle.tap()
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        collapseOverview(app)
        XCTAssertEqual(handle.frame.midY, saved.midY, accuracy: 4)

        app.terminate()
        let restoredApp = launch(mirror: true, reset: false)
        let restored = showMapHandle(restoredApp)
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(restored.frame.maxX, saved.maxX, accuracy: 4)
        XCTAssertEqual(restored.frame.midY, saved.midY, accuracy: 4)
        restored.coordinate(withNormalizedOffset: center).press(forDuration: 0.1,
            thenDragTo: restoredApp.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.70)))
        XCTAssertEqual(restored.frame.minX, restoredApp.frame.minX, accuracy: 4)
        snapshot("zoom-map-handle-left")
    }

    func testOverviewPinAndWindowSizeAreRestored() {
        func zoomIn(_ app: XCUIApplication) -> XCUIElement {
            app.buttons["trayToggle"].tap()
            app.buttons["trayZoomIn"].tap()
            return app.descendants(matching: .any).matching(identifier: "zoomMapViewport").firstMatch
        }

        let app = launch(mirror: true)
        let map = zoomIn(app), pin = app.buttons["zoomMapPin"], handle = app.buttons["zoomMapExpand"]
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertEqual(pin.label, "Unpin overview")
        XCTAssertFalse(app.staticTexts["Map"].exists)
        XCTAssertFalse(app.buttons["zoomMapCollapse"].exists)
        let remote = remotePoint(app)
        remote.tap()
        XCTAssertTrue(map.exists)
        XCTAssertFalse(handle.exists)

        let before = map.frame.size
        let grip = app.descendants(matching: .any).matching(identifier: "zoomMapResize").firstMatch
        let grab = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grab.press(forDuration: 0.05, thenDragTo: grab.withOffset(CGVector(dx: 82, dy: 0)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
        let enlarged = map.frame.size
        XCTAssertGreaterThan(enlarged.width, before.width + 8)
        XCTAssertGreaterThan(enlarged.height, before.height + 8)
        XCTAssertEqual(enlarged.width / enlarged.height, before.width / before.height, accuracy: 0.025)
        snapshot("overview-resized")

        let enlargedGrip = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        enlargedGrip.press(forDuration: 0.05, thenDragTo: enlargedGrip.withOffset(CGVector(dx: -34, dy: -16)),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
        let resized = map.frame.size
        XCTAssertLessThan(resized.width, enlarged.width - 5)
        XCTAssertLessThan(resized.height, enlarged.height - 5)

        pin.tap()
        XCTAssertEqual(pin.label, "Pin overview")
        let keyboard = app.buttons["keyboard"]
        keyboard.tap()
        XCTAssertTrue(app.buttons["key.Ctrl"].waitForExistence(timeout: 5))
        XCTAssertTrue(map.exists)
        keyboard.tap()
        remote.press(forDuration: 0.05, thenDragTo: remote.withOffset(CGVector(dx: 32, dy: 22)))
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        handle.tap()
        XCTAssertEqual(map.frame.size, resized)
        app.terminate()

        let restored = launch(mirror: true, reset: false)
        let restoredMap = zoomIn(restored)
        XCTAssertTrue(restoredMap.waitForExistence(timeout: 5))
        XCTAssertEqual(restoredMap.frame.size, resized)
        XCTAssertEqual(restored.buttons["zoomMapPin"].label, "Pin overview")
    }

    func testApplicationSettingsUseAvailableHeight() {
        let app = launch()
        XCTAssertTrue(app.buttons["appSettings"].waitForExistence(timeout:15))
        app.buttons["appSettings"].tap()
        let field = app.textFields["localDeviceName"], done = app.buttons["settingsDone"]
        XCTAssertTrue(field.waitForExistence(timeout:5)); XCTAssertTrue(done.isHittable)
        XCTAssertGreaterThan(done.frame.maxY,app.frame.height*0.85)
        XCTAssertLessThan(app.staticTexts["Settings"].frame.minY,app.frame.height*0.25)
        if app.frame.width > 600 {
            XCTAssertTrue(app.buttons["appAbout"].isHittable)
            XCTAssertFalse(app.buttons["privacyPolicy"].exists)
            XCTAssertFalse(app.buttons["settingsScrollHint"].exists)
        }
        snapshot("application-settings-full-height")
        done.tap()
        XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:5))
    }
    func testTrayDragAndResize() {
        let app = launch(mirror:true)
        XCTAssertTrue(app.buttons["trayToggle"].waitForExistence(timeout:15))
        let toggle = app.buttons["trayToggle"], beforeToggle = app.buttons["trayToggle"].frame
        let toggleStart = toggle.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        toggleStart.press(forDuration:0.05,thenDragTo:toggleStart.withOffset(CGVector(dx:-48,dy:-20)),withVelocity:.slow,thenHoldForDuration:0.1)
        XCTAssertEqual(toggle.frame.maxX,beforeToggle.maxX,accuracy:4)
        XCTAssertEqual(toggle.frame.minY-beforeToggle.minY,-20,accuracy:4)
        toggle.tap()
        let handle = app.descendants(matching:.any).matching(identifier:"trayDragHandle").firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout:5))
        let distance = min(120,(app.frame.width-300)/2)
        for delta in [CGVector(dx:-distance,dy:-45),CGVector(dx:distance/2,dy:30),CGVector(dx:-distance/3,dy:-30)] {
            let before = handle.frame
            print("TRAY BEFORE", before, "APP", app.frame)
            let start = handle.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
            start.press(forDuration:0.05,thenDragTo:start.withOffset(delta),withVelocity:.slow,thenHoldForDuration:0.1)
            XCTAssertEqual(handle.frame.minX-before.minX,delta.dx,accuracy:4)
            XCTAssertEqual(handle.frame.minY-before.minY,delta.dy,accuracy:4)
        }
        app.buttons["trayPin"].tap()
        XCTAssertFalse(app.buttons["trayToggle"].exists)
        snapshot("tray-dragged-and-pinned")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["runtimeSettings"].waitForExistence(timeout:5))
        XCTAssertGreaterThanOrEqual(handle.frame.minX,app.frame.minX)
        XCTAssertGreaterThanOrEqual(handle.frame.minY,app.frame.minY)
        XCTAssertLessThanOrEqual(handle.frame.maxX,app.frame.maxX)
        XCTAssertLessThanOrEqual(handle.frame.maxY,app.frame.maxY)
        snapshot("tray-landscape")
    }
    func testAITrayKeepsLatestFailureVisibleAboveComposer() {
        let app=XCUIApplication()
        app.launchArguments=["--ui-test-mirror","--ui-test-reset","--ui-test-ai","--ui-test-ai-failure","-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launchEnvironment["SCRCPY_AI_TEST_STORE"]=UUID().uuidString
        app.launch()
        let runtime=app.buttons["runtimeSettings"]
        XCTAssertTrue(runtime.waitForExistence(timeout:15))
        runtime.tap()
        let ai=app.buttons["aiControl"]
        XCTAssertTrue(ai.waitForExistence(timeout:5))
        if !ai.isHittable { app.swipeUp() }
        ai.tap()
        let history=app.buttons["aiHistory"]
        XCTAssertTrue(history.waitForExistence(timeout:8))
        let failure=app.staticTexts["aiCurrentFailure"]
        let send=app.buttons["aiTaskStart"]
        snapshot("ai-summary")
        XCTAssertEqual(failure.label,"The model did not return a valid action.")
        XCTAssertLessThanOrEqual(failure.frame.maxY,send.frame.minY)
        history.tap()
        let toolList=app.scrollViews.firstMatch
        if toolList.exists { toolList.swipeDown() }
        XCTAssertTrue(failure.isHittable)
        XCTAssertTrue(app.buttons["aiTaskRetry"].exists)
        XCTAssertLessThanOrEqual(failure.frame.maxY,send.frame.minY)
    }

    func testAITrayManagesConversationsAndAnchorsComposer() {
        let app=XCUIApplication()
        app.launchArguments=["--ui-test-mirror","--ui-test-reset","--ui-test-ai","--ui-test-ai-failure","-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launchEnvironment["SCRCPY_AI_TEST_STORE"]=UUID().uuidString
        app.launch()
        let runtime=app.buttons["runtimeSettings"]
        XCTAssertTrue(runtime.waitForExistence(timeout:15))
        runtime.tap()
        let ai=app.buttons["aiControl"]
        XCTAssertTrue(ai.waitForExistence(timeout:5))
        if !ai.isHittable { app.swipeUp() }
        ai.tap()
        XCTAssertTrue(app.buttons["runtimeDone"].waitForNonExistence(timeout:8))
        let sessions=app.buttons["aiConversations"]
        XCTAssertTrue(sessions.waitForExistence(timeout:8))
        let details=app.buttons["aiTurnDetails"]
        XCTAssertTrue(details.waitForExistence(timeout:5))
        details.tap()
        let metrics=app.staticTexts["aiMessageMetrics"]
        XCTAssertTrue(metrics.waitForExistence(timeout:6))
        XCTAssertEqual(metrics.label,"18 / 5 / 7")
        snapshot("ai-task-details")
        app.buttons["aiDetailDone"].tap()
        XCTAssertTrue(app.buttons["aiDetailDone"].waitForNonExistence(timeout:5))

        let drag=app.descendants(matching:.any).matching(identifier:"aiTrayDrag").firstMatch
        let grip=drag.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0.5)).withOffset(CGVector(dx:12,dy:0))
        grip.press(forDuration:0.05,thenDragTo:grip.withOffset(CGVector(dx:0,dy:-130)),withVelocity:.slow,thenHoldForDuration:0.1)
        let resize=app.descendants(matching:.any).matching(identifier:"aiTrayResize").firstMatch
        let corner=resize.coordinate(withNormalizedOffset:CGVector(dx:0.75,dy:0.7))
        corner.press(forDuration:0.05,thenDragTo:corner.withOffset(CGVector(dx:-30,dy:100)),withVelocity:.slow,thenHoldForDuration:0.1)
        let send=app.buttons["aiTaskStart"]
        let footerGap=resize.frame.maxY-send.frame.maxY
        XCTAssertGreaterThanOrEqual(footerGap,0)
        XCTAssertLessThan(footerGap,22)
        XCTAssertEqual(sessions.frame.midY,drag.frame.midY,accuracy:5)
        let history=app.buttons["aiHistory"]
        history.tap()
        snapshot("ai-expanded")
        XCTAssertEqual(resize.frame.maxY-send.frame.maxY,footerGap,accuracy:2)
        history.tap()

        let new=app.buttons["aiConversationNew"]
        let quickNew=app.buttons["aiTrayNewConversation"]
        XCTAssertTrue(quickNew.exists)
        XCTAssertEqual(quickNew.frame.midY,sessions.frame.midY,accuracy:5)
        quickNew.tap()
        XCTAssertFalse(new.exists)
        XCTAssertFalse(app.staticTexts["aiCurrentFailure"].exists)
        let example=app.buttons["aiExampleStorage"]
        XCTAssertTrue(example.waitForExistence(timeout:4))
        snapshot("ai-new-chat")
        example.tap()
        XCTAssertTrue((app.textViews["aiTask"].value as? String)?.contains("storage") == true)
        XCTAssertFalse(app.buttons["aiTaskStop"].exists)

        sessions.tap()
        let search=app.textFields["aiConversationSearch"]
        XCTAssertTrue(search.waitForExistence(timeout:6))
        snapshot("ai-conversations")
        search.tap()
        search.typeText("weather")
        XCTAssertEqual(app.buttons.matching(identifier:"aiConversationRow").count,1)
        let saved=app.buttons.matching(identifier:"aiConversationRow").allElementsBoundByIndex
            .first { $0.label.contains("Search for tomorrow's weather") }
        XCTAssertNotNil(saved)
        saved?.tap()
        XCTAssertTrue(new.waitForNonExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["aiCurrentFailure"].waitForExistence(timeout:5))
        XCTAssertTrue(details.exists)

        sessions.tap()
        if !new.waitForExistence(timeout:3),sessions.isHittable { sessions.tap() }
        XCTAssertTrue(new.waitForExistence(timeout:5))
        let delete=app.buttons.matching(identifier:"aiConversationDelete")
            .matching(NSPredicate(format:"NOT (label CONTAINS %@)", "Search for tomorrow's weather")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout:5),app.debugDescription)
        delete.tap()
        let confirm=app.alerts.buttons.matching(NSPredicate(format:"label IN %@", ["Delete","删除"])).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout:5))
        confirm.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout:5))
    }

    func testAIHeaderHitTargets() {
        let app=launch(mirror:true,ai:true)
        let settings=app.buttons["runtimeSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout:15))
        settings.tap()
        let ai=app.buttons["aiControl"]
        XCTAssertTrue(ai.waitForExistence(timeout:5))
        if !ai.isHittable { app.swipeUp() }
        ai.tap()
        let menu=app.buttons["aiTrayOptions"]
        XCTAssertTrue(menu.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["runtimeDone"].waitForNonExistence(timeout:8))
        // Tap the padding, not the three dots in the center.
        menu.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).withOffset(CGVector(dx:-15,dy:-15)).tap()
        let collapse=app.buttons["Collapse tray"]
        XCTAssertTrue(collapse.waitForExistence(timeout:4))
        collapse.tap()
        let expand=app.buttons["aiTrayExpand"]
        XCTAssertTrue(expand.waitForExistence(timeout:4))
        expand.tap()
        for id in ["aiTrayNewConversation","aiConversations","aiTrayOptions","aiTrayPin"] {
            let button=app.buttons[id]
            XCTAssertGreaterThanOrEqual(button.frame.width,44,id)
            XCTAssertGreaterThanOrEqual(button.frame.height,44,id)
        }
        let pin=app.buttons["aiTrayPin"]
        let before=pin.label
        pin.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).withOffset(CGVector(dx:15,dy:15)).tap()
        XCTAssertNotEqual(pin.label,before)
    }

    func testAIMessageFormatting() {
        let app=XCUIApplication()
        app.launchArguments=["--ui-test-mirror","--ui-test-reset","--ui-test-ai","--ui-test-ai-sample","--ui-test-ai-markdown","-language","zh","-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launchEnvironment["SCRCPY_AI_TEST_STORE"]=UUID().uuidString
        app.launch()
        app.buttons["runtimeSettings"].tap()
        let ai=app.buttons["aiControl"]
        XCTAssertTrue(ai.waitForExistence(timeout:5))
        if !ai.isHittable { app.swipeUp() }
        ai.tap()
        let details=app.buttons["aiTurnDetails"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout:8))
        details.tap()
        let links=app.descendants(matching:.any).matching(NSPredicate(format:"label == %@", "查看说明"))
        XCTAssertTrue(links.firstMatch.waitForExistence(timeout:6))
        snapshot("ai-markdown")
        links.firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(app.alerts.staticTexts["https://example.org/help"].exists)
        app.alerts.buttons["取消"].tap()
        let rich=app.buttons.matching(identifier:"aiCopyRich")
        let plain=app.buttons.matching(identifier:"aiCopyPlain")
        XCTAssertEqual(rich.count,2)
        rich.element(boundBy:1).tap()
        XCTAssertTrue(app.staticTexts["已复制富文本"].exists)
        plain.element(boundBy:1).tap()
        XCTAssertTrue(app.staticTexts["已复制原文"].exists)
    }

    func testAIConversationDraftAndModelSwitch() {
        let app=XCUIApplication()
        app.launchArguments=["--ui-test-mirror","--ui-test-reset","--ui-test-ai","--ui-test-ai-sample","-language","zh","-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launchEnvironment["SCRCPY_AI_TEST_STORE"]=UUID().uuidString
        app.launch()
        app.buttons["runtimeSettings"].tap()
        let ai=app.buttons["aiControl"]
        XCTAssertTrue(ai.waitForExistence(timeout:5))
        if !ai.isHittable { app.swipeUp() }
        ai.tap()
        let history=app.buttons["aiHistory"]
        XCTAssertTrue(history.waitForExistence(timeout:8))
        snapshot("zh-summary")
        history.tap()
        snapshot("zh-expanded")
        let picker=app.buttons["aiModelPicker"]
        picker.tap()
        app.buttons["Demo Mini"].tap()
        XCTAssertTrue(picker.label.contains("Demo Mini"))
        app.buttons["aiTrayNewConversation"].tap()
        app.buttons["aiExampleStorage"].tap()
        let editor=app.textViews["aiTask"]
        let draft=editor.value as? String
        XCTAssertTrue(draft?.contains("存储") == true)
        let sessions=app.buttons["aiConversations"]
        sessions.tap()
        let rows=app.buttons.matching(identifier:"aiConversationRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout:5))
        snapshot("zh-sessions")
        rows.matching(NSPredicate(format:"label CONTAINS %@", "手机")).firstMatch.tap()
        XCTAssertTrue(history.waitForExistence(timeout:5))
        sessions.tap()
        rows.matching(NSPredicate(format:"label CONTAINS %@", "新会话")).firstMatch.tap()
        XCTAssertTrue(editor.waitForExistence(timeout:5))
        XCTAssertEqual(editor.value as? String,draft)
        XCTAssertFalse(app.buttons["aiTaskStop"].exists)
        app.buttons["aiTrayOptions"].tap()
        app.buttons["AI 控制设置"].tap()
        XCTAssertTrue(app.buttons["aiToolSettings"].waitForExistence(timeout:6))
        snapshot("zh-settings")
    }

    func testAIHiddenByDefault() {
        let app = launch(mirror:true)
        XCTAssertTrue(app.buttons["runtimeSettings"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["mirrorAIControl"].exists)
        app.buttons["runtimeSettings"].tap()
        XCTAssertTrue(app.buttons["runtimeDone"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["aiControl"].exists)
    }

    func testAITrayMoveResizePinAndEdgeHandle() {
        let app = launch(mirror:true, ai:true)
        let runtime = app.buttons["runtimeSettings"]
        XCTAssertTrue(runtime.waitForExistence(timeout: 15))
        runtime.tap()
        let ai = app.buttons["aiControl"]
        XCTAssertTrue(ai.waitForExistence(timeout: 5))
        if !ai.isHittable { app.swipeUp() }
        ai.tap()
        XCTAssertTrue(app.buttons["runtimeDone"].waitForNonExistence(timeout:8))
        let drag = app.descendants(matching:.any).matching(identifier:"aiTrayDrag").firstMatch
        let resize = app.descendants(matching:.any).matching(identifier:"aiTrayResize").firstMatch
        let pin = app.buttons["aiTrayPin"]
        XCTAssertTrue(pin.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertTrue(drag.exists,app.debugDescription)
        let initialY = drag.frame.minY
        let grip = drag.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0.5)).withOffset(CGVector(dx:12,dy:0))
        grip.press(forDuration:0.05,thenDragTo:grip.withOffset(CGVector(dx:0,dy:-95)),withVelocity:.slow,thenHoldForDuration:0.1)
        XCTAssertLessThan(drag.frame.minY,initialY - 60)
        let initialRight = pin.frame.maxX
        let corner = resize.coordinate(withNormalizedOffset:CGVector(dx:0.75,dy:0.7))
        corner.press(forDuration:0.05,thenDragTo:corner.withOffset(CGVector(dx:-65,dy:55)),withVelocity:.slow,thenHoldForDuration:0.1)
        XCTAssertLessThan(pin.frame.maxX,initialRight - 40)
        let resizedRight = pin.frame.maxX
        remotePoint(app).tap()
        XCTAssertTrue(pin.isHittable)
        pin.tap()
        remotePoint(app).tap()
        let bar = app.buttons["aiTrayExpand"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let start = bar.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        let target = app.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:0.6))
        start.press(forDuration:0.05,thenDragTo:target,withVelocity:.slow,thenHoldForDuration:0.1)
        XCTAssertLessThan(bar.frame.midX,app.frame.midX)
        bar.tap()
        XCTAssertTrue(pin.waitForExistence(timeout:5))
        XCTAssertEqual(pin.frame.maxX,resizedRight,accuracy:8)
        XCUIDevice.shared.orientation = .landscapeLeft
        let shortcut = app.buttons["mirrorAIControl"]
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.frame.width > app.frame.height && shortcut.exists && resize.exists
        }, object: app)
        wait(for: [landscape], timeout: 10)
        XCTAssertLessThan(pin.frame.maxX,shortcut.frame.minX)
        snapshot("ai-tray-landscape")
    }

    func testRuntimeSettingsAndMoreActions() {
        let app = launch(mirror:true)
        XCTAssertTrue(app.buttons["runtimeSettings"].waitForExistence(timeout:15))
        app.buttons["runtimeSettings"].tap()
        XCTAssertTrue(app.buttons["runtimeDone"].waitForExistence(timeout:5))
        let toggle = app.switches["opt.navigation"], done = app.buttons["runtimeDone"]
        XCTAssertGreaterThan(done.frame.maxY,app.frame.height*0.85)
        XCTAssertLessThan(done.frame.minY-app.buttons["languagePicker"].frame.maxY,120)
        if app.frame.width > 600 {
            XCTAssertTrue(app.buttons["languagePicker"].isHittable)
            XCTAssertGreaterThan(app.switches["opt.audio"].frame.minX,toggle.frame.midX)
            XCTAssertFalse(app.buttons["settingsScrollHint"].exists)
        }
        snapshot("runtime-settings-full-height")
        done.tap()
        app.buttons["trayToggle"].tap(); app.buttons["trayMore"].tap()
        XCTAssertTrue(app.buttons["trayNotifications"].exists)
        XCTAssertTrue(app.buttons["trayQuickSettings"].exists)
        XCTAssertTrue(app.buttons["trayText"].exists)
        XCTAssertTrue(app.buttons["trayPip"].exists)
        XCTAssertTrue(app.buttons["trayScreenOff"].isHittable)
        XCTAssertTrue(app.buttons["trayScreenOn"].isHittable)
        XCTAssertTrue(app.buttons["trayPowerKey"].isHittable)
        app.buttons["trayPowerKey"].tap()
        app.buttons["trayScreenOff"].tap()
        XCTAssertTrue(app.staticTexts["Screen-off requested · control continues"].exists)
        app.buttons["trayScreenOn"].tap()
        app.buttons["trayScreenOn"].tap() // Repeating on always sends on, regardless of the previous request.
        XCTAssertFalse(app.staticTexts["Screen-off requested · control continues"].exists)
        snapshot("tray-more-actions")
    }
    func testLandscapeHandlesDockInsideVideoViewport() {
        let app = launch(mirror: true)
        let surface = app.descendants(matching: .any).matching(identifier: "remoteSurface").firstMatch
        let tray = app.buttons["trayToggle"], map = app.buttons["zoomMapExpand"]
        let settings = app.buttons["runtimeSettings"]
        let keyboard = app.buttons["keyboard"], controlKey = app.buttons["key.Ctrl"]
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(surface.waitForExistence(timeout: 10))
            XCTAssertGreaterThan(surface.frame.width, surface.frame.height)
            if !map.exists {
                tray.tap()
                app.buttons["trayZoomIn"].tap()
                collapseOverview(app)
            }
            XCTAssertTrue(tray.exists && map.exists)
            XCTAssertEqual(tray.frame.maxX, surface.frame.maxX, accuracy: 2)
            XCTAssertEqual(map.frame.minX, surface.frame.minX, accuracy: 2)
            XCTAssertEqual(map.frame.width, tray.frame.width, accuracy: 1)
            XCTAssertLessThanOrEqual(tray.frame.maxX, settings.frame.minX)
            XCTAssertTrue(settings.isHittable)

            let priorRight = surface.frame.maxX
            keyboard.tap()
            XCTAssertTrue(controlKey.waitForExistence(timeout: 5))
            XCTAssertLessThan(surface.frame.maxX, priorRight - 100)
            XCTAssertEqual(tray.frame.maxX, surface.frame.maxX, accuracy: 2)
            XCTAssertEqual(map.frame.minX, surface.frame.minX, accuracy: 2)
            keyboard.tap()
            XCTAssertTrue(controlKey.waitForNonExistence(timeout: 5))
        }
        settings.tap()
        XCTAssertTrue(app.buttons["runtimeDone"].waitForExistence(timeout: 5))
    }

    func testLandscapeSettingsRemainReachable() {
        let app = launch(mirror:true)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["runtimeSettings"].waitForExistence(timeout:15))
        app.buttons["runtimeSettings"].tap()
        XCTAssertTrue(app.buttons["runtimeDone"].waitForExistence(timeout:5))
        if app.buttons["settingsScrollHint"].exists { app.buttons["settingsScrollHint"].tap() }
        XCTAssertTrue(app.buttons["languagePicker"].isHittable)
        XCTAssertTrue(app.buttons["runtimeDone"].isHittable)
        snapshot("runtime-settings-landscape")
        app.buttons["runtimeDone"].tap()
        app.terminate()
        let form = launch()
        XCTAssertTrue(form.buttons["appSettings"].waitForExistence(timeout:15))
        form.buttons["appSettings"].tap()
        XCTAssertTrue(form.buttons["settingsDone"].waitForExistence(timeout:5))
        if form.buttons["settingsScrollHint"].exists { form.buttons["settingsScrollHint"].tap() }
        XCTAssertTrue(form.buttons["appAbout"].isHittable)
        XCTAssertTrue(form.buttons["settingsDone"].isHittable)
        form.buttons["appAbout"].tap()
        XCTAssertTrue(form.buttons["privacyPolicy"].waitForExistence(timeout:5))
        snapshot("application-settings-landscape")
    }
    func testTrayPreferencesSurviveRelaunch() {
        var app = launch(mirror:true)
        XCTAssertTrue(app.buttons["trayToggle"].waitForExistence(timeout:15))
        app.buttons["trayToggle"].tap(); app.buttons["trayMore"].tap()
        let handle = app.descendants(matching:.any).matching(identifier:"trayDragHandle").firstMatch
        let start = handle.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:-40,dy:20)))
        app.buttons["trayPin"].tap()
        let position = handle.frame
        app.terminate()
        app = launch(mirror:true,reset:false)
        let restored = app.descendants(matching:.any).matching(identifier:"trayDragHandle").firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout:15))
        XCTAssertFalse(app.buttons["trayToggle"].exists)
        XCTAssertTrue(app.buttons["trayScreenOn"].isHittable)
        XCTAssertEqual(restored.frame.minX,position.minX,accuracy:2)
        XCTAssertEqual(restored.frame.minY,position.minY,accuracy:2)
        snapshot("tray-preferences-restored")
        app.buttons["trayPin"].tap(); app.buttons["trayMore"].tap(); app.buttons["trayToggle"].tap()
        app.terminate()
        app = launch(mirror:true,reset:false)
        XCTAssertTrue(app.buttons["trayToggle"].waitForExistence(timeout:15))
        XCTAssertFalse(app.buttons["trayScreenOn"].exists)
        app.buttons["trayToggle"].tap()
        XCTAssertEqual(app.buttons["trayMore"].label,"More")
    }
    func testViewOnlyDisablesRemoteActions() {
        let app = launch(mirror:true,viewOnly:true,ai:true)
        XCTAssertTrue(app.buttons["mirrorAIControl"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["mirrorAIControl"].isEnabled)
        XCTAssertTrue(app.buttons["trayToggle"].waitForExistence(timeout:15))
        app.buttons["trayToggle"].tap(); app.buttons["trayMore"].tap()
        for id in ["trayBack","trayHome","trayRecents","trayRotateLeft","trayRotateRight","trayNotifications","trayQuickSettings","trayText","trayScreenOff","trayScreenOn","trayPowerKey"] {
            XCTAssertFalse(app.buttons[id].isEnabled,id)
        }
        XCTAssertTrue(app.buttons["trayFit"].isEnabled)
    }
}
