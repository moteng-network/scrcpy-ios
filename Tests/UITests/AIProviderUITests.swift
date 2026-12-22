import XCTest

final class AIProviderUITests: XCTestCase {
    private func capture(_ name:String) {
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testManualOptInPersistsAndCanBeDisabled() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-reset"]
        app.launch()
        let toggle = app.switches["aiEnabled"]
        let settings = app.buttons["aiProviders"]
        for expected in ["0", "1", "0"] {
            app.buttons["appSettings"].tap()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.value as? String, expected)
            XCTAssertEqual(settings.exists, expected == "1")
            if expected == "0" && app.launchArguments.isEmpty { break }
            toggle.tap()
            app.terminate()
            app.launchArguments = []
            app.launch()
        }
    }

    func testAIControlSettingsShowsSectionsAndRemembersToolSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["SCRCPY_AI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["--ui-test-ai", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        func showTools() {
            app.buttons["appSettings"].tap()
            app.buttons["aiProviders"].tap()
            XCTAssertTrue(app.buttons["aiProviderModelsEntry"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["aiSkillSettings"].exists)
            XCTAssertTrue(app.buttons["aiMcpSettings"].exists)
            capture("control-settings")
            app.buttons["aiToolSettings"].tap()
        }
        app.launch()
        showTools()
        let key = app.switches["aiTool.key"]
        XCTAssertTrue(key.waitForExistence(timeout: 6))
        if !key.isHittable { app.swipeUp() }
        XCTAssertEqual(key.value as? String, "1")
        key.tap()
        XCTAssertEqual(key.value as? String, "0")
        app.terminate()
        app.launch()
        showTools()
        XCTAssertEqual(key.value as? String, "0")
    }

    func testMultipleProvidersAndSelectedModelSurviveRestart() {
        continueAfterFailure = false
        let store = UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["SCRCPY_AI_TEST_STORE"] = store
        app.launchArguments = ["--ui-test-ai", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        func showProviders(first: Bool = false) {
            app.buttons["appSettings"].tap()
            app.buttons["aiProviders"].tap()
            XCTAssertTrue(app.buttons["aiProviderModelsEntry"].waitForExistence(timeout: 6))
            capture("model-settings")
            app.buttons["aiProviderModelsEntry"].tap()
            if first {
                XCTAssertTrue(app.textFields["aiProviderName"].waitForExistence(timeout: 7))
                capture("add-provider")
                return
            }
            XCTAssertTrue(app.buttons["aiProviderAdd"].waitForExistence(timeout: 7))
        }
        func add(_ name: String, model: String) {
            let addButton = app.buttons["aiProviderAdd"]
            let nameField = app.textFields["aiProviderName"]
            if !nameField.exists {
                XCTAssertTrue(addButton.waitForExistence(timeout: 7))
                if !addButton.isHittable { app.swipeUp() }
                addButton.tap()
            }
            if !nameField.waitForExistence(timeout: 3), addButton.isHittable { addButton.tap() }
            XCTAssertTrue(nameField.waitForExistence(timeout: 10), app.debugDescription)
            nameField.tap()
            nameField.typeText(name)
            let addModel = app.buttons["aiProviderAddModel"]
            if !addModel.isHittable { app.swipeUp() }
            addModel.tap()
            let modelID = app.textFields["aiModelName"]
            XCTAssertTrue(modelID.waitForExistence(timeout: 6))
            capture("model-editor")
            modelID.tap()
            modelID.typeText(model)
            let testConnection = app.buttons["aiModelTest"]
            XCTAssertTrue(testConnection.exists)
            XCTAssertTrue(testConnection.isEnabled)
            app.buttons["aiModelSave"].tap()
            app.buttons["aiProviderSave"].tap()
            XCTAssertTrue(app.buttons["aiProviderAdd"].waitForExistence(timeout: 6))
        }
        app.launch()
        showProviders(first: true)
        add("Fixture A", model: "model-a")
        add("Fixture B", model: "model-b")
        func providerPicker() -> XCUIElement {
            let candidates = app.buttons.matching(identifier: "aiModelPicker")
            return candidates.allElementsBoundByIndex.last(where: \.isHittable) ?? candidates.firstMatch
        }
        providerPicker().tap()
        app.buttons["model-b"].tap()
        XCTAssertTrue(providerPicker().label.contains("Fixture B / model-b"))
        app.terminate()
        app.launch()
        showProviders()
        XCTAssertTrue(providerPicker().label.contains("Fixture B / model-b"))
    }
}
