import XCTest
@testable import ScrcpyCore

final class AIProviderTests: XCTestCase {
    func testCorrectionAfterStoppedTaskKeepsGoalUnderBudget() throws {
        let goal="元旦在上海两个人去哪玩"
        let turns=[AIConversationContext(user:"older",status:"completed",result:String(repeating:"x",count:700)),
                   AIConversationContext(user:goal,status:"stopped",result:"cancelled"),
                   AIConversationContext(user:"指的是明年的元旦",status:"failed",result:"error")]
        let prompt=AIConversationContext.prompt(turns,budget:200)
        XCTAssertTrue(prompt.contains(goal))
        XCTAssertTrue(prompt.contains("stopped"))
        XCTAssertTrue(prompt.contains("指的是明年的元旦"))
        XCTAssertFalse(prompt.contains("result"))
        XCTAssertLessThanOrEqual(prompt.utf8.count,200)
        XCTAssertEqual(AIConversationContext.prompt(turns,budget:1),"")
        XCTAssertEqual(AIConversationContext.prompt([],budget:300),"")
    }

    @MainActor func testRateLimitAndTruncationRecoverOnSameStep() async throws {
        var delays=[Int]()
        let move=try await AIModelRetry.run { attempt,repair in
            switch attempt {
            case 1: throw AIProviderError.status(429)
            case 2,3:
                let reply=AIModelReply(text:#"{"action":"home"}"#,finishReason:attempt == 2 ? "length" : "max_tokens",usage:AIModelUsage())
                return try reply.action()
            default:
                XCTAssertTrue(repair.contains("truncated"))
                return try AIControlMove.parseReply(#"{"action":"back"}"#)
            }
        } onRetry: { _,_,delay in delays.append(delay) }
        XCTAssertEqual(delays,[0,0,0])
        XCTAssertEqual(move.action,.back)
    }

    @MainActor func testRetryExhaustionAndCancellation() async {
        var calls=0
        do {
            _=try await AIModelRetry.run { _,_ in
                calls += 1
                throw AIProviderError.status(429,retryAfter:0)
            } onRetry: { _,_,_ in }
            XCTFail()
        } catch { guard case AIProviderError.status(429,_)=error else { return XCTFail() } }
        XCTAssertEqual(calls,4)
        do {
            _=try await AIModelRetry.run { _,_ in
                calls += 1
                throw URLError(.timedOut)
            } onRetry: { _,_,_ in throw CancellationError() }
            XCTFail()
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(calls,5)
    }

    func testRetryTimingAndPermanentFailures() {
        XCTAssertEqual(AIModelRetry.retryAfter(" 12 "),12)
        XCTAssertEqual(AIModelRetry.retryAfter("Thu, 01 Jan 1970 00:00:10 GMT",now:Date(timeIntervalSince1970:2)),8)
        XCTAssertNil(AIModelRetry.retryAfter("-2"))
        XCTAssertEqual(AIModelRetry.delay(AIProviderError.status(429,retryAfter:9),retry:1),9)
        XCTAssertEqual((1...3).map { AIModelRetry.delay(URLError(.timedOut),retry:$0) },[1,2,4])
        XCTAssertEqual(AIModelRetry.delay(AIProviderError.status(503),retry:2),2)
        XCTAssertNil(AIModelRetry.delay(AIProviderError.status(401),retry:1))
        XCTAssertNil(AIModelRetry.delay(URLError(.cancelled),retry:1))
        XCTAssertNil(AIModelRetry.delay(AIControlFailure.disconnected,retry:1))
    }

    func testActionReplyReasons() {
        let cases:[(String,AIControlMove.ReplyError)] = [
            ("plain text",.malformed), (#"{"action":"unknown"}"#,.fields),
            (#"{"action":"tap","node":0}"#,.arguments), (String(repeating:"a",count:8193),.oversized)
        ]
        for (reply,reason) in cases {
            XCTAssertThrowsError(try AIControlMove.parseReply(reply)) {
                XCTAssertEqual($0 as? AIControlMove.ReplyError,reason)
            }
        }
    }

    func testWakeSequenceExample() throws {
        let move=try AIControlMove.parse(AIControlMove.wakeSequence)
        XCTAssertEqual(move.actions?.map(\.action),[.display,.swipe])
        XCTAssertEqual(move.actions?.first?.on,true)
    }

    private func provider(_ name: String, models: [String]) -> AIProvider {
        var value = AIProvider()
        value.name = name
        value.models = models.map { AIProviderModel(name: $0) }
        return value
    }

    func testDeletingOrEditingProviderRepairsOnlyAnInvalidSelection() throws {
        let first = provider("A", models: ["text", "vision"])
        var second = provider("B", models: [" claude "])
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
        XCTAssertEqual(body["max_completion_tokens"] as? Int, 64_000)
        XCTAssertEqual(selected.models[1].inputBudget, 256_000)
        XCTAssertNil(body["reasoning_effort"])
        XCTAssertThrowsError(try AIProviderRequest.make(provider: selected, model: "model-b", system: "s", text: "", jpeg: Data([1])))
        selected.kind = .anthropic
        selected.baseURL = ""
        selected.models[0].acceptsImages = true
        selected.models[0].reasoning = .high
        selected.models[0].contextSize = 32_000
        selected.models[0].outputLimit = 4_096
        let image = try AIProviderRequest.make(provider: selected, model: "model-a", system: "s", text: "", jpeg: Data([1]))
        XCTAssertEqual(image.url?.path, "/v1/messages")
        XCTAssertEqual(image.value(forHTTPHeaderField: "x-api-key"), "test-key")
        XCTAssertNil(image.value(forHTTPHeaderField: "Authorization"))
        let imageBody = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(image.httpBody)) as? [String: Any])
        XCTAssertEqual(imageBody["max_tokens"] as? Int, 4_096)
        XCTAssertEqual((imageBody["thinking"] as? [String: String])?["type"], "adaptive")
        XCTAssertEqual((imageBody["output_config"] as? [String: String])?["effort"], "high")
        let messages = try XCTUnwrap(imageBody["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        let source = try XCTUnwrap(content.first { $0["type"] as? String == "image" }?["source"] as? [String: String])
        XCTAssertEqual(source["media_type"], "image/jpeg")
        XCTAssertEqual(source["data"], Data([1]).base64EncodedString())
        selected.baseURL = "https://wrong.example/#redirect"
        XCTAssertThrowsError(try selected.endpoint())
    }

    func testLegacyProviderMigrationRetainsSettingsAndRenamingKeepsSelection() throws {
        let saved = #"""
        {"providers":[{"id":"8AD9C005-2E29-4D04-9D00-969546CEE661","name":"Legacy","kind":"openAI",
        "baseURL":"https://provider.example","apiKey":"test","models":["first","second"],"acceptsImages":true}],
        "selection":{"providerID":"8AD9C005-2E29-4D04-9D00-969546CEE661","model":"second"}}
        """#
        var config = try JSONDecoder().decode(AIProviders.self, from: Data(saved.utf8))
        var value = try XCTUnwrap(config.providers.first)
        XCTAssertEqual(value.models.map(\.acceptsImages), [true, true])
        value.models[1].name = "renamed"
        value.models[1].acceptsImages = false
        value.models[1].reasoning = .medium
        value.models[1].contextSize = 8192
        try config.save(value)
        XCTAssertEqual(config.selection?.model, "renamed")
        let request = try AIProviderRequest.make(provider: value, model: "renamed", system: "s", text: "task")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["reasoning_effort"] as? String, "medium")
        let replay = try JSONDecoder().decode(AIProviders.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(replay.providers.first?.models, value.models)
    }



    func testPowerAndStorageActionsDoNotRequireAUIElement() throws {
        let wake = try AIControlMove.parse(#"{"action":"display","on":true}"#)
        XCTAssertEqual(wake.action,.display)
        XCTAssertEqual(wake.on,true)
        XCTAssertNil(wake.node)
        XCTAssertEqual(try AIControlMove.parse(#"{"action":"power"}"#).action,.power)
        let storage = try AIControlMove.parse(AIControlTool.openSettings.example)
        XCTAssertEqual(storage.action,.openSettings)
        XCTAssertEqual(storage.page,"storage")
        XCTAssertTrue(AIControlSettings().allows(.openSettings))
        XCTAssertThrowsError(try AIControlMove.parse("Looking for Storage")) { error in
            guard case AIControlFailure.invalidAction = error else { return XCTFail("Unexpected error: \(error)") }
        }
    }

    func testLocalCalculatorUsesDecimalArithmetic() throws {
        let local=AILocalTools(directory:FileManager.default.temporaryDirectory,city:nil)
        func calculate(_ operation:String,_ left:String,_ right:String) throws -> [String:Any] {
            let text=try local.run(.calculate,arguments:.object([
                "operation":.string(operation),"left":.string(left),"right":.string(right)
            ]))
            return try XCTUnwrap(JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any])
        }
        XCTAssertEqual(try calculate("add","0.1","0.2")["value"] as? String,"0.3")
        XCTAssertEqual(try calculate("multiply","9999999999999999","9999999999999999")["value"] as? String,
                       "99999999999999980000000000000001")
        XCTAssertEqual(try calculate("divide","1","3")["rounded"] as? Bool,true)
        XCTAssertThrowsError(try calculate("divide","1","0"))
    }

    func testUsageSeparatesCacheHitsAndSupportsMissingFigures() throws {
        let openAI=Data(#"{"choices":[{"message":{"content":"{}"},"finish_reason":"stop"}],"usage":{"prompt_tokens":70,"prompt_tokens_details":{"cached_tokens":20},"completion_tokens":10}}"#.utf8)
        let anthropic=Data(#"{"content":[{"type":"text","text":"{}"}],"stop_reason":"end_turn","usage":{"input_tokens":5,"cache_creation_input_tokens":8,"cache_read_input_tokens":40,"output_tokens":2}}"#.utf8)
        let textOnly=Data(#"{"choices":[{"message":{"content":"{}"},"finish_reason":"length"}]}"#.utf8)
        var total=try AIProviderRequest.reply(openAI,protocol:.openAI).usage
        XCTAssertEqual(total, AIModelUsage(input:50,cached:20,output:10))
        total.add(try AIProviderRequest.reply(anthropic,protocol:.anthropic).usage)
        XCTAssertEqual(total, AIModelUsage(input:63,cached:60,output:12))
        let missing=try AIProviderRequest.reply(textOnly,protocol:.openAI)
        XCTAssertEqual(missing.finishReason,"length")
        XCTAssertFalse(missing.usage.isComplete)
        total.add(missing.usage)
        XCTAssertEqual(total, AIModelUsage(input:63,cached:60,output:12))
    }

    func testWebSearchAndActionFormattingAreValidated() throws {
        let action=try AIControlMove.parse(AIControlTool.searchWeb.example)
        XCTAssertEqual(action.action,.searchWeb)
        XCTAssertThrowsError(try AIControlMove.parse(#"{"action":"search_web","arguments":{"engine":"invalid","query":"weather"}}"#))
        XCTAssertThrowsError(try AIControlMove.parse(#"{"action":"display","on":"true"}"#))
        let wrapped="Next action\n```json\n"+AIControlTool.searchWeb.example+"\n```"
        XCTAssertEqual(try AIControlMove.parse(wrapped).action,.searchWeb)
        XCTAssertThrowsError(try AIControlMove.parse(wrapped+"\n"+wrapped))
    }

    func testWorkspacePersistsAcrossToolInstancesAndRejectsEscapes() throws {
        let path=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:path) }
        let writer=AILocalTools(directory:path,city:"Hangzhou")
        let file:AIJSON = .object(["name":.string("notes.md"),"contents":.string("Durable note")])
        _=try writer.run(.writeFile,arguments:file)
        let reader=AILocalTools(directory:path,city:nil)
        XCTAssertTrue(try reader.run(.listFiles,arguments:nil).contains("notes.md"))
        XCTAssertTrue(try reader.run(.readFile,arguments:.object(["name":.string("notes.md")])).contains("Durable note"))
        XCTAssertThrowsError(try reader.run(.writeFile,arguments:file))
        XCTAssertThrowsError(try reader.run(.readFile,arguments:.object(["name":.string("../notes.md")])))
        XCTAssertTrue(try writer.run(.location,arguments:nil).contains("Hangzhou"))
    }

    func testModelRejectsInvalidActionAndUnknownSettingsPage() throws {
        XCTAssertThrowsError(try AIControlMove.parse("Please wait while I open Chrome."))
        XCTAssertThrowsError(try AIControlMove.parse(#"{"action":"search","query":"weather"}"#))
        XCTAssertThrowsError(try AIControlMove.parse(#"{"action":"open_settings","page":"unknown"}"#))
        XCTAssertEqual(try AIControlMove.parse(AIControlTool.writeFile.example).action,.writeFile)
    }

    func testObservationBudgetPreservesWholeUIElements() throws {
        let title = String(repeating: "a", count: 120)
        let xml = "<hierarchy>" + (1...60).map { "<node text=\"\($0) \(title)\" bounds=\"[0,0][100,100]\"/>" }.joined() + "</hierarchy>"
        let nodes = try AIControlHierarchy.parse(Data(xml.utf8))
        var model = AIProviderModel(name: "small"); model.contextSize = 2048
        let output = try AIObservationBudget.encode(nodes, prefix: "task", system: "rules", model: model, sendsImage: false)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [[String: Any]])
        XCTAssertFalse(sent.isEmpty)
        XCTAssertLessThan(sent.count, nodes.count)
        XCTAssertEqual(sent.compactMap { $0["id"] as? Int }, Array(1...sent.count))
    }

    func testControlSettingsMigrateFromBeforeToolsAndPersistOverrides() throws {
        var options = try JSONDecoder().decode(AIProviders.self, from: Data(#"{"providers":[]}"#.utf8))
        XCTAssertTrue(options.control.allows(.key))
        XCTAssertTrue(options.control.allows(.power))
        XCTAssertEqual(options.control.effectiveStepLimit, 100)
        XCTAssertEqual(AIControlSettings.validStepLimit(20), 20)
        options.control.stepLimit = 1_000
        options.control.tools["power"] = false
        options.control.tools["tap"] = false
        let restored = try JSONDecoder().decode(AIProviders.self, from: JSONEncoder().encode(options))
        XCTAssertFalse(restored.control.allows(.power))
        XCTAssertFalse(restored.control.allows(.tap))
        XCTAssertEqual(restored.control.effectiveStepLimit, 1_000)
    }

    func testSequenceValidatesEveryActionBeforeExecution() throws {
        let move=try AIControlMove.parse(AIControlMove.sequenceExample)
        XCTAssertEqual(move.actions?.map(\.action), [.text,.key])
        XCTAssertEqual(move.actions?.last?.delayMs, 10)
        let tools=try AIControlMove.parse(#"{"action":"sequence","actions":[{"action":"tap","node":1},{"action":"list_files"},{"action":"vibrate","durationMs":80}]}"#)
        XCTAssertEqual(tools.actions?.map(\.action), [.tap,.listFiles,.vibrate])
        XCTAssertThrowsError(try AIControlMove.parse(#"{"action":"sequence","actions":[{"action":"image"},{"action":"home"}]}"#))
        XCTAssertThrowsError(try AIControlMove.parse(#"{"action":"sequence","actions":[{"action":"home"},{"action":"point","x":10,"y":20}]}"#))
        XCTAssertThrowsError(try AIControlMove.parse(AIControlMove.sequenceExample.replacingOccurrences(of:"10}",with:"-10}")))
    }

    func testSequenceTapTargetMustStillMatchItsOriginalIdentityAndPosition() throws {
        let initial = #"<hierarchy><node text="Send" class="android.widget.Button" bounds="[10,20][40,60]"/></hierarchy>"#
        let moved = initial.replacingOccurrences(of:"[10,20][40,60]",with:"[30,20][60,60]")
        let changed = initial.replacingOccurrences(of:"Send",with:"Cancel")
        let target=try XCTUnwrap(AIControlHierarchy.parse(Data(initial.utf8)).first)
        XCTAssertTrue(target.matchesTarget(target))
        XCTAssertFalse(target.matchesTarget(try XCTUnwrap(AIControlHierarchy.parse(Data(moved.utf8)).first)))
        XCTAssertFalse(target.matchesTarget(try XCTUnwrap(AIControlHierarchy.parse(Data(changed.utf8)).first)))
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
