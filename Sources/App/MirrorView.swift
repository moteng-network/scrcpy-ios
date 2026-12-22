import SwiftUI

struct MirrorView: View {
    @ObservedObject var model: AppModel
    let showSettings: () -> Void, showText: () -> Void
    @Binding var ai: AITrayPresentation
    @State private var confirmDisconnect = false
    @State private var aiShortcutRect = CGRect.zero
    @State private var windowLandscape: Bool?
    private func icon(_ symbol: String, name: String, id: String, width: CGFloat = 42, action: @escaping () -> Void) -> some View {
        Button(action:action) { Image(systemName:symbol).font(.system(size:19,weight:.medium)).frame(width:width,height:42).foregroundStyle(id == "keyboard" && model.keyboardVisible ? Theme.accent : .white).background(Theme.card).clipShape(RoundedRectangle(cornerRadius:10)) }.accessibilityLabel(name).accessibilityIdentifier(id)
    }
    private func back(_ width: CGFloat) -> some View { icon("chevron.left",name:L("返回","Back"),id:"navBack",width:width) { model.key(4) } }
    private func home(_ width: CGFloat) -> some View { icon("house",name:"Home",id:"navHome",width:width) { model.key(3) } }
    private func recent(_ width: CGFloat) -> some View { icon("square.on.square",name:L("最近任务","Recents"),id:"navRecent",width:width) { model.key(187) } }
    private func keyboard(_ width: CGFloat) -> some View { icon("keyboard",name:L("虚拟键盘","Virtual keyboard"),id:"keyboard",width:width) { model.toggleKeyboard() }.disabled(model.profile.viewOnly) }
    private func ai(_ width: CGFloat) -> some View { icon("sparkles",name:L("AI 控制","AI control"),id:"mirrorAIControl",width:width) { ai = ai == .expanded ? .collapsed : .expanded } .disabled(model.aiSession == nil)
            .onGeometryChange(for:CGRect.self,of:{ $0.frame(in:.global) }) { aiShortcutRect=$0 }
    }
    private func settings(_ width: CGFloat) -> some View { icon("gearshape",name:L("远控设置","Remote settings"),id:"runtimeSettings",width:width,action:showSettings) }
    private var status: some View {
        Text((model.ready ? "● " : "") + model.status + (model.deviceName.isEmpty ? "" : "\n"+model.deviceName))
            .font(.system(size:10)).foregroundStyle(model.ready ? Theme.accent : Theme.muted).multilineTextAlignment(.center).lineLimit(5).minimumScaleFactor(0.6)
            .accessibilityIdentifier("connectionState").accessibilityValue(model.ready ? "ready" : "connecting")
    }
    private var canvas: some View {
        RemoteCanvas(model:model).clipped().overlay {
            if !model.ready { VStack(spacing:10) { ProgressView().tint(Theme.accent); Text(L("正在连接，请在远端允许调试","Connecting · allow debugging on Android")).font(.system(size:11)).foregroundStyle(Theme.muted).multilineTextAlignment(.center) }.padding() }
        }.overlay {
            FloatingTray(model: model, showText: showText, showDisconnect: { confirmDisconnect = true })
        }.overlay {
            if model.aiEnabled && ai != .closed && !model.pipActive {
                AIControlTray(model:model,store:model.aiProviders,
                              conversationProfile:model.profile.id,shortcutRect:aiShortcutRect,presentation:$ai)
            }
        }
    }
    var body: some View {
        GeometryReader { geometry in
            let landscape = windowLandscape ?? (geometry.size.width > geometry.size.height)
            VStack(spacing:0) {
                if model.notice != nil { NoticeBanner(model:model).padding(.horizontal,10).padding(.bottom,6) }
                if landscape {
                    HStack(spacing:6) {
                        status.frame(width:44).padding(.vertical,22)
                        canvas.frame(maxWidth:.infinity,maxHeight:.infinity)
                        if model.keyboardVisible && !model.profile.viewOnly { VirtualKeyboard(model:model,showText:showText,compact:true).frame(width:min(380,geometry.size.width*0.45)) }
                        VStack(spacing:7) { Spacer(minLength:0); if model.profile.showNavigation { back(42); home(42); recent(42) }; keyboard(42); if model.aiEnabled { ai(42) }; settings(42); Spacer(minLength:0) }.padding(.vertical,8)
                    }.padding(.horizontal,5)
                } else {
                    canvas.frame(maxWidth:.infinity,maxHeight:.infinity)
                    if model.keyboardVisible && !model.profile.viewOnly { VirtualKeyboard(model:model,showText:showText).padding(.horizontal,4).padding(.top,4) }
                    let width = min(42, max(26, (geometry.size.width - 80) / (model.aiEnabled ? 6 : 5)))
                    HStack(spacing:6) {
                        status.frame(minWidth:0,maxWidth:.infinity)
                        if model.profile.showNavigation { HStack(spacing:4) { back(width); home(width); recent(width) } }
                        Spacer(minLength:0)
                        HStack(spacing:4) { keyboard(width); if model.aiEnabled { ai(width) }; settings(width) }
                    }.frame(height:50).padding(.horizontal,6).padding(.top,3)
                }
            }
            .padding(.top,landscape ? 0 : max(0,24-geometry.safeAreaInsets.top))
            .onAppear { model.orientation(landscape) }
            .onChange(of:landscape) { model.orientation($0) }
        }
        .background {
            // The keyboard can make the remaining portrait area wider than tall.
            // Keep the same canvas and its presented sheets while typing.
            Color.black
                .onGeometryChange(for:Bool.self,of:{ $0.size.width > $0.size.height }) { windowLandscape=$0 }
                .ignoresSafeArea(.keyboard)
        }
            .overlay {
                if confirmDisconnect {
                    ConfirmCard(title: L("断开连接？", "Disconnect?"),
                                message: L("确认结束当前远控会话。", "End this remote-control session?"),
                                actionTitle: L("确认断开", "Disconnect"),
                                cancel: { confirmDisconnect = false },
                                action: { confirmDisconnect = false; model.disconnect() })
                }
            }
    }
}
