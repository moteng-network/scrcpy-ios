import SwiftUI
import ScrcpyCore

struct AIConversationPicker: View {
    @ObservedObject var model: AppModel
    let conversations: [AITrayConversation]
    let selected: UUID
    let select: (UUID) -> Void
    let create: () -> Void
    let delete: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation: AITrayConversation?

    var body: some View {
        SheetPanel(title:L("AI 会话","AI conversations"),subtitle:"",model:model) {
            VStack(spacing:10) {
                ForEach(conversations.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }) { thread in
                    HStack {
                        Button {
                            select(thread.id); dismiss()
                        } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(thread.title).lineLimit(1)
                                    if let date=thread.updatedAt {
                                        Text(date.formatted(date:.abbreviated,time:.shortened))
                                            .font(.caption2).foregroundStyle(Theme.muted)
                                    }
                                }
                                Spacer(minLength:4)
                                if selected==thread.id { Image(systemName:"checkmark") }
                            }
                        }.buttonStyle(AppButton()).accessibilityIdentifier("aiConversationRow")
                        Button(role:.destructive) { confirmation=thread } label: {
                            Image(systemName:"trash").frame(width:44,height:44)
                        }.buttonStyle(.plain).accessibilityLabel(L("删除 ","Delete ")+thread.title)
                            .accessibilityIdentifier("aiConversationDelete")
                    }
                }
            }
        } footer: {
            HStack {
                Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton())
                Button { create();dismiss() } label: {
                    Label(L("新建会话","New conversation"),systemImage:"plus")
                }.buttonStyle(AppButton(primary:true)).accessibilityIdentifier("aiConversationNew")
            }
        }
        .alert(item:$confirmation) { thread in
            Alert(title:Text(L("删除会话？","Delete conversation?")),message:Text(thread.title),
                  primaryButton:.destructive(Text(L("删除","Delete"))) { delete(thread.id) },
                  secondaryButton:.cancel())
        }
    }
}

struct AIStepLimitEditor: View {
    @ObservedObject var model: AppModel
    let title: String
    let defaultValue: Int
    let save: (Int?) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value: String
    @State private var error: String?

    init(model:AppModel,title:String,initial:Int?,defaultValue:Int,save:@escaping (Int?) throws -> Void) {
        self.model=model;self.title=title;self.defaultValue=defaultValue;self.save=save
        _value=State(initialValue:initial.map(String.init) ?? "")
    }

    var body: some View {
        SheetPanel(title:title,subtitle:L("范围 1–200 步，留空沿用默认值 \(defaultValue)。",
                                         "Enter 1–200 steps. Leave blank to use the default of \(defaultValue)."),model:model) {
            VStack(alignment:.leading,spacing:10) {
                TextField(String(defaultValue),text:$value).keyboardType(.numberPad)
                    .padding(12).background(Theme.field).accessibilityIdentifier("aiStepLimit")
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
        } footer: {
            HStack {
                Button(L("取消","Cancel")) { dismiss() }.buttonStyle(AppButton())
                Button(L("保存","Save")) {
                    let clean=value.trimmingCharacters(in:.whitespacesAndNewlines)
                    let number=AIControlSettings.validStepLimit(Int(clean))
                    guard clean.isEmpty || number != nil else {
                        error=L("请输入 1–200 之间的整数。","Enter a whole number from 1 to 200.");return
                    }
                    do { try save(number);dismiss() }
                    catch { self.error=aiErrorMessage(error) }
                }.buttonStyle(AppButton(primary:true)).accessibilityIdentifier("aiStepLimitSave")
            }
        }
    }
}

struct AIConversationDiagnostics: View {
    @ObservedObject var model: AppModel
    let entries: [AITrayHistory.Trace]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPanel(title:L("诊断明细","Diagnostics"),subtitle:L("仅保存在本机。最多保留最近 80 次请求。",
                                                              "Saved on this device. Up to 80 recent requests."),model:model) {
            VStack(alignment:.leading,spacing:12) {
                if entries.isEmpty {
                    Text(L("本会话暂无诊断记录。开启诊断后开始的任务会记录明细。",
                           "No diagnostics for this conversation. Enable diagnostics before starting a task."))
                        .foregroundStyle(Theme.muted)
                }
                ForEach(entries.reversed()) { entry in
                    DisclosureGroup {
                        let detail=[entry.time.formatted(date:.abbreviated,time:.standard),entry.model,
                                    entry.elapsed.formatted(.number.precision(.fractionLength(2)))+" s",
                                    entry.reason ?? "",entry.result ?? "",
                                    entry.image ? L("请求带投屏图像","Request included an image") : "",
                                    entry.system,entry.prompt,entry.reply]
                        Text(detail.joined(separator:"\n\n")).font(.caption.monospaced())
                            .frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                    } label: {
                        Text(L("第 \(entry.step) 步 · 请求 \(entry.attempt)","Step \(entry.step) · attempt \(entry.attempt)"))
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
        } footer: {
            Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary:true))
        }
    }
}

struct AIExecutionSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    @Environment(\.dismiss) private var dismiss
    @State private var showLimit=false
    @State private var error: String?

    var body: some View {
        SheetPanel(title:L("执行与诊断","Execution and diagnostics"),subtitle:"",model:model) {
            VStack(alignment:.leading,spacing:12) {
                let defaultLimit=store.configuration.control.effectiveStepLimit
                Button(L("全局步数上限 · \(defaultLimit)","Global step limit · \(defaultLimit)")) {
                    showLimit=true
                }.buttonStyle(AppButton()).accessibilityIdentifier("aiGlobalStepLimit")
                Toggle(L("记录诊断明细","Record diagnostics"),isOn:Binding(
                    get:{store.configuration.control.diagnosticsEnabled==true},
                    set:{ enabled in
                        do { try store.updateControl { $0.diagnosticsEnabled=enabled };error=nil }
                        catch { self.error=aiErrorMessage(error) }
                    })).accessibilityIdentifier("aiDiagnostics")
                Text(L("开启后保存任务的请求、界面文字和模型回复。保存内容可能含个人信息。",
                       "Records requests, on-screen text and model replies. Saved details may contain personal information."))
                    .font(.footnote).foregroundStyle(Theme.muted)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
        } footer: {
            Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary:true))
        }
        .sheet(isPresented:$showLimit) {
            AIStepLimitEditor(model:model,title:L("全局步数上限","Global step limit"),
                initial:store.configuration.control.stepLimit,defaultValue:AIControlSettings.defaultStepLimit) { value in
                    try store.updateControl { $0.stepLimit=value }
                }.presentationDetents([.medium])
        }
    }
}
