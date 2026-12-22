import SwiftUI

private struct LanguageRow: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack { Text(L("界面语言","Interface language")); Spacer(); Menu {
            Button(L("跟随系统","Follow system")) { model.language="system" }; Button("简体中文") { model.language="zh" }; Button("English") { model.language="en" }
        } label: { HStack { Text(model.language == "system" ? L("跟随系统","Follow system") : model.language == "zh" ? "简体中文" : "English"); Image(systemName:"chevron.down").font(.system(size:10)) }.font(.system(size:13,weight:.semibold)).padding(12).background(Color.white.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius:12)) }.accessibilityIdentifier("languagePicker") }
    }
}
struct ApplicationSettings: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var aiSettings = false
    @State private var showingAbout = false
    var body: some View {
        SheetPanel(title:L("设置","Settings"),subtitle:"",model:model) {
            VStack(alignment:.leading,spacing:16) {
                deviceName
                LanguageRow(model:model)
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L("AI 控制（实验性）","AI control (experimental)"), isOn: $model.aiEnabled)
                        .accessibilityIdentifier("aiEnabled")
                    Text(L("App 不额外收费，需自备模型 API 密钥，提供商可能收费。执行任务时，指令和远端界面内容会发送给所选提供商。AI 会操作设备，可能出错。",
                           "No extra app charge. Bring your own API key. Your provider may charge for usage and receives your instructions and remote screen content during tasks. AI can operate the device and make mistakes."))
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    if model.aiEnabled {
                        Button { aiSettings = true } label: {
                            Label(L("AI 控制设置","AI control settings"), systemImage: "cpu")
                        }.buttonStyle(AppButton()).accessibilityIdentifier("aiProviders")
                    }
                }
                Button { showingAbout = true } label: {
                    Label(L("关于","About"), systemImage: "info.circle")
                }.buttonStyle(AppButton()).accessibilityIdentifier("appAbout")
            }
        } footer: { Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary:true)).accessibilityIdentifier("settingsDone") }
        .sheet(isPresented: $aiSettings) {
            AIControlSettingsView(model: model, store: model.aiProviders).presentationDetents([.large])
        }
        .sheet(isPresented: $showingAbout) { AboutSettings(model: model).presentationDetents([.large]) }
    }
    private var deviceName: some View {
        VStack(alignment:.leading,spacing:8) {
            Text(L("本机名称","This device’s name")).font(.system(size:13,weight:.semibold))
            TextField(L("用于 Android 已配对设备列表","Shown in Android’s paired devices"),text:$model.localName).textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:12)).accessibilityIdentifier("localDeviceName")
            Text(L("Android 将显示为：","Shown on Android as: ")+model.advertisedLocalName).font(.system(size:11)).foregroundStyle(Theme.muted)
        }
    }
}

private struct AboutSettings: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return L("版本 ","Version ") + version + " (" + build + ")"
    }
    var body: some View {
        SheetPanel(title:L("关于","About"),subtitle:"",model:model) {
            details
        } footer: {
            Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary:true)).accessibilityIdentifier("aboutDone")
        }
    }

    private var details: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) { Image("AppMark").resizable().frame(width:48,height:48).clipShape(RoundedRectangle(cornerRadius:12)); VStack(alignment:.leading,spacing:5) { Text(L("远控 · scrcpy","Remote · scrcpy")).font(.system(size:20,weight:.bold)); Text(L("用 iPhone 或 iPad 控制 Android。","Control Android from iPhone or iPad.")).font(.system(size:12)).foregroundStyle(Theme.muted) } }
            Text(versionText).font(.system(size:13)).accessibilityIdentifier("appVersion")
            Text(L("开源许可 · GPL-3.0","License · GPL-3.0")).font(.system(size:12)).foregroundStyle(Theme.muted)
            Link(destination:URL(string:"https://scrcpy.oh-my-term.cn/")!) { VStack(alignment:.leading,spacing:5) { Label(L("项目主页","Project website"),systemImage:"globe").font(.system(size:14,weight:.semibold)); Text("scrcpy.oh-my-term.cn").font(.system(size:11)).foregroundStyle(Theme.muted) }.frame(maxWidth:.infinity,alignment:.leading).padding(14).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:14)) }.accessibilityIdentifier("projectHomepage")
            Link(destination:URL(string:"https://github.com/moteng-network/scrcpy-ios")!) { VStack(alignment:.leading,spacing:5) { Label(L("代码仓库","Code repository"),systemImage:"arrow.up.right").font(.system(size:14,weight:.semibold)); Text("github.com/moteng-network/scrcpy-ios").font(.system(size:11)).foregroundStyle(Theme.muted) }.frame(maxWidth:.infinity,alignment:.leading).padding(14).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:14)) }.accessibilityIdentifier("repository")
            Link(destination:URL(string:"https://scrcpy.oh-my-term.cn/privacy.html")!) { Label(L("隐私政策","Privacy policy"),systemImage:"hand.raised").font(.system(size:14,weight:.semibold)).frame(maxWidth:.infinity,alignment:.leading).padding(14).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:14)) }.accessibilityIdentifier("privacyPolicy")
        }
    }

}
struct RuntimeSettings: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    var showAI: () -> Void = {}
    var body: some View {
        SheetPanel(title:L("远控设置","Remote settings"),subtitle:L("修改立即生效，并记住当前连接配置。","Changes take effect immediately and are remembered for this profile."),model:model) {
            SettingsColumns {
                VStack(alignment:.leading,spacing:20) {
                    HStack { Button { model.rotate(right:false) } label: { Label(L("向左旋转","Rotate left"),systemImage:"rotate.left") }.accessibilityIdentifier("rotateLeft"); Button { model.rotate(right:true) } label: { Label(L("向右旋转","Rotate right"),systemImage:"rotate.right") }.accessibilityIdentifier("rotateRight") }.buttonStyle(AppButton()).disabled(model.profile.viewOnly)
                    Toggle(L("展示虚拟按键","Show navigation keys"),isOn:model.option(\.showNavigation)).accessibilityIdentifier("opt.navigation")
                    Toggle(L("边缘导航手势","Edge navigation gestures"),isOn:model.option(\.edgeGestures)).accessibilityIdentifier("opt.edgeGestures")
                    Toggle(L("充电时保持远端唤醒","Keep remote awake while charging"),isOn:model.option(\.stayAwake)).accessibilityIdentifier("opt.awake")
                    Toggle(L("同步远端屏幕方向","Sync remote orientation"),isOn:model.option(\.syncRotation)).disabled(model.profile.viewOnly).accessibilityIdentifier("opt.rotation")
                    if model.aiEnabled {
                        Button(action:showAI, label: { Label(L("AI 控制","AI control"),systemImage:"cpu") })
                            .buttonStyle(AppButton()).disabled(!model.ready || model.profile.viewOnly)
                            .accessibilityIdentifier("aiControl")
                    }
                }
            } trailing: {
                VStack(alignment:.leading,spacing:20) {
                    Toggle(L("播放远端声音","Play remote audio"),isOn:model.option(\.forwardAudio)).accessibilityIdentifier("opt.audio")
                    Toggle(L("转发本机麦克风","Forward local microphone"),isOn:model.option(\.forwardMic)).disabled(model.profile.viewOnly).accessibilityIdentifier("opt.microphone")
                    Toggle(L("展示完整键盘","Show full keyboard"),isOn:Binding(get:{model.keyboardVisible},set:{_ in model.toggleKeyboard()})).disabled(model.profile.viewOnly).accessibilityIdentifier("opt.keyboard")
                    Text(L("关闭方向同步或保持唤醒会恢复远端原设置；仅观看不发送控制、麦克风与方向变更。","Turning off orientation sync or keep-awake restores the original settings. View-only does not send input, microphone or rotation changes.")).font(.system(size:11)).foregroundStyle(Theme.muted)
                    LanguageRow(model:model)
                }
            }
        } footer: {
                    HStack { Button(L("断开连接","Disconnect")) { confirm=true }.buttonStyle(AppButton(danger:true)).accessibilityIdentifier("disconnect"); Button(L("完成","Done")) { dismiss() }.buttonStyle(AppButton(primary:true)).accessibilityIdentifier("runtimeDone") }
        }
        .overlay { if confirm { ConfirmCard(title:L("断开连接？","Disconnect?"),message:L("确认结束当前远控会话。","End this remote-control session?"),actionTitle:L("确认断开","Disconnect"),cancel:{confirm=false},action:{dismiss();model.disconnect()}) } }
    }
}
struct TextEditorSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @FocusState private var focused: Bool
    var body: some View {
        SheetPanel(title:L("输入文字","Enter text"),subtitle:L("使用远端剪贴板粘贴，单次最多 64 KiB。","Pastes through the remote clipboard, up to 64 KiB."),model:model) {
            TextEditor(text:$value).font(.system(size:17)).frame(minHeight:120).padding(10).scrollContentBackground(.hidden).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:13)).focused($focused).accessibilityIdentifier("textEditor")
        } footer: { HStack { Button(L("取消","Cancel")) { dismiss() }.buttonStyle(AppButton()); Button(L("发送","Send")) {
            guard value.utf8.count <= 65536 else { model.notice=L("单次文字不能超过 64 KiB","Text cannot exceed 64 KiB");return }; model.text(value); dismiss()
        }.buttonStyle(AppButton(primary:true)).accessibilityIdentifier("sendText") } }
        .onAppear { focused=true }
    }
}
