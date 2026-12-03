import XCTest

final class AIProviderUITests: XCTestCase {
    func testAIControlSettingsShowsSectionsAndRemembersToolSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["SCRCPY_AI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        func showTools() {
            app.buttons["appSettings"].tap()
            app.buttons["aiProviders"].tap()
            XCTAssertTrue(app.buttons["aiProviderModelsEntry"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["aiSkillSettings"].exists)
            XCTAssertTrue(app.buttons["aiMcpSettings"].exists)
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
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        func showProviders() {
            app.buttons["appSettings"].tap()
            app.buttons["aiProviders"].tap()
            app.buttons["aiProviderModelsEntry"].tap()
            XCTAssertTrue(app.buttons["aiProviderAdd"].waitForExistence(timeout: 7))
        }
        func add(_ name: String, model: String) {
            let addButton = app.buttons["aiProviderAdd"]
            XCTAssertTrue(addButton.waitForExistence(timeout: 7))
            if !addButton.isHittable { app.swipeUp() }
            let nameField = app.textFields["aiProviderName"]
            addButton.tap()
            if !nameField.waitForExistence(timeout: 3), addButton.isHittable { addButton.tap() }
            XCTAssertTrue(nameField.waitForExistence(timeout: 10), app.debugDescription)
            nameField.tap()
            nameField.typeText(name)
            let addModel = app.buttons["aiProviderAddModel"]
            if !addModel.isHittable { app.swipeUp() }
            addModel.tap()
            let modelID = app.textFields["aiModelName"]
            XCTAssertTrue(modelID.waitForExistence(timeout: 6))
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
        showProviders()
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
