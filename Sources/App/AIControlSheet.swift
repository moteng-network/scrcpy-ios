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
    @StateObject private var voice = AIVoiceInput()
    @AppStorage("ai.voice.language") private var voiceLanguage = Locale.preferredLanguages.first ?? "en-US"

    var body: some View {
        SheetPanel(title: L("AI 控制","AI control"), subtitle: "", model: model) {
            VStack(alignment: .leading, spacing: 14) {
                if access.unlocked {
                    AIModelMenu(store: store, disabled: running != nil, onError: { status = aiErrorMessage($0) })
                    if store.configuration.selection == nil {
                        Button(L("配置 AI 提供商","Configure AI providers")) { providers = true }
                            .buttonStyle(AppButton())
                    } else if let choice = store.configuration.selection,
                              let provider = store.configuration.provider(for: choice) {
                        let description = provider.acceptsImages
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
                    if let product = access.product {
                        Button(L("解锁 AI 控制","Unlock AI control") + " · " + product.displayPrice) {
                            performPurchase { try await access.purchase() }
                        }.buttonStyle(AppButton(primary: true)).disabled(purchasing)
                    }
                    Button(L("恢复购买","Restore purchases")) {
                        performPurchase { try await access.restore() }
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
                    Button(L("停止","Stop")) { running?.cancel() }.buttonStyle(AppButton(danger: true))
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
            AIProviderSettings(model: model, store: store).presentationDetents([.large])
        }
        .onDisappear { running?.cancel(); voice.cancel() }
        .onChange(of: scenePhase) { if $0 == .background { running?.cancel(); voice.cancel() } }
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

    @MainActor private func start() {
        guard running == nil, access.unlocked, let session = model.aiSession,
              let choice = store.configuration.selection, let provider = store.configuration.provider(for: choice) else { return }
        let task = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty, task.utf8.count <= 8192 else {
            status = L("任务文字最多 8 KB。","Task text must not exceed 8 KB.")
            return
        }
        status = L("读取远端界面…","Reading the Android screen…")
        running = Task {
            defer { running = nil }
            do { status = try await run(task, using: choice, provider: provider, session: session) }
            catch is CancellationError { status = L("任务已停止。","Task stopped.") }
            catch { status = taskError(error) }
        }
    }

    @MainActor private func run(_ task: String, using choice: AIModelChoice, provider: AIProvider, session: ScrcpySession) async throws -> String {
        var requestedImage = false
        var history: [String] = []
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
            if requestedImage || nodes.isEmpty {
                guard provider.acceptsImages else { throw AIControlFailure.imageUnavailable }
                jpeg = await Task.detached { renderer.latestJPEG() }.value
                guard jpeg != nil, width == model.videoWidth, height == model.videoHeight else {
                    throw AIControlFailure.imageUnavailable
                }
            }
            try check(session)
            let screen = String(decoding: try JSONEncoder().encode(nodes), as: UTF8.self)
            let prompt = "Task: \(task)\nImages enabled: \(provider.acceptsImages)\nRecent actions: \(history.suffix(5).joined(separator: ", "))\nUI nodes: \(screen)"
            let reply = try await AIModelClient.send(provider: provider, model: choice.model,
                system: AIControlMove.instructions, text: prompt, jpeg: jpeg)
            let move = try AIControlMove.parse(reply)
            try check(session)
            guard width == model.videoWidth, height == model.videoHeight else { continue }
            requestedImage = false
            switch move.action {
            case .done:
                return move.text ?? L("任务已结束。","Task finished.")
            case .image:
                guard provider.acceptsImages, jpeg == nil else { throw AIControlFailure.imageUnavailable }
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
        case nil: return aiErrorMessage(error)
        }
    }
}
