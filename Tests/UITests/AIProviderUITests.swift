import XCTest

final class AIProviderUITests: XCTestCase {
    func testMultipleProvidersAndSelectedModelSurviveRestart() {
        continueAfterFailure = false
        let store = UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["SCRCPY_AI_TEST_STORE"] = store
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        func showProviders() {
            app.buttons["appSettings"].tap()
            app.buttons["aiProviders"].tap()
            XCTAssertTrue(app.buttons["aiProviderAdd"].waitForExistence(timeout: 7))
        }
        func add(_ name: String, model: String) {
            app.buttons["aiProviderAdd"].tap()
            let nameField = app.textFields["aiProviderName"]
            XCTAssertTrue(nameField.waitForExistence(timeout: 6), app.debugDescription)
            nameField.tap()
            nameField.typeText(name)
            let models = app.textViews["aiProviderModels"]
            if !models.isHittable { app.swipeUp() }
            models.tap()
            models.typeText(model)
            app.buttons["aiProviderSave"].tap()
            XCTAssertTrue(app.buttons["aiProviderAdd"].waitForExistence(timeout: 6))
        }
        app.launch()
        showProviders()
        add("Fixture A", model: "model-a")
        add("Fixture B", model: "model-b")
        app.buttons["aiModelPicker"].tap()
        app.buttons["model-b"].tap()
        XCTAssertTrue(app.buttons["aiModelPicker"].label.contains("Fixture B / model-b"))
        app.terminate()
        app.launch()
        showProviders()
        XCTAssertTrue(app.buttons["aiModelPicker"].label.contains("Fixture B / model-b"))
    }
}
