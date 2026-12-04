import SwiftUI
import UniformTypeIdentifiers
import ScrcpyCore

extension AIControlTool {
    var title: String {
        switch self {
        case .tap: return L("点击控件","Tap UI element")
        case .point: return L("按坐标点击","Tap by coordinates")
        case .swipe: return L("滑动","Swipe")
        case .back: return L("返回","Back")
        case .home: return L("Android 主页","Android Home")
        case .text: return L("输入文字","Type text")
        case .image: return L("读取投屏帧","Read video frame")
        case .key: return L("按键与组合键（含 Menu）","Keys and shortcuts (including Menu)")
        case .rotate: return L("向左 / 向右旋转","Rotate left / right")
        case .vibrate: return L("远端震动","Vibrate Android")
        case .display: return L("远端息屏 / 亮屏","Turn Android display off / on")
        case .searchWeb: return L("网页搜索（百度 / Google / Bing）","Web search (Baidu / Google / Bing)")
        case .openSettings: return L("打开 Android 设置","Open Android Settings")
        case .power: return L("短按远端电源键","Press Android power button")
        case .currentTime: return L("日期时间","Date and time")
        case .location: return L("所在城市","City")
        case .calculate: return L("十进制计算器","Decimal calculator")
        case .listFiles: return L("列出文件","List files")
        case .readFile: return L("读取文件","Read files")
        case .writeFile: return L("写入文件","Write files")
        }
    }
}

private extension AIControlTool.Group {
    var title: String {
        switch self {
        case .interface: return L("界面操作","Interface controls")
        case .device: return L("设备控制","Device controls")
        case .environment: return L("环境与计算","Environment and calculation")
        case .workspace: return L("本地工作区","Local workspace")
        }
    }
}

struct AIControlSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page?
    @State private var error: String?
    private enum Page: String, Identifiable {
        case providers, tools, execution, skills, mcp
        var id: Self { self }
    }

    var body: some View {
        SheetPanel(title: L("AI 控制","AI control"), subtitle: "", model: model) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("默认模型","Default model")).font(.subheadline.weight(.semibold))
                AIModelMenu(store: store, onError: { error = aiErrorMessage($0) })
                entry(L("提供商与模型","Providers and models"), "cpu", .providers, "aiProviderModelsEntry")
                entry(L("内置工具","Built-in tools"), "wrench.and.screwdriver", .tools, "aiToolSettings")
                entry(L("执行与诊断","Execution and diagnostics"),"gauge.with.dots.needle.67percent",.execution,"aiExecutionSettings")
                entry("Skills", "doc.text", .skills, "aiSkillSettings")
                entry("MCP", "point.3.connected.trianglepath.dotted", .mcp, "aiMcpSettings")
                if store.unableToLoad { Text(L("无法读取本机 AI 配置。","Could not read saved AI settings.")).foregroundStyle(Color.red) }
                if let error { Text(error).foregroundStyle(Color.red) }
            }
        } footer: {
            Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary: true))
        }
        .sheet(item: $page) { page in
            Group {
                switch page {
                case .providers: AIProviderSettings(model: model, store: store)
                case .tools: AIToolSettingsView(model: model, store: store)
                case .execution: AIExecutionSettingsView(model:model,store:store)
                case .skills: AISkillSettingsView(model: model, store: store)
                case .mcp: AIMCPSettingsView(model: model, store: store)
                }
            }.presentationDetents([.large])
        }
    }

    private func entry(_ title: String, _ icon: String, _ page: Page, _ identifier: String) -> some View {
        Button { self.page = page } label: { Label(title, systemImage: icon) }
            .buttonStyle(AppButton()).accessibilityIdentifier(identifier)
    }
}

private struct AIToolSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var city = ""

    var body: some View {
        SheetPanel(title: L("内置工具","Built-in tools"), subtitle: "", model: model) {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("启用的工具可在 AI 任务中执行。发送投屏帧还需模型开启图像输入。",
                       "AI tasks can run enabled tools. Sending video frames also requires image input for the selected model."))
                    .foregroundStyle(Theme.muted).font(.footnote)
                ForEach(AIControlTool.Group.allCases,id:\.self) { group in
                    VStack(alignment:.leading,spacing:12) {
                        Text(group.title).font(.headline).foregroundStyle(Theme.accent)
                        ForEach(AIControlTool.allCases.filter { $0.group == group }) { tool in
                            Toggle(tool.title, isOn: Binding(get: { store.configuration.control.allows(tool) }, set: { value in
                                do { try store.updateControl { $0.tools[tool.rawValue] = value }; error = nil }
                                catch { self.error = aiErrorMessage(error) }
                            })).accessibilityIdentifier("aiTool." + tool.rawValue)
                        }
                        if group == .environment {
                            Text(L("可以手填城市，也可以在 AI 任务需要时授权读取大致位置。模型只会收到城市名。","Set a city here, or allow approximate location when an AI task needs one. Only the city goes to the selected model."))
                                .font(.footnote).foregroundStyle(Theme.muted)
                            TextField(L("例如：杭州","For example, Hangzhou"),text:$city)
                                .padding(10).background(Theme.field).accessibilityIdentifier("aiEnvironmentCity")
                            Button(L("保存城市","Save city"),action:saveCity).buttonStyle(AppButton())
                        }
                        if group == .workspace {
                            Text(L("每个连接最多 32 份文件，每份最多 4 KB。模型读取的文件内容会发给所选提供商。",
                                   "Each connection can store up to 32 files of 4 KB each. File contents read by the model go to the selected provider."))
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(Color.red) }
            }
        } footer: {
            Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary: true))
        }
        .onAppear { city=store.configuration.control.city ?? "" }
    }

    private func saveCity() {
        let value=city.trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.count<=80 && !value.contains(where:\.isNewline) else {
            error=L("城市名称最多 80 个字符。","Use a city name of up to 80 characters.")
            return
        }
        do { try store.updateControl { $0.city=value.isEmpty ? nil : value };error=nil }
        catch { self.error=aiErrorMessage(error) }
    }
}

private struct AISkillSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AISkill?
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        SheetPanel(title: draft == nil ? "Skills" : L("编辑 Skill","Edit skill"), subtitle: "", model: model) {
            VStack(alignment: .leading, spacing: 14) {
                if let _ = draft {
                    TextField(L("名称","Name"), text: binding(\.name)).padding(12).background(Theme.field)
                    Text(L("步骤与说明","Instructions")).font(.subheadline)
                    TextEditor(text: binding(\.instructions)).frame(minHeight: 180).scrollContentBackground(.hidden)
                        .padding(10).background(Theme.field)
                    Toggle(L("启用","Enabled"), isOn: binding(\.enabled))
                    if store.configuration.control.skills.contains(where: { $0.id == draft?.id }) {
                        Button(L("删除 Skill","Delete skill"), role: .destructive) {
                            let id = draft?.id
                            change { $0.skills.removeAll { $0.id == id } }
                        }.buttonStyle(AppButton(danger: true))
                    }
                } else {
                    Text(L("启动任务时可选取已启用的 Skill。它只提供步骤，工具权限在设置里管理。",
                           "Choose an enabled skill when starting a task. Skills provide instructions and use the tools allowed in settings."))
                        .foregroundStyle(Theme.muted).font(.footnote)
                    ForEach(store.configuration.control.skills) { skill in
                        Button { draft = skill } label: { Text(skill.name + (skill.enabled ? "" : L("（已停用）"," (disabled)"))) }
                            .buttonStyle(AppButton())
                    }
                    Button(L("新建 Skill","New skill")) { draft = AISkill() }.buttonStyle(AppButton())
                    Button(L("导入 SKILL.md","Import SKILL.md")) { importing = true }.buttonStyle(AppButton())
                }
                if let error { Text(error).foregroundStyle(Color.red) }
            }
        } footer: {
            if let draft {
                HStack {
                    Button(L("取消","Cancel")) { self.draft = nil; error = nil }.buttonStyle(AppButton())
                    Button(L("保存","Save")) { save(draft) }.buttonStyle(AppButton(primary: true))
                }
            } else { Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary: true)) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .data]) { result in
            do {
                let url = try result.get()
                let allowed = url.startAccessingSecurityScopedResource()
                defer { if allowed { url.stopAccessingSecurityScopedResource() } }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let data = try file.read(upToCount: 16_385) ?? Data()
                guard data.count <= 16_384, let text = String(data: data, encoding: .utf8) else { throw AIProviderError.configuration }
                var skill = AISkill()
                let lines = text.components(separatedBy: .newlines)
                if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
                    skill.name = lines[1..<end].first { $0.hasPrefix("name:") }.map {
                        String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    } ?? url.deletingPathExtension().lastPathComponent
                    skill.instructions = lines.dropFirst(end + 1).joined(separator: "\n")
                } else {
                    skill.name = url.deletingPathExtension().lastPathComponent
                    skill.instructions = text
                }
                draft = try skill.validated()
                error = nil
            } catch { self.error = L("无法导入，文件必须是 16 KB 以内的 UTF-8 Markdown。","Import a UTF-8 Markdown file up to 16 KB.") }
        }
    }

    private func binding<Value>(_ path: WritableKeyPath<AISkill, Value>) -> Binding<Value> {
        Binding(get: { (draft ?? AISkill())[keyPath: path] }, set: { draft?[keyPath: path] = $0 })
    }

    private func save(_ value: AISkill) {
        do {
            let value = try value.validated()
            change {
                if let index = $0.skills.firstIndex(where: { $0.id == value.id }) { $0.skills[index] = value }
                else { $0.skills.append(value) }
            }
        } catch { self.error = L("请输入名称和步骤，步骤上限 16 KB。","Enter a name and instructions up to 16 KB.") }
    }

    private func change(_ update: (inout AIControlSettings) -> Void) {
        do { try store.updateControl(update); draft = nil; error = nil }
        catch { self.error = aiErrorMessage(error) }
    }
}

private struct AIMCPSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AIMCPServer?
    @State private var checking: Task<Void, Never>?
    @State private var status = ""

    var body: some View {
        SheetPanel(title: draft == nil ? "MCP" : L("MCP 服务器","MCP server"), subtitle: "", model: model) {
            VStack(alignment: .leading, spacing: 14) {
                if let draft {
                    TextField(L("名称","Name"), text: binding(\.name)).padding(12).background(Theme.field)
                    TextField("https://mcp.example/mcp", text: connectionBinding(\.address)).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background(Theme.field)
                    SecureField(L("Bearer Token（可选）","Bearer token (optional)"), text: connectionBinding(\.token))
                        .padding(12).background(Theme.field).textInputAutocapitalization(.never)
                    Toggle(L("启用服务器","Enable server"), isOn: binding(\.enabled))
                    Button(L("测试连接并读取工具","Test connection and list tools")) { discover(draft) }
                        .buttonStyle(AppButton()).disabled(checking != nil)
                    if checking != nil { ProgressView() }
                    ForEach(draft.tools) { tool in
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle(tool.name, isOn: Binding(get: { self.draft?.allowed.contains(tool.name) == true }, set: { on in
                                if on { self.draft?.allowed.insert(tool.name) }
                                else { self.draft?.allowed.remove(tool.name) }
                            }))
                            if !tool.description.isEmpty { Text(tool.description).font(.caption).foregroundStyle(Theme.muted) }
                        }
                    }
                    if store.configuration.control.servers.contains(where: { $0.id == draft.id }) {
                        Button(L("删除服务器","Delete server"), role: .destructive) {
                            change { $0.servers.removeAll { $0.id == draft.id } }
                        }.buttonStyle(AppButton(danger: true))
                    }
                } else {
                    Text(L("添加 HTTPS MCP 服务器并授权具体工具。运行任务时，每次调用前会展示参数供你确认。",
                           "Add an HTTPS MCP server and allow specific tools. Review the arguments before each call during a task."))
                        .foregroundStyle(Theme.muted).font(.footnote)
                    ForEach(store.configuration.control.servers) { server in
                        Button { draft = server; status = "" } label: { Text(server.name) }.buttonStyle(AppButton())
                    }
                    Button(L("添加服务器","Add server")) { draft = AIMCPServer() }.buttonStyle(AppButton())
                }
                if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(Theme.muted) }
            }
        } footer: {
            if let draft {
                HStack {
                    Button(L("取消","Cancel")) { checking?.cancel(); checking = nil; self.draft = nil; status = "" }.buttonStyle(AppButton())
                    Button(L("保存","Save")) { save(draft) }.buttonStyle(AppButton(primary: true)).disabled(checking != nil)
                }
            } else { Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary: true)) }
        }
        .onDisappear { checking?.cancel() }
    }

    private func binding<Value>(_ path: WritableKeyPath<AIMCPServer, Value>) -> Binding<Value> {
        Binding(get: { (draft ?? AIMCPServer())[keyPath: path] }, set: { draft?[keyPath: path] = $0 })
    }

    private func connectionBinding(_ path: WritableKeyPath<AIMCPServer, String>) -> Binding<String> {
        Binding(get: { (draft ?? AIMCPServer())[keyPath: path] }, set: { value in
            guard draft?[keyPath: path] != value else { return }
            draft?[keyPath: path] = value
            draft?.tools = []
            draft?.allowed = []
        })
    }

    private func discover(_ server: AIMCPServer) {
        guard checking == nil else { return }
        checking = Task {
            defer { checking = nil }
            do {
                let candidate = try server.validated()
                let connection = try await AIMCPClient.connect(candidate)
                defer { connection.close() }
                let tools = try await connection.list()
                try Task.checkCancellation()
                guard self.draft?.id == candidate.id, let current = self.draft,
                      (try? current.endpoint()) == (try? candidate.endpoint()), current.token.trimmingCharacters(in: .whitespacesAndNewlines) == candidate.token else { return }
                let before = Set(current.tools.filter { tools.contains($0) }.map(\.name))
                self.draft?.allowed.formIntersection(before)
                self.draft?.tools = tools
                status = "\(tools.count) " + L("项工具","tools found")
            } catch is CancellationError {} catch { status = aiErrorMessage(error) }
        }
    }

    private func save(_ value: AIMCPServer) {
        do {
            let value = try value.validated()
            change {
                if let index = $0.servers.firstIndex(where: { $0.id == value.id }) { $0.servers[index] = value }
                else { $0.servers.append(value) }
            }
        } catch { status = aiErrorMessage(error) }
    }

    private func change(_ update: (inout AIControlSettings) -> Void) {
        do { try store.updateControl(update); draft = nil; status = "" }
        catch { status = aiErrorMessage(error) }
    }
}
