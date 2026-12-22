import SwiftUI
import ScrcpyCore

private extension AIProviderProtocol {
    var title: String {
        self == .openAI ? L("OpenAI 兼容","OpenAI compatible") : "Anthropic"
    }
}

func aiErrorMessage(_ error: Error) -> String {
    switch error as? AIProviderError {
    case .address: return L("请输入有效的 HTTPS 接口地址。","Enter a valid HTTPS API address.")
    case .configuration: return L("请填写名称并至少添加一个模型，模型名不能重复。","Enter a name and add at least one model with a unique ID.")
    case .model: return L("请填写模型 ID。输入上下文可填 2048 至 10000000，输出最多 10000000。","Enter a model ID. Input context accepts 2048–10000000 and output accepts 1–10000000.")
    case .context: return L("任务和工具定义超出模型的上下文设置。","The task and tool definitions exceed the configured model context.")
    case .credentials: return L("无法访问本机安全存储。","Could not access secure storage on this device.")
    case .response: return L("模型返回了无法读取的结果。","The model returned an unreadable response.")
    case .status(let code,_):
        return L("模型接口返回 HTTP ","The model API returned HTTP ") + String(code)
    case nil: return L("操作失败，请检查连接后重试。","The operation failed. Check the connection and try again.")
    }
}

struct AIModelMenu: View {
    @ObservedObject var store: AIProviderStore
    var disabled = false
    var compact = false
    let onError: (Error) -> Void

    var body: some View {
        let configuration = store.configuration
        let title = configuration.selection.flatMap { choice in
            configuration.provider(for: choice).map { "\($0.name) / \(choice.model)" }
        } ?? L("未配置模型","No model configured")
        Menu {
            ForEach(configuration.providers) { provider in
                Section(provider.name) {
                    ForEach(provider.models) { model in
                        let choice = AIModelChoice(providerID: provider.id, model: model.name)
                        Button {
                            do { try store.select(choice) }
                            catch { onError(error) }
                        } label: {
                            if configuration.selection == choice { Label(model.name, systemImage: "checkmark") }
                            else { Text(model.name) }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing:6) {
                Text(compact ? configuration.selection?.model ?? title : title)
                    .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
                if !compact { Spacer(minLength: 4) }
                Image(systemName:compact ? "chevron.down" : "chevron.up.chevron.down").font(.caption2.weight(.bold))
            }
            .padding(compact ? 0 : 12)
            .frame(maxWidth:.infinity,minHeight:compact ? 44 : 0,alignment:.leading)
            .contentShape(Rectangle())
            .background(compact ? Color.clear : Theme.field,in:RoundedRectangle(cornerRadius:12))
        }.accessibilityLabel(title)
        .disabled(disabled || configuration.choices.isEmpty)
        .accessibilityIdentifier("aiModelPicker")
    }
}

struct AIProviderSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    @Environment(\.dismiss) private var dismiss
    @State private var editor: AIProvider?
    @State private var error: String?

    var body: some View {
        if let editor {
            AIProviderEditor(model: model, store: store, provider: editor) { self.editor = nil }
        } else {
            providerList
        }
    }

    init(model: AppModel, store: AIProviderStore) {
        self.model = model
        self.store = store
        _editor = State(initialValue: store.configuration.providers.isEmpty && !store.unableToLoad ? AIProvider() : nil)
    }

    private var providerList: some View {
        SheetPanel(title: L("AI 提供商","AI providers"), subtitle: "", model: model, alignToBottom: false) {
            VStack(alignment: .leading, spacing: 16) {
                if store.unableToLoad {
                    Text(L("无法读取本机保存的提供商。","Saved providers could not be loaded."))
                        .foregroundStyle(Color.red)
                }
                if store.configuration.providers.isEmpty {
                    Text(L("支持 OpenAI 兼容接口和 Anthropic。添加第一个模型后会自动选中。",
                           "Use an OpenAI-compatible endpoint or Anthropic. Your first model is selected automatically."))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                } else {
                    Text(L("当前模型","Current model")).font(.subheadline.weight(.semibold))
                    AIModelMenu(store: store, onError: { error = aiErrorMessage($0) })
                }
                ForEach(store.configuration.providers) { provider in
                    Button { editor = provider } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(provider.name).font(.headline)
                                Text(provider.kind.title + " · " + provider.models.map(\.name).joined(separator: ", "))
                                    .font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                            }
                            Spacer()
                            if store.configuration.selection?.providerID == provider.id {
                                Image(systemName:"checkmark.circle.fill").foregroundStyle(Theme.accent)
                            }
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(AppButton())
                    .accessibilityIdentifier("aiProviderRow")
                }
                Button { editor = AIProvider() } label: {
                    Label(L("添加提供商","Add provider"), systemImage: "plus")
                }
                .buttonStyle(AppButton(primary:store.configuration.providers.isEmpty))
                .disabled(store.unableToLoad)
                .accessibilityIdentifier("aiProviderAdd")
                if let error { Text(error).font(.caption).foregroundStyle(Color.red) }
            }
        } footer: {
            Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary: true))
        }
    }
}

private struct AIProviderEditor: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    let close: () -> Void
    @State private var draft: AIProvider
    @State private var editModel: AIProviderModel?
    @State private var error: String?
    @State private var confirmDelete = false

    init(model: AppModel, store: AIProviderStore, provider: AIProvider, close: @escaping () -> Void) {
        self.model = model
        self.store = store
        self.close = close
        _draft = State(initialValue: provider)
    }

    private func field<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.subheadline.weight(.semibold))
            content().textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(Theme.field).clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    var body: some View {
        if let editModel {
            AIProviderModelEditor(app: model, provider: draft, initial: editModel, save: saveModel, close: { self.editModel = nil })
                .id(editModel.id)
        } else {
            providerForm
        }
    }

    private var providerForm: some View {
        let needsInput = draft.models.isEmpty || draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        let existing = store.configuration.providers.contains(where: { $0.id == draft.id })
        return SheetPanel(title: existing ? L("编辑提供商","Edit provider") : L("添加提供商","Add provider"),
                   subtitle: "", model: model, alignToBottom: false) {
            VStack(alignment: .leading, spacing: 16) {
                field(L("名称","Name")) {
                    TextField(L("例如：工作账号","e.g. Work account"), text: $draft.name).accessibilityIdentifier("aiProviderName")
                }
                Picker(L("接口协议","API protocol"), selection: $draft.kind) {
                    ForEach(AIProviderProtocol.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                    .onChange(of: draft.kind) { _ in
                        if AIProviderProtocol.allCases.contains(where: { $0.defaultURL == draft.baseURL }) { draft.baseURL = "" }
                    }
                field(L("接口地址","Base URL")) {
                    TextField(draft.kind.defaultURL, text: $draft.baseURL).keyboardType(.URL)
                        .accessibilityIdentifier("aiProviderURL")
                }
                field(L("API 密钥","API key")) {
                    SecureField(L("按提供商要求填写","Enter if required"), text: $draft.apiKey)
                        .accessibilityIdentifier("aiProviderKey")
                }
                Label(L("密钥保存在本机钥匙串","Key saved in this device’s Keychain"),systemImage:"lock")
                    .font(.caption).foregroundStyle(Theme.muted)
                Divider()
                Text(L("模型","Models")).font(.subheadline.weight(.semibold))
                ForEach(draft.models) { option in
                    Button { editModel = option } label: {
                        HStack {
                            Text(option.name).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                    }.buttonStyle(AppButton())
                }
                Button { editModel = AIProviderModel() } label: {
                    Label(L("添加模型","Add model"), systemImage: "plus")
                }.buttonStyle(AppButton(primary:draft.models.isEmpty)).accessibilityIdentifier("aiProviderAddModel")
                if let error { Text(error).font(.caption).foregroundStyle(Color.red) }
                if existing {
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label(L("删除提供商","Delete provider"), systemImage: "trash")
                    }.buttonStyle(AppButton(danger: true))
                }
            }
        } footer: {
            HStack {
                Button(L("取消","Cancel"), action: close).buttonStyle(AppButton())
                Button(L("保存","Save"), action: save).buttonStyle(AppButton(primary: true))
                    .disabled(needsInput).opacity(needsInput ? 0.45 : 1)
                    .accessibilityIdentifier("aiProviderSave")
            }
        }
        .confirmationDialog(L("删除该提供商？","Delete this provider?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("删除","Delete"), role: .destructive) {
                do { try store.delete(draft.id); close() }
                catch { self.error = aiErrorMessage(error) }
            }
        }
    }

    private func saveModel(_ value: AIProviderModel?) throws {
        if let value {
            guard !draft.models.contains(where: { $0.id != value.id && $0.name == value.name }) else { throw AIProviderError.configuration }
            if let index = draft.models.firstIndex(where: { $0.id == value.id }) { draft.models[index] = value }
            else { draft.models.append(value) }
        } else if let editModel {
            draft.models.removeAll { $0.id == editModel.id }
        }
        editModel = nil
    }

    private func save() {
        do {
            try store.save(draft)
            close()
        } catch { self.error = aiErrorMessage(error) }
    }
}


private struct AIProviderModelEditor: View {
    @ObservedObject var app: AppModel
    let provider: AIProvider
    @State var draft: AIProviderModel
    @State private var testing: Task<Void, Never>?
    @State private var testMessage: String?
    @State private var testSucceeded = false
    @State private var advanced = false
    @State private var contextSize: String
    @State private var outputLimit: String
    @State private var error: String?
    let save: (AIProviderModel?) throws -> Void
    let close: () -> Void
    let existing: Bool

    init(app: AppModel, provider: AIProvider, initial: AIProviderModel, save: @escaping (AIProviderModel?) throws -> Void, close: @escaping () -> Void) {
        self.app = app
        self.provider = provider
        _draft = State(initialValue: initial)
        _contextSize = State(initialValue: initial.contextSize.map(String.init) ?? "")
        _outputLimit = State(initialValue: initial.outputLimit.map(String.init) ?? "")
        self.save = save
        self.close = close
        existing = !initial.name.isEmpty
        _advanced = State(initialValue: initial.contextSize != nil || initial.outputLimit != nil || initial.reasoning != .standard)
    }

    var body: some View {
        let missingID = draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        SheetPanel(title: existing ? L("编辑模型","Edit model") : L("添加模型","Add model"), subtitle: "", model: app, alignToBottom: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("模型 ID","Model ID")).font(.subheadline.weight(.semibold))
                TextField(L("填写提供商给出的模型 ID","Enter the provider’s model ID"), text: $draft.name)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background(Theme.field,in:RoundedRectangle(cornerRadius:12))
                    .accessibilityIdentifier("aiModelName")
                Button {
                    testConnection()
                } label: {
                    Label(testing == nil ? L("测试连接","Test connection") : L("正在测试…","Testing…"),
                          systemImage: "network")
                }.buttonStyle(AppButton()).disabled(testing != nil || missingID)
                    .accessibilityIdentifier("aiModelTest")
                if let testMessage {
                    Text(testMessage).font(.footnote).foregroundStyle(testSucceeded ? Theme.accent : .red)
                        .accessibilityIdentifier("aiModelTestResult")
                }
                Toggle(L("支持图像输入","Accepts images"), isOn: $draft.acceptsImages).accessibilityIdentifier("aiModelImages")
                Text(L("允许任务在需要时把投屏截图发给模型。还需开启「读取投屏帧」工具。",
                       "Allow screenshots to be sent when needed. The Read video frame tool must also be enabled."))
                    .font(.caption).foregroundStyle(Theme.muted)
                DisclosureGroup(L("高级设置","Advanced settings"),isExpanded:$advanced) {
                    VStack(alignment:.leading,spacing:10) {
                        Picker(L("思考深度","Reasoning effort"), selection: $draft.reasoning) {
                            Text(L("由模型决定","Provider default")).tag(AIReasoningEffort.standard)
                            Text(L("低","Low")).tag(AIReasoningEffort.low)
                            Text(L("中","Medium")).tag(AIReasoningEffort.medium)
                            Text(L("高","High")).tag(AIReasoningEffort.high)
                        }.accessibilityIdentifier("aiModelReasoning")
                        Text(L("输入上下文（tokens）","Input context (tokens)")).font(.subheadline)
                        TextField(String(AIProviderModel.defaultContextSize), text: $contextSize).keyboardType(.numberPad).padding(12).background(Theme.field,in:RoundedRectangle(cornerRadius:12))
                            .accessibilityIdentifier("aiModelContext")
                        Text(L("输出上限（tokens）","Maximum output (tokens)")).font(.subheadline)
                        TextField(String(AIProviderModel.defaultOutputLimit), text: $outputLimit).keyboardType(.numberPad).padding(12).background(Theme.field,in:RoundedRectangle(cornerRadius:12))
                            .accessibilityIdentifier("aiModelOutputLimit")
                    }.padding(.top,8)
                }.padding(14).background(Theme.card,in:RoundedRectangle(cornerRadius:14))
                    .accessibilityIdentifier("aiModelAdvanced")
                if let error { Text(error).foregroundStyle(Color.red).font(.footnote) }
                if existing {
                    Button(L("删除模型","Delete model"), role: .destructive) { apply(nil) }.buttonStyle(AppButton(danger: true))
                }
            }
        } footer: {
            HStack {
                Button(L("取消","Cancel"), action: close).buttonStyle(AppButton())
                Button(L("保存","Save")) { apply(draft) }.buttonStyle(AppButton(primary: true)).disabled(missingID).opacity(missingID ? 0.45 : 1).accessibilityIdentifier("aiModelSave")
            }
        }
        .onChange(of:draft.name) { _ in testing?.cancel();testMessage=nil }
        .onDisappear { testing?.cancel() }
    }

    private func testConnection() {
        guard testing == nil else { return }
        var configuration = provider
        var model = AIProviderModel(name:draft.name)
        model.outputLimit = 256
        do {
            model = try model.validated()
            configuration.models = [model]
            testMessage = nil
            testing = Task {
                defer { testing=nil }
                do {
                    _ = try await AIModelClient.send(provider: configuration, model:model.name,
                        system:"This is an API connectivity check.", text:"Reply with OK.")
                    try Task.checkCancellation()
                    testSucceeded=true
                    testMessage=L("连接成功，模型已回复。","Connected. The model responded.")
                } catch {
                    if Task.isCancelled { return }
                    testSucceeded=false
                    testMessage=aiErrorMessage(error)
                }
            }
        } catch { testSucceeded=false;testMessage=aiErrorMessage(error) }
    }

    private func apply(_ value: AIProviderModel?) {
        do {
            guard var value else { try save(nil); return }
            let input = contextSize.trimmingCharacters(in: .whitespacesAndNewlines)
            let limit = outputLimit.trimmingCharacters(in: .whitespacesAndNewlines)
            value.contextSize = Int(input)
            value.outputLimit = Int(limit)
            guard (input.isEmpty || value.contextSize != nil), (limit.isEmpty || value.outputLimit != nil) else {
                throw AIProviderError.model
            }
            try save(value.validated())
        } catch { self.error = aiErrorMessage(error) }
    }
}
