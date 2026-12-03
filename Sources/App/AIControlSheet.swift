import SwiftUI
import ScrcpyCore

struct AIControlSheet: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    @ObservedObject var access: AIControlAccess
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var instruction = ""
    @State private var status = ""
    @State private var running: Task<Void, Never>?
    @State private var purchasing = false
    @State private var providers = false
    @State private var selectedSkill: UUID?
    @State private var approval: MCPApproval?
    @State private var showingApproval = false
    private struct MCPApproval {
        let message: String
        let reply: CheckedContinuation<Bool, Never>
    }
    @StateObject private var voice = AIVoiceInput()
    @AppStorage("ai.voice.language") private var voiceLanguage = Locale.preferredLanguages.first ?? "en-US"

    var body: some View {
        SheetPanel(title: L("AI 控制","AI control"), subtitle: "", model: model) {
            VStack(alignment: .leading, spacing: 14) {
                if access.unlocked {
                    AIModelMenu(store: store, disabled: running != nil, onError: { status = aiErrorMessage($0) })
                    let enabledSkills = store.configuration.control.skills.filter(\.enabled)
                    if !enabledSkills.isEmpty {
                        Picker(L("Skill","Skill"), selection: $selectedSkill) {
                            Text(L("无 Skill","No skill")).tag(nil as UUID?)
                            ForEach(enabledSkills) { skill in Text(skill.name).tag(Optional(skill.id)) }
                        }.disabled(running != nil)
                    }
                    Button(L("AI 控制设置","AI control settings")) { providers = true }
                        .buttonStyle(AppButton()).disabled(running != nil)
                    if store.configuration.selection == nil {
                        Text(L("请先在 AI 控制设置中添加模型。","Add a model in AI control settings."))
                            .font(.caption).foregroundStyle(Theme.muted)
                    } else if let choice = store.configuration.selection,
                              let provider = store.configuration.provider(for: choice) {
                        let description = provider.model(named: choice.model)?.acceptsImages == true && store.configuration.control.allows(.image)
                            ? L("任务、界面文字和按需取得的投屏图像会发送给 ","The task, on-screen text, and any needed video frame are sent to ")
                            : L("任务和界面文字会发送给 ","The task and on-screen text are sent to ")
                        Text(description + provider.name + "。").font(.caption).foregroundStyle(Theme.muted)
                        TextEditor(text: $instruction)
                            .frame(minHeight: 96).scrollContentBackground(.hidden)
                            .padding(10).background(Theme.field).clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel(L("输入任务","Task instruction")).accessibilityIdentifier("aiTask")
                            .disabled(running != nil)
                        if AIVoiceInput.supported { voiceControls }
                    }
                } else {
                    Text(L("一次购买解锁 AI 控制。模型调用费由你选择的提供商结算。",
                           "Unlock AI control with a one-time purchase. Your chosen provider bills model usage separately."))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    if let product = access.product {
                        Button(L("解锁 AI 控制","Unlock AI control") + " · " + product.displayPrice) {
                            performPurchase { try await access.purchase() }
                        }.buttonStyle(AppButton(primary: true)).disabled(purchasing)
                    }
                    Button(L("恢复购买","Restore purchases")) {
                        performPurchase {
                            try await access.restore()
                            if !access.unlocked { status = L("这个商店账号没有已购买的 AI 控制。","This store account has no AI control purchase.") }
                        }
                    }.buttonStyle(AppButton()).disabled(purchasing)
                }
                if purchasing || running != nil { ProgressView() }
                if !status.isEmpty {
                    Text(status).font(.subheadline).textSelection(.enabled)
                        .accessibilityIdentifier("aiTaskStatus")
                }
            }
        } footer: {
            HStack {
                Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton())
                if running != nil {
                    Button(L("停止","Stop"), action: cancelRun).buttonStyle(AppButton(danger: true))
                } else if access.unlocked {
                    Button(L("发送并开始","Send and start"), action: start).buttonStyle(AppButton(primary: true))
                        .disabled(instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                  store.configuration.selection == nil || model.aiSession == nil || voice.busy || voice.recording)
                        .accessibilityIdentifier("aiTaskStart")
                }
            }
        }
        .task {
            await access.refresh()
            if !access.unlocked {
                do {
                    try await access.loadProduct()
                    if access.product == nil { status = L("商店商品暂不可用。","The store product is unavailable.") }
                } catch { status = L("无法连接 App Store。","Could not connect to the App Store.") }
            }
        }
        .sheet(isPresented: $providers) {
            AIControlSettingsView(model: model, store: store).presentationDetents([.large])
        }
        .alert(L("允许 MCP 调用？","Allow MCP call?"), isPresented: $showingApproval, presenting: approval) { _ in
            Button(L("允许一次","Allow once")) { resolveApproval(true) }
            Button(L("拒绝","Deny"), role: .cancel) { resolveApproval(false) }
        } message: { item in Text(item.message) }
        .onDisappear { cancelRun(); voice.cancel() }
        .onChange(of: scenePhase) { if $0 == .background { cancelRun(); voice.cancel() } }
    }

    private var voiceControls: some View {
        let languages = ["zh-CN", "en-US", "ja-JP", "ko-KR", "fr-FR", "de-DE", "es-ES", "it-IT", "pt-BR"]
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    ForEach(languages, id: \.self) { language in
                        Button(model.effectiveLocale.localizedString(forIdentifier: language) ?? language) { voiceLanguage = language }
                    }
                } label: {
                    Label(model.effectiveLocale.localizedString(forIdentifier: voiceLanguage) ?? voiceLanguage, systemImage: "globe")
                }.disabled(voice.busy || voice.recording || running != nil)
                Spacer()
                Button {
                    if voice.recording { voice.finishRecording() }
                    else {
                        voice.start(language: voiceLanguage, playingRemoteAudio: model.profile.forwardAudio) { text in
                            instruction += (instruction.isEmpty ? "" : "\n") + text
                        }
                    }
                } label: {
                    Label(voice.recording ? L("结束录音","Finish recording") : L("语音输入","Voice input"),
                          systemImage: voice.recording ? "stop.circle" : "mic")
                }.buttonStyle(AppButton()).disabled(voice.busy || running != nil || model.profile.forwardMic)
            }
            if model.profile.forwardMic {
                Text(L("关闭麦克风转发后可使用语音输入。","Turn off microphone forwarding to use voice input."))
                    .font(.caption).foregroundStyle(Theme.muted)
            } else if !voice.message.isEmpty {
                Text(voice.message).font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    @MainActor private func performPurchase(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !purchasing else { return }
        purchasing = true
        status = ""
        Task {
            defer { purchasing = false }
            do { try await operation() }
            catch { status = L("商店操作失败，请稍后重试。","The store operation failed. Please try again.") }
        }
    }

    @MainActor private func cancelRun() {
        running?.cancel()
        resolveApproval(false)
    }

    @MainActor private func resolveApproval(_ decision: Bool) {
        guard let current = approval else { return }
        approval = nil
        showingApproval = false
        current.reply.resume(returning: decision)
    }

    @MainActor private func start() {
        guard running == nil, access.unlocked, let session = model.aiSession,
              let choice = store.configuration.selection, let provider = store.configuration.provider(for: choice) else { return }
        let task = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty, task.utf8.count <= 8192 else {
            status = L("任务文字最多 8 KB。","Task text must not exceed 8 KB.")
            return
        }
        status = L("读取远端界面…","Reading the Android screen…")
        let configuration = store.configuration.control
        let skill = configuration.skills.first { $0.id == selectedSkill && $0.enabled }
        running = Task {
            defer { running = nil }
            do { status = try await run(task, using: choice, provider: provider, session: session, settings: configuration, skill: skill) }
            catch is CancellationError { status = L("任务已停止。","Task stopped.") }
            catch { status = taskError(error) }
        }
    }

    @MainActor private func run(_ task: String, using choice: AIModelChoice, provider: AIProvider, session: ScrcpySession,
                                settings: AIControlSettings, skill: AISkill?) async throws -> String {
        guard let modelOptions = provider.model(named: choice.model) else { throw AIProviderError.model }
        let imageAllowed = modelOptions.acceptsImages && settings.allows(.image)
        let enabled = AIControlTool.allCases.filter { settings.allows($0) && ($0 != .image && $0 != .point || imageAllowed) }
        var catalog = enabled.map(\.example).joined(separator: "\n")
        if enabled.contains(.key) { catalog += "\n" + AIKeyStroke.description }
        if enabled.contains(.rotate) { catalog += "\nrotate direction is left or right." }
        if enabled.contains(.vibrate) { catalog += "\nvibrate durationMs must be 50–500." }
        if enabled.contains(.display) { catalog += "\ndisplay on=true wakes Android; on=false turns off only the physical display." }
        if enabled.contains(.power) { catalog += "\npower briefly presses Android's power button and toggles sleep." }
        var tools: [String: (AIMCPServer, AIMCPTool)] = [:]
        var index = 1
        for server in settings.servers where server.enabled {
            for tool in server.tools where server.allowed.contains(tool.name) {
                let id = "mcp_\(index)"
                tools[id] = (server, tool)
                index += 1
                catalog += "\n" + #"{"action":"mcp","tool":""# + id + #"","arguments":{}}"# + " " + tool.name + " " + tool.description + " " + tool.schema
            }
        }
        let skillPrompt = skill.map { "\nUser-selected skill \($0.name):\n\($0.instructions)" } ?? ""
        var connections: [UUID: AIMCPClient.Connection] = [:]
        defer { for connection in connections.values { connection.close() } }
        var requestedImage = false
        var history: [String] = []
        var toolResult = ""
        for step in 1...20 {
            try check(session)
            status = L("正在执行第 ","Running step ") + String(step) + "…"
            let width = model.videoWidth, height = model.videoHeight
            let nodes = await Task.detached {
                (try? AIControlHierarchy.parse(session.readControlHierarchy())) ?? []
            }.value
            try check(session)
            let renderer = model.renderer
            var jpeg: Data?
            if imageAllowed && (requestedImage || nodes.isEmpty) {
                jpeg = await Task.detached { renderer.latestJPEG() }.value
                if width != model.videoWidth || height != model.videoHeight { continue }
            }
            try check(session)
            let prefix = "Task: \(task)\(skillPrompt)\nAvailable actions:\n\(catalog)\nImages enabled: \(imageAllowed)\nRecent actions: \(history.suffix(5).joined(separator: ", "))\nLatest tool result: \(toolResult)\nUI nodes: "
            let screen = try AIObservationBudget.encode(nodes, prefix: prefix, system: AIControlMove.instructions,
                                                        model: modelOptions, sendsImage: jpeg != nil)
            let prompt = prefix + screen
            let reply = try await AIModelClient.send(provider: provider, model: choice.model,
                system: AIControlMove.instructions, text: prompt, jpeg: jpeg)
            let move = try AIControlMove.parse(reply)
            try check(session)
            guard width == model.videoWidth, height == model.videoHeight else { continue }
            requestedImage = false
            toolResult = ""
            if let tool = AIControlTool(rawValue: move.action.rawValue),
               !enabled.contains(tool) { throw AIControlFailure.toolDisabled }
            switch move.action {
            case .done:
                return move.text ?? L("任务已结束。","Task finished.")
            case .image:
                guard imageAllowed, jpeg == nil else { throw AIControlFailure.imageUnavailable }
                requestedImage = true
            case .tap:
                guard let node = nodes.first(where: { $0.id == move.node }) else { throw AIControlFailure.unreadable }
                try await Task.detached { try session.tapControlNode(x: node.x, y: node.y) }.value
            case .home:
                session.key(3)
            case .back:
                session.key(4)
            case .text:
                guard let text = move.text, text.utf8.count <= 8192 else { throw AIControlFailure.unreadable }
                try session.paste(text)
            case .point, .swipe:
                guard move.action == .swipe || jpeg != nil else { throw AIControlFailure.unreadable }
                try await gesture(move, width: width, height: height, session: session)
            case .key:
                guard let key = move.key else { throw AIControlFailure.unreadable }
                let stroke = try AIKeyStroke(key: key, modifiers: move.modifiers ?? [])
                session.key(stroke.code, meta: stroke.meta)
            case .rotate:
                guard let direction = move.direction, ["left", "right"].contains(direction) else { throw AIControlFailure.unreadable }
                model.rotate(right: direction == "right")
            case .display:
                guard let on = move.on else { throw AIControlFailure.unreadable }
                model.setRemoteScreen(on: on)
            case .power:
                model.pressRemotePowerKey()
            case .vibrate:
                guard let duration = move.durationMs else { throw AIControlFailure.unreadable }
                do { try await Task.detached { try session.vibrateForAI(milliseconds: duration) }.value }
                catch AIControlFailure.toolFailed { toolResult = "The remote Android vibrator could not be used." }
            case .mcp:
                guard let id = move.tool, let (server, tool) = tools[id],
                      let arguments = move.arguments, case .object = arguments else { throw AIControlFailure.toolDisabled }
                let encoded = try JSONEncoder().encode(arguments)
                guard encoded.count <= 4096, let json = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
                    throw AIControlFailure.unreadable
                }
                status = L("等待确认 MCP 调用","Waiting for MCP approval")
                let approved = await withCheckedContinuation { continuation in
                    approval = MCPApproval(message: server.name + " / " + tool.name + "\n\n" +
                        String(decoding: encoded, as: UTF8.self), reply: continuation)
                    showingApproval = true
                }
                try check(session)
                guard approved else { toolResult = "The user declined the MCP call."; break }
                do {
                    let connection: AIMCPClient.Connection
                    if let existing = connections[server.id] { connection = existing }
                    else {
                        connection = try await AIMCPClient.connect(server)
                        connections[server.id] = connection
                    }
                    guard try await connection.list().contains(tool) else { throw AIControlFailure.toolDisabled }
                    try check(session)
                    let output = try await connection.call("tools/call", ["name": tool.name, "arguments": json])
                    toolResult = try AIMCPClient.output(output)
                } catch {
                    try check(session)
                    toolResult = "The MCP operation failed. It may have executed; do not retry automatically."
                }
            }
            history.append(move.action.rawValue)
            if !requestedImage { try await Task.sleep(nanoseconds: 400_000_000) }
        }
        throw AIControlFailure.tooManySteps
    }

    @MainActor private func check(_ session: ScrcpySession) throws {
        try Task.checkCancellation()
        guard model.aiSession === session, access.unlocked else { throw AIControlFailure.disconnected }
    }

    @MainActor private func gesture(_ move: AIControlMove, width: Int, height: Int, session: ScrcpySession) async throws {
        func position(_ x: Int?, _ y: Int?) throws -> (Int, Int) {
            guard let x, let y, (0...1000).contains(x), (0...1000).contains(y) else { throw AIControlFailure.unreadable }
            return (x * (width - 1) / 1000, y * (height - 1) / 1000)
        }
        let start = try position(move.x, move.y)
        let end = move.action == .swipe ? try position(move.toX, move.toY) : start
        let pointer: UInt64 = 0x4000_0000_0000_0000
        var current = start
        func send(_ action: UInt8, pressure: Double) {
            session.send(Control.touch(action: action, pointer: pointer, x: current.0, y: current.1,
                                       width: width, height: height, pressure: pressure))
        }
        send(0, pressure: 1)
        defer { send(1, pressure: 0) }
        if move.action == .swipe {
            for fraction in 1...8 {
                try await Task.sleep(nanoseconds: 35_000_000)
                try check(session)
                current = (start.0 + (end.0 - start.0) * fraction / 8, start.1 + (end.1 - start.1) * fraction / 8)
                send(2, pressure: 1)
            }
        } else { try await Task.sleep(nanoseconds: 60_000_000) }
    }

    private func taskError(_ error: Error) -> String {
        switch error as? AIControlFailure {
        case .disconnected: return L("远控已断开，任务停止。","The remote session ended. Task stopped.")
        case .unreadable: return L("无法读取界面或模型动作。","Could not read the screen or the model’s action.")
        case .imageUnavailable: return L("界面信息不足，当前模型或连接无法提供图像。","More screen detail is needed, but image input is unavailable.")
        case .tooManySteps: return L("已达到单次任务的步数上限。","The task reached its step limit.")
        case .toolDisabled: return L("模型请求了未启用的工具。","The model requested a disabled tool.")
        case .toolFailed: return L("远端工具执行失败。","The Android tool failed.")
        case nil: return aiErrorMessage(error)
        }
    }
}
