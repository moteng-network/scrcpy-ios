import XCTest
@testable import ScrcpyCore

final class AIProviderTests: XCTestCase {
    private func provider(_ name: String, models: [String]) -> AIProvider {
        var value = AIProvider()
        value.name = name
        value.models = models
        return value
    }

    func testDeletingOrEditingProviderRepairsOnlyAnInvalidSelection() throws {
        let first = provider("A", models: ["text", "vision"])
        var second = provider("B", models: ["claude", " claude "])
        second.kind = .anthropic
        var config = AIProviders()
        try config.save(first)
        try config.save(second)
        let chosen = AIModelChoice(providerID: second.id, model: "claude")
        config.selection = chosen
        try config.save(first)
        XCTAssertEqual(config.selection, chosen)
        XCTAssertEqual(config.choices.count, 3)
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(AIProviders.self, from: data).selection, chosen)
        config.delete(second.id)
        XCTAssertEqual(config.selection, AIModelChoice(providerID: first.id, model: "text"))
    }

    func testModelAndCredentialsGoToTheSelectedEndpoint() throws {
        var selected = provider("Custom", models: ["model-a", "model-b"])
        selected.baseURL = "https://provider.example/api/v3/"
        selected.apiKey = "test-key"
        let request = try AIProviderRequest.make(provider: selected, model: "model-b", system: "sys", text: "task")
        XCTAssertEqual(request.url?.absoluteString, "https://provider.example/api/v3/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "model-b")
        XCTAssertThrowsError(try AIProviderRequest.make(provider: selected, model: "model-b", system: "s", text: "", jpeg: Data([1])))
        selected.kind = .anthropic
        selected.baseURL = ""
        selected.acceptsImages = true
        let image = try AIProviderRequest.make(provider: selected, model: "model-a", system: "s", text: "", jpeg: Data([1]))
        XCTAssertEqual(image.url?.path, "/v1/messages")
        XCTAssertEqual(image.value(forHTTPHeaderField: "x-api-key"), "test-key")
        XCTAssertNil(image.value(forHTTPHeaderField: "Authorization"))
        let imageBody = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(image.httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(imageBody["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        let source = try XCTUnwrap(content.first { $0["type"] as? String == "image" }?["source"] as? [String: String])
        XCTAssertEqual(source["media_type"], "image/jpeg")
        XCTAssertEqual(source["data"], Data([1]).base64EncodedString())
        selected.baseURL = "https://wrong.example/#redirect"
        XCTAssertThrowsError(try selected.endpoint())
    }

    func testControlSettingsMigrateFromBeforeToolsAndPersistOverrides() throws {
        var options = try JSONDecoder().decode(AIProviders.self, from: Data(#"{"providers":[]}"#.utf8))
        XCTAssertTrue(options.control.allows(.key))
        XCTAssertFalse(options.control.allows(.power))
        options.control.tools["power"] = true
        options.control.tools["tap"] = false
        let restored = try JSONDecoder().decode(AIProviders.self, from: JSONEncoder().encode(options))
        XCTAssertTrue(restored.control.allows(.power))
        XCTAssertFalse(restored.control.allows(.tap))
    }

    func testNamedKeysKeepSystemPowerSeparateAndProduceModifierEvents() throws {
        let stroke = try AIKeyStroke(key: "Enter", modifiers: ["ctrl", "shift"])
        XCTAssertEqual(stroke.code, 66)
        XCTAssertEqual(stroke.meta, 0x3041)
        let bytes = Array(Control.chord(stroke.code, meta: stroke.meta))
        XCTAssertEqual(stride(from: 5, to: bytes.count, by: 14).map { bytes[$0] }, [113, 59, 66, 66, 59, 113])
        XCTAssertEqual(try AIKeyStroke(key: "menu", modifiers: []).code, 82)
        XCTAssertThrowsError(try AIKeyStroke(key: "power", modifiers: []))
    }

    func testHierarchyOmitsPasswordTextAndOnlyParsesKnownActions() throws {
        let sample = """
        <hierarchy><node text="Open" class="android.widget.Button" bounds="[10,20][40,60]"/>
        <node text="not-for-model" password="true" focusable="true" bounds="[0,0][100,50]"/>
        <node text="hidden" visible-to-user="false" bounds="[1,1][50,50]"/></hierarchy>
        """
        let nodes = try AIControlHierarchy.parse(Data(sample.utf8))
        XCTAssertEqual(nodes.map(\.text), ["Open", ""])
        XCTAssertEqual(nodes.first?.x, 25)
        XCTAssertEqual(nodes.first?.y, 40)
        let move = try AIControlMove.parse("\u{60}\u{60}\u{60}json\n{\"action\":\"tap\",\"node\":1}\n\u{60}\u{60}\u{60}")
        XCTAssertEqual(move.action, .tap)
        XCTAssertThrowsError(try AIControlMove.parse("{\"action\":\"shell\"}"))
    }
}
