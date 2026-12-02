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
    case .configuration: return L("请填写名称和至少一个模型。","Enter a name and at least one model.")
    case .credentials: return L("无法访问本机安全存储。","Could not access secure storage on this device.")
    case .response: return L("模型返回了无法读取的结果。","The model returned an unreadable response.")
    case .status(let code):
        return L("模型接口返回 HTTP ","The model API returned HTTP ") + String(code)
    case nil: return L("操作失败，请检查连接后重试。","The operation failed. Check the connection and try again.")
    }
}

struct AIModelMenu: View {
    @ObservedObject var store: AIProviderStore
    var disabled = false
    let onError: (Error) -> Void

    var body: some View {
        let configuration = store.configuration
        let title = configuration.selection.flatMap { choice in
            configuration.provider(for: choice).map { "\($0.name) / \(choice.model)" }
        } ?? L("未配置模型","No model configured")
        Menu {
            ForEach(configuration.providers) { provider in
                Section(provider.name) {
                    ForEach(provider.models, id: \.self) { model in
                        let choice = AIModelChoice(providerID: provider.id, model: model)
                        Button {
                            do { try store.select(choice) }
                            catch { onError(error) }
                        } label: {
                            if configuration.selection == choice { Label(model, systemImage: "checkmark") }
                            else { Text(model) }
                        }
                    }
                }
            }
        } label: {
            HStack {
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .padding(12)
            .background(Theme.field)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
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

    private var providerList: some View {
        SheetPanel(title: L("AI 提供商","AI providers"), subtitle: "", model: model) {
            VStack(alignment: .leading, spacing: 16) {
                if store.unableToLoad {
                    Text(L("无法读取本机保存的提供商。","Saved providers could not be loaded."))
                        .foregroundStyle(Color.red)
                }
                Text(L("控制任务使用的模型","Model for control tasks")).font(.subheadline.weight(.semibold))
                AIModelMenu(store: store, onError: { error = aiErrorMessage($0) })
                ForEach(store.configuration.providers) { provider in
                    Button { editor = provider } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(provider.name).font(.headline)
                                Text(provider.kind.title + " · " + provider.models.joined(separator: ", "))
                                    .font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                            }
                            Spacer()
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
                .buttonStyle(AppButton())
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
    @State private var models: String
    @State private var error: String?
    @State private var confirmDelete = false

    init(model: AppModel, store: AIProviderStore, provider: AIProvider, close: @escaping () -> Void) {
        self.model = model
        self.store = store
        self.close = close
        _draft = State(initialValue: provider)
        _models = State(initialValue: provider.models.joined(separator: "\n"))
    }

    private func field<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.subheadline.weight(.semibold))
            content().textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(Theme.field).clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    var body: some View {
        let existing = store.configuration.providers.contains(where: { $0.id == draft.id })
        SheetPanel(title: existing ? L("编辑提供商","Edit provider") : L("添加提供商","Add provider"),
                   subtitle: "", model: model) {
            VStack(alignment: .leading, spacing: 16) {
                field(L("名称","Name")) {
                    TextField("Provider", text: $draft.name).accessibilityIdentifier("aiProviderName")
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
                field(L("模型（每行一个）","Models, one per line")) {
                    TextEditor(text: $models).frame(minHeight: 78).scrollContentBackground(.hidden)
                        .accessibilityIdentifier("aiProviderModels")
                }
                Toggle(L("模型支持图像输入","Models accept images"), isOn: $draft.acceptsImages)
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

    private func save() {
        do {
            draft.models = models.split(whereSeparator: \.isNewline).map(String.init)
            try store.save(draft)
            close()
        } catch { self.error = aiErrorMessage(error) }
    }
}
