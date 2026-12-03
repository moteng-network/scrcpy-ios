import SwiftUI
import ScrcpyCore

struct Theme {
    static let background = Color(red:0.051,green:0.078,blue:0.106)
    static let card = Color(red:0.09,green:0.137,blue:0.176)
    static let field = Color(red:0.055,green:0.098,blue:0.129)
    static let accent = Color(red:0.502,green:0.886,blue:0.765)
    static let muted = Color(red:0.588,green:0.667,blue:0.725)
}
struct AppButton: ButtonStyle {
    var primary = false, danger = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:15,weight:.semibold)).foregroundStyle(primary ? Theme.background : danger ? Color(red:1,green:0.7,blue:0.66) : Color.white)
            .frame(maxWidth:.infinity,minHeight:44).padding(.horizontal,10)
            .background(primary ? Theme.accent : danger ? Color(red:0.21,green:0.16,blue:0.19) : Color.white.opacity(0.065))
            .clipShape(RoundedRectangle(cornerRadius:13)).opacity(configuration.isPressed ? 0.72 : 1)
    }
}
struct AppCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { VStack(alignment:.leading,spacing:12,content:content).padding(16).frame(maxWidth:.infinity,alignment:.leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius:22)) }
}
struct SettingsColumns<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        ViewThatFits(in:.horizontal) {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:300),spacing:20,alignment:.bottomLeading)],alignment:.leading,spacing:20) {
                leading().frame(maxWidth:.infinity,alignment:.bottomLeading)
                trailing().frame(maxWidth:.infinity,alignment:.bottomLeading)
            }.frame(minWidth:300)
            VStack(alignment:.leading,spacing:20) { leading(); trailing() }
        }
    }
}
struct NoticeBanner: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let message = model.notice {
            HStack(alignment:.top,spacing:8) { Image(systemName:"info.circle"); Text(message).font(.system(size:12)); Spacer(minLength:0); Button { model.notice = nil } label: { Image(systemName:"xmark").padding(3) } }
                .foregroundStyle(Color(red:1,green:0.78,blue:0.71)).padding(12).background(Color(red:0.20,green:0.14,blue:0.16)).clipShape(RoundedRectangle(cornerRadius:12)).accessibilityIdentifier("notice")
        }
    }
}
struct FormField: View {
    let title: String
    @Binding var text: String
    var id: String
    var numeric = true
    var editing: ((Bool) -> Void)? = nil
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            Text(title).font(.system(size:12)).foregroundStyle(Theme.muted)
            TextField(title,text:$text,onEditingChanged:{ editing?($0) }).keyboardType(numeric ? .numberPad : .URL).textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(size:16,design:.rounded)).padding(12).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:12)).accessibilityIdentifier(id)
        }
    }
}
struct SheetPanel<Content: View, Footer: View>: View {
    let title: String, subtitle: String
    @ObservedObject var model: AppModel
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer
    var body: some View {
        VStack(spacing:0) {
            HStack(alignment:.top,spacing:16) {
                VStack(alignment:.leading,spacing:6) {
                    Text(title).font(.system(size:23,weight:.bold))
                    if !subtitle.isEmpty { Text(subtitle).font(.system(size:12)).foregroundStyle(Theme.muted) }
                }
                Spacer(minLength:0)
            }.padding(.horizontal,22).padding(.top,20).padding(.bottom,12)
                .frame(maxWidth:960,alignment:.leading).frame(maxWidth:.infinity)
            SettingsScroll(alignToBottom:true) {
                VStack(alignment:.leading,spacing:16) { NoticeBanner(model:model); content() }
                    .padding(22).frame(maxWidth:960,alignment:.leading).frame(maxWidth:.infinity)
            } footer: { footer().padding(.horizontal,22) }
        }
        .background(Theme.background.ignoresSafeArea()).foregroundStyle(.white).tint(Theme.accent)
        .preferredColorScheme(.dark).presentationDragIndicator(.visible)
    }
}
extension View {
    @ViewBuilder func transparentSheet() -> some View {
        if #available(iOS 16.4, *) { self.presentationBackground(.clear) } else { self }
    }
}
struct ConfirmCard: View {
    let title: String, message: String, actionTitle: String
    let cancel: () -> Void, action: () -> Void
    var body: some View {
        ZStack { Color.black.opacity(0.55).ignoresSafeArea(); VStack(alignment:.leading,spacing:16) {
            Text(title).font(.system(size:21,weight:.bold)); Text(message).font(.system(size:14)).foregroundStyle(Theme.muted)
            HStack { Button(L("取消","Cancel"),action:cancel).buttonStyle(AppButton()); Button(actionTitle,action:action).buttonStyle(AppButton(danger:true)).accessibilityIdentifier("confirmAction") }
        }.padding(22).background(Theme.card).clipShape(RoundedRectangle(cornerRadius:22)).padding(24).frame(maxWidth:440) }
    }
}

@main struct ScrcpyApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene { WindowGroup { RootView(model:model).preferredColorScheme(.dark).tint(Theme.accent).environment(\.locale,model.effectiveLocale).onChange(of:phase) { if $0 == .background { model.handleBackground() } else if $0 == .active { model.handleForeground() } } } }
}
struct RootView: View {
    @ObservedObject var model: AppModel
    @State private var proxyExpanded = false
    @State private var showLocalIPs = false
    @State private var localIPs: [LocalAddress] = []
    @State private var appSettings = false
    @State private var profiles = false
    @State private var save = false
    @State private var runtime = false
    @State private var ai = false
    @State private var text = false
    @State private var pairing = false
    var body: some View {
        Group {
            if model.active { MirrorView(model:model,showSettings:{runtime=true},showText:{text=true}, showAI:{ ai.toggle() })
                .overlay(alignment:.bottom) {
                    if ai && !model.pipActive {
                        GeometryReader { geometry in
                            let landscape = geometry.size.width > geometry.size.height
                            AIControlTray(model:model,store:model.aiProviders,access:model.aiControlAccess,conversationProfile:model.profile.id,
                                          compact:geometry.size.width < 550 || geometry.size.height < 550,
                                          historyHeight:min(240, geometry.size.height * 0.33), close:{ ai=false })
                                .frame(maxWidth:560).padding(.horizontal,8).padding(.bottom,landscape ? 12 : 56)
                                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
                        }
                    }
                } }
            else { form }
        }
        .background(Theme.background.ignoresSafeArea()).foregroundStyle(.white)
        .statusBar(hidden:model.active).persistentSystemOverlays(model.active ? .hidden : .automatic).defersSystemGestures(on:model.active ? .all : [])
        .fullScreenCover(isPresented:$appSettings) { ApplicationSettings(model:model) }
        .sheet(isPresented:$profiles) { ProfilePicker(model:model).presentationDetents([.medium,.large]) }
        .sheet(isPresented:$save) { SaveProfile(model:model).presentationDetents([.height(290),.medium]) }
        .fullScreenCover(isPresented:$runtime) { RuntimeSettings(model:model,showAI:{ runtime=false; ai=true }) }
        .sheet(isPresented:$pairing) { PairingView(model:model).presentationDetents([.large]) }
        .sheet(isPresented:$text) { TextEditorSheet(model:model).presentationDetents([.medium,.large]) }
        .onChange(of:model.active) { if !$0 { runtime=false; text=false; ai=false } }
        .onChange(of:model.profile.id) { _ in if !model.active && !model.profile.name.isEmpty { proxyExpanded=model.profile.proxy.enabled } }
        .onAppear { proxyExpanded=model.profile.proxy.enabled }
        .onChange(of:model.host) { _ in showLocalIPs=false }
    }
    private var form: some View {
        SettingsScroll(cueID:"formScrollHint") {
            VStack(spacing:14) {
                HStack(alignment:.center,spacing:8) {
                    Text(L("远程控制","Remote control")).font(.system(size:24,weight:.bold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text("SCRCPY / iOS").font(.system(size:9,weight:.medium)).foregroundStyle(Theme.accent).lineLimit(1)
                    Spacer(minLength:0)
                    Button { appSettings=true } label: { Image(systemName:"gearshape").font(.system(size:21)).frame(width:40,height:40).background(Theme.card).clipShape(RoundedRectangle(cornerRadius:11)) }.accessibilityIdentifier("appSettings")
                }
                NoticeBanner(model:model)
                SettingsColumns {
                    connectionCard
                } trailing: {
                    videoCard
                }
                Text(L("从远控画面边缘滑动：左右返回、底部 Home、顶部控制中心。iOS 版通过网络 ADB 连接。","Swipe inward at the remote picture edges: Back on either side, Home at the bottom, control center at the top. iOS connects over network ADB.")).font(.system(size:11)).foregroundStyle(Theme.muted).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,4)
            }.padding(.horizontal,16).padding(.top,12).padding(.bottom,18).frame(maxWidth:960)
                .frame(maxWidth:.infinity)
        } footer: {
            Button { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil); model.connect() } label: { HStack { Text(L("连接设备","Connect device")); Image(systemName:"arrow.right") }.font(.system(size:18,weight:.bold)) }.buttonStyle(AppButton(primary:true)).accessibilityIdentifier("connect")
            .frame(maxWidth:360).padding(.horizontal,24)
        }

    }
    private var connectionCard: some View {
        AppCard {
            Text(model.profile.name.isEmpty ? L("连接配置","Connection profile") : model.profile.name).font(.system(size:12)).foregroundStyle(Theme.muted)
            HStack(spacing:6) {
                Button { profiles=true } label: { Label(L("切换","Load"),systemImage:"chevron.down") }.buttonStyle(AppButton()).accessibilityIdentifier("profilePicker")
                Button { model.newProfile(); proxyExpanded=false; showLocalIPs=false } label: { Label(L("新建","New"),systemImage:"plus") }.buttonStyle(AppButton()).accessibilityIdentifier("newProfile")
                Button { save=true } label: { Label(L("保存","Save"),systemImage:"square.and.arrow.down") }.buttonStyle(AppButton()).accessibilityIdentifier("saveProfile")
            }
            // Keep the fit decision independent of typed host length, preserving the focused field.
            ViewThatFits(in:.horizontal) {
                HStack(alignment:.top,spacing:10) { hostField.frame(minWidth:130); portAndProxy }.frame(minWidth:285,idealWidth:285,maxWidth:.infinity)
                VStack(alignment:.leading,spacing:10) { hostField; portAndProxy }
            }
            if showLocalIPs { localIPList }
            if proxyExpanded { proxyFields }
            Button { pairing=true } label: { Label(L("无线调试配对","Pair wireless debugging"),systemImage:"qrcode").frame(maxWidth:.infinity) }.buttonStyle(AppButton()).accessibilityIdentifier("pairDevice")
            Text(L("首次连接，请在 Android 上允许调试。","Allow debugging on Android when connecting for the first time.")).font(.system(size:11)).foregroundStyle(Theme.muted)
        }
    }
    private var hostField: some View {
        FormField(title:L("设备 IP / 主机名","Device IP / hostname"),text:model.hostBinding(),id:"host",numeric:false,editing:{ focused in
            showLocalIPs=focused; if focused { localIPs=LocalAddress.all() }
        }).simultaneousGesture(TapGesture().onEnded { localIPs=LocalAddress.all(); showLocalIPs=true })
    }
    private var localIPList: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                ForEach(localIPs) { address in
                    Button { model.hostBinding().wrappedValue=address.address;showLocalIPs=false } label: {
                        VStack(alignment:.leading,spacing:3) { Text(address.address).font(.system(size:12)).lineLimit(2);Text(address.interface).font(.system(size:10)).foregroundStyle(Theme.muted) }.foregroundStyle(.white).padding(10).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("localIP."+address.id)
                }
            }
        }.frame(maxHeight:160).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:10)).accessibilityIdentifier("localAddresses")
    }
    private var portAndProxy: some View {
        HStack(alignment:.bottom,spacing:6) {
            FormField(title:L("ADB 端口","ADB port"),text:model.portBinding(),id:"port").frame(width:85)
            Button { proxyExpanded.toggle() } label: { Image(systemName:"network").foregroundStyle(model.profile.proxy.enabled ? Theme.accent : .white).frame(width:40,height:44).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:12)) }
                .buttonStyle(.plain).accessibilityLabel(L("代理","Proxy")).accessibilityIdentifier("proxyToggle")
        }
    }
    private var proxyFields: some View {
        VStack(alignment:.leading,spacing:10) {
            Toggle(L("使用代理","Use proxy"),isOn:model.proxyEnabled()).accessibilityIdentifier("proxyEnabled")
            Picker(L("代理类型","Proxy type"),selection:model.proxyString(\.type)) { Text("HTTP").tag("http");Text("HTTPS").tag("https");Text("SOCKS5").tag("socks5") }.pickerStyle(.segmented).accessibilityIdentifier("proxyType")
            HStack(alignment:.bottom,spacing:10) {
                FormField(title:L("代理地址","Proxy host"),text:model.proxyString(\.host),id:"proxyHost",numeric:false)
                FormField(title:L("代理端口","Proxy port"),text:model.proxyPortBinding(),id:"proxyPort").frame(width:85)
            }
            HStack(alignment:.bottom,spacing:10) {
                FormField(title:L("用户名（可选）","Username (optional)"),text:model.proxyString(\.username),id:"proxyUsername",numeric:false)
                VStack(alignment:.leading,spacing:7) {
                Text(L("密码（可选）","Password (optional)")).font(.system(size:12)).foregroundStyle(Theme.muted)
                SecureField(L("密码","Password"),text:model.proxyString(\.password)).textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:12)).accessibilityIdentifier("proxyPassword")
                }.frame(maxWidth:.infinity)
            }
        }.font(.system(size:14))
    }
    private var videoCard: some View {
        AppCard {
            HStack { Text(L("画面与控制","Video and control")).font(.system(size:16,weight:.semibold)); Spacer(); Menu {
                Button(L("省流","Economy")) { model.quality(0) }; Button(L("均衡","Balanced")) { model.quality(1) }; Button(L("高清","High quality")) { model.quality(2) }
            } label: { HStack { Text(model.qualityName); Image(systemName:"chevron.down").font(.system(size:10)) }.font(.system(size:12,weight:.semibold)).padding(.horizontal,12).padding(.vertical,9).background(Color.white.opacity(0.06)).clipShape(Capsule()) }.accessibilityIdentifier("quality") }
            HStack(spacing:10) { FormField(title:L("最长边 · px","Max edge · px"),text:$model.size,id:"maxSize"); FormField(title:L("码率 · Mbps","Bitrate · Mbps"),text:$model.bitrate,id:"bitrate") }
            HStack(spacing:12) {
                FormField(title:L("帧率上限","Max FPS"),text:$model.fps,id:"fps")
                VStack(alignment:.leading,spacing:7) { Text(L("视频编码","Video codec")).font(.system(size:12)).foregroundStyle(Theme.muted); Menu { Button("H.264") { model.profile.codec="h264" }; Button("H.265") { model.profile.codec="h265" } } label: { HStack { Text(model.profile.codec == "h264" ? "H.264" : "H.265"); Spacer(); Image(systemName:"chevron.down") }.padding(12).background(Theme.field).clipShape(RoundedRectangle(cornerRadius:12)) }.accessibilityIdentifier("codec") }.frame(maxWidth:.infinity)
            }
            Toggle(L("展示虚拟按键","Show navigation keys"),isOn:model.option(\.showNavigation))
            Toggle(L("仅观看","View only"),isOn:model.option(\.viewOnly))
            Divider().overlay(Theme.muted.opacity(0.15))
            Toggle(L("播放远端声音","Play remote audio"),isOn:model.option(\.forwardAudio))
            Toggle(L("转发本机麦克风","Forward local microphone"),isOn:model.option(\.forwardMic)).disabled(model.profile.viewOnly)
            Toggle(L("同步远端屏幕方向","Sync remote orientation"),isOn:model.option(\.syncRotation)).disabled(model.profile.viewOnly)
            Toggle(L("充电时保持远端唤醒","Keep remote awake while charging"),isOn:model.option(\.stayAwake))
        }.font(.system(size:14))
    }

}
