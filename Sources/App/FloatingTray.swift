import SwiftUI

private struct TrayActionsHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value,nextValue()) }
}

/// Drag state belongs to the tray so moving it does not update the video canvas.
struct FloatingTray: View {
    @ObservedObject var model: AppModel
    let showText: () -> Void
    let showDisconnect: () -> Void
    static let handleWidth: CGFloat = 24
    @AppStorage("controls.tray.open") private var open = false
    @AppStorage("controls.tray.pinned") private var pinned = false
    @AppStorage("controls.tray.more") private var more = false
    @AppStorage("controls.tray.left") private var leftEdge = false
    @AppStorage("controls.tray.handleY") private var handleY = -1.0
    @State private var handleDragY: CGFloat?
    @State private var handleDragStart: CGFloat?
    // The top-right corner stays in place when expanding, collapsing or pinning.
    @AppStorage("controls.tray.anchorX") private var anchorX = -1.0
    @AppStorage("controls.tray.anchorY") private var anchorY = -1.0
    @State private var actionsHeight: CGFloat = 260
    @GestureState private var translation: CGSize = .zero
    @Namespace private var dragSpace

    private func traySize(in size: CGSize) -> CGSize {
        CGSize(width:min(224,max(0,size.width-38)),height:70 + min(actionsHeight,max(0,size.height-70)))
    }
    private func clamp(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let panel = traySize(in:size)
        return CGPoint(x:min(size.width,max(panel.width,point.x)),y:min(max(0,size.height-panel.height),max(0,point.y)))
    }
    private func barY(in size: CGSize) -> CGFloat {
        min(max(0,size.height-56),max(0,handleDragY ?? (handleY >= 0 ? CGFloat(handleY)*size.height : (size.height-56)/2)))
    }
    private func edgeAnchor(in size: CGSize) -> CGPoint {
        clamp(CGPoint(x:leftEdge ? 38+traySize(in:size).width : size.width-38,y:barY(in:size)),in:size)
    }
    private func restingAnchor(in size: CGSize) -> CGPoint {
        anchorX >= 0 && anchorY >= 0 ? clamp(CGPoint(x:size.width*CGFloat(anchorX),y:size.height*CGFloat(anchorY)),in:size) : edgeAnchor(in:size)
    }
    private func saveAnchor(_ point: CGPoint, in size: CGSize) {
        guard size.width > 0 && size.height > 0 else { return }
        anchorX=Double(point.x/size.width);anchorY=Double(point.y/size.height)
    }
    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance:0,coordinateSpace:.named(dragSpace))
            .updating($translation) { value,state,transaction in transaction.disablesAnimations=true;state=value.translation }
            .onEnded { value in let start=restingAnchor(in:size);saveAnchor(clamp(CGPoint(x:start.x+value.translation.width,y:start.y+value.translation.height),in:size),in:size) }
    }
    private func barDrag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance:6,coordinateSpace:.named(dragSpace))
            .onChanged { value in
                if handleDragStart == nil { handleDragStart=barY(in:size);open=false }
                handleDragY=min(max(0,size.height-56),max(0,(handleDragStart ?? 0)+value.translation.height))
                // A middle band keeps the handle from alternating sides near the center.
                if value.location.x < size.width*0.35 { leftEdge=true }
                else if value.location.x > size.width*0.65 { leftEdge=false }
            }.onEnded { value in
                if value.location.x < size.width*0.35 { leftEdge=true } else if value.location.x > size.width*0.65 { leftEdge=false }
                let y=min(max(0,size.height-56),max(0,(handleDragStart ?? barY(in:size))+value.translation.height))
                if size.height > 0 { handleY=Double(y/size.height) };handleDragY=nil;handleDragStart=nil
            }
    }
    private func button(_ text: String, icon: String, id: String, iconOnly: Bool = false, danger: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:5) {
                Image(systemName:icon).font(.system(size:iconOnly ? 19 : 13,weight:.medium))
                if !iconOnly { Text(text).font(.system(size:12,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.7) }
            }.frame(maxWidth:.infinity,minHeight:40)
                .foregroundStyle(danger ? Color(red:1,green:0.71,blue:0.66) : .white)
                .background(danger ? Color(red:0.21,green:0.16,blue:0.19) : Color(red:0.14,green:0.21,blue:0.26))
                .clipShape(RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.4 : 1)
            .accessibilityLabel(text).accessibilityIdentifier(id)
    }
    private var actions: some View {
        VStack(spacing:6) {
            HStack(spacing:4) {
                button(L("返回","Back"),icon:"chevron.left",id:"trayBack",iconOnly:true,disabled:model.profile.viewOnly) { model.key(4) }
                button(L("主页","Home"),icon:"house",id:"trayHome",iconOnly:true,disabled:model.profile.viewOnly) { model.key(3) }
                button(L("最近任务","Recents"),icon:"square.on.square",id:"trayRecents",iconOnly:true,disabled:model.profile.viewOnly) { model.key(187) }
            }
            HStack(spacing:4) {
                button(L("向左旋转","Rotate left"),icon:"rotate.left",id:"trayRotateLeft",disabled:model.profile.viewOnly) { model.rotate(right:false) }
                button(L("向右旋转","Rotate right"),icon:"rotate.right",id:"trayRotateRight",disabled:model.profile.viewOnly) { model.rotate(right:true) }
            }
            HStack(spacing:4) {
                button(L("缩小","Zoom out"),icon:"minus",id:"trayZoomOut",iconOnly:true) { model.zoom(.zoomOut) }
                Text("\(model.zoomPercent)%").font(.system(size:13,weight:.bold)).frame(maxWidth:.infinity,minHeight:40).foregroundStyle(.white).accessibilityIdentifier("trayZoomPercent")
                button(L("放大","Zoom in"),icon:"plus",id:"trayZoomIn",iconOnly:true) { model.zoom(.zoomIn) }
            }
            HStack(spacing:4) {
                button(L("适应屏幕","Fit"),icon:"arrow.down.right.and.arrow.up.left",id:"trayFit") { model.zoom(.fit) }
                button("100%",icon:"1.square",id:"trayActual") { model.zoom(.actual) }
            }
            if more {
                Divider()
                HStack(spacing:4) {
                    button(L("通知栏","Notifications"),icon:"bell",id:"trayNotifications",disabled:model.profile.viewOnly) { model.expandNotifications() }
                    button(L("快捷设置","Quick settings"),icon:"slider.horizontal.3",id:"trayQuickSettings",disabled:model.profile.viewOnly) { model.expandSettings() }
                }
                HStack(spacing:4) {
                    button(L("输入文字","Enter text"),icon:"text.cursor",id:"trayText",disabled:model.profile.viewOnly,action:showText)
                    button(L("画中画","Picture in picture"),icon:"pip",id:"trayPip") { model.togglePip() }
                }
                HStack(spacing:4) {
                    button(L("熄屏","Screen off"),icon:"moon",id:"trayScreenOff",disabled:model.profile.viewOnly) { model.setRemoteScreen(on:false) }
                        .accessibilityLabel(L("熄灭远端屏幕","Turn remote screen off"))
                    button(L("亮屏","Screen on"),icon:"sun.max",id:"trayScreenOn",disabled:model.profile.viewOnly) { model.setRemoteScreen(on:true) }
                        .accessibilityLabel(L("点亮远端屏幕","Turn remote screen on"))
                }
                Text(model.remoteScreenOff ? L("已发送熄屏指令 · 远控继续","Screen-off requested · control continues") : L("熄屏仅关闭远端显示，远控继续","Screen off keeps remote control running"))
                    .font(.system(size:10)).foregroundStyle(Theme.muted).fixedSize(horizontal:false,vertical:true)
                button(L("电源键","Power key"),icon:"power",id:"trayPowerKey",disabled:model.profile.viewOnly) { model.pressRemotePowerKey() }
            }
            HStack(spacing:4) {
                button(more ? L("收起更多","Less") : L("更多操作","More"),icon:more ? "chevron.up" : "ellipsis",id:"trayMore") { more.toggle() }
                button(L("断开连接","Disconnect"),icon:"xmark.circle",id:"trayDisconnect",danger:true) { showDisconnect() }
            }
        }.background(GeometryReader { proxy in Color.clear.preference(key:TrayActionsHeight.self,value:proxy.size.height) })
    }
    private func panel(in size: CGSize) -> some View {
        VStack(spacing:6) {
            HStack(spacing:0) {
                HStack(spacing:6) {
                    Image(systemName:"line.3.horizontal")
                    Text(L("快捷操作","Quick actions")).font(.system(size:12,weight:.semibold))
                    Spacer(minLength:0)
                }.foregroundStyle(Theme.muted).frame(maxWidth:.infinity,minHeight:44)
                    .contentShape(Rectangle()).gesture(drag(in:size))
                    .accessibilityElement(children:.ignore).accessibilityLabel(L("拖动面板","Move panel")).accessibilityIdentifier("trayDragHandle")
                Button { pinned.toggle() } label: {
                    Image(systemName:pinned ? "pin.fill" : "pin").foregroundStyle(pinned ? Theme.accent : Theme.muted).frame(width:44,height:44)
                }.buttonStyle(.plain).accessibilityLabel(pinned ? L("取消钉住","Unpin panel") : L("钉住面板","Pin panel")).accessibilityIdentifier("trayPin")
            }
            ScrollView { actions }
                .frame(height:min(actionsHeight,max(0,size.height-70)))
        }.padding(10).frame(width:min(224,max(0,size.width-38)))
            .background(Theme.card.opacity(0.96)).clipShape(RoundedRectangle(cornerRadius:16))
    }
    var body: some View {
        GeometryReader { geometry in
            let size=geometry.size
            let origin=geometry.frame(in:.global).origin
            let start=restingAnchor(in:size)
            let point=clamp(CGPoint(x:start.x+translation.width,y:start.y+translation.height),in:size)
            let panelRect=CGRect(x:origin.x+point.x-traySize(in:size).width,y:origin.y+point.y,width:traySize(in:size).width,height:traySize(in:size).height)
            let handleRect=CGRect(x:origin.x+(leftEdge ? 0 : max(0,size.width-Self.handleWidth)),y:origin.y+barY(in:size),width:Self.handleWidth,height:56)
            ZStack(alignment:.topLeading) {
                if open || pinned {
                    panel(in:size)
                        .offset(x:point.x-traySize(in:size).width,y:point.y)
                }
                if !pinned {
                    Button {
                        if !open { saveAnchor(edgeAnchor(in:size),in:size) };open.toggle()
                    } label: {
                        Image(systemName:open ? (leftEdge ? "chevron.left" : "chevron.right") : (leftEdge ? "chevron.right" : "chevron.left"))
                            .font(.system(size:13,weight:.bold)).frame(width:Self.handleWidth,height:56)
                            .foregroundStyle(Theme.background).background(Theme.accent).clipShape(RoundedRectangle(cornerRadius:8))
                    }.buttonStyle(.plain).accessibilityLabel(L("快捷操作","Quick actions")).accessibilityIdentifier("trayToggle")
                        .highPriorityGesture(barDrag(in:size))
                        .offset(x:leftEdge ? 0 : max(0,size.width-Self.handleWidth),y:barY(in:size))
                }
            }.frame(width:size.width,height:size.height,alignment:.topLeading)
            .onPreferenceChange(TrayActionsHeight.self) { if $0 > 0 { actionsHeight=$0 } }
            .background(TrayOutsideTap(enabled:open && !pinned && !model.pipActive,excluded:[panelRect,handleRect]) { open=false }.allowsHitTesting(false))
            .onAppear {
                if !UserDefaults.standard.bool(forKey:"controls.tray.edgeInitialized") {
                    handleY=anchorY
                    if open && !pinned && anchorX >= 0 && size.width > 0 { anchorX=max(0,anchorX-38/Double(size.width)) }
                    UserDefaults.standard.set(true,forKey:"controls.tray.edgeInitialized")
                }
            }
            .transaction { $0.disablesAnimations=true }
        }.coordinateSpace(name:dragSpace)
    }
}

/// Observe window taps without intercepting buttons or remote touches underneath.
struct TrayOutsideTap: UIViewRepresentable {
    var enabled: Bool
    var excluded: [CGRect]
    var onTouchDown = false
    var outside: () -> Void
    final class Marker: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow(){super.didMoveToWindow();coordinator?.attach(window)}
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled=false,onTouchDown=false,excluded=[CGRect](),outside:(()->Void)?
        weak var window: UIWindow?
        lazy var tap=UITapGestureRecognizer(target:self,action:#selector(tapped))
        func attach(_ next:UIWindow?){
            guard window !== next else { return };window?.removeGestureRecognizer(tap);window=next
            tap.cancelsTouchesInView=false;tap.delaysTouchesBegan=false;tap.delaysTouchesEnded=false;tap.delegate=self;next?.addGestureRecognizer(tap)
        }
        @objc private func tapped(){if enabled { outside?() }}
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool {
            guard enabled,let window else { return false };let point=touch.location(in:window)
            guard !excluded.contains(where:{$0.contains(point)}) else { return false }
            if onTouchDown {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.enabled else { return }
                    self.outside?()
                }
                return false
            }
            return true
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer)->Bool{true}
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeUIView(context:Context)->Marker{let view=Marker();view.isUserInteractionEnabled=false;view.coordinator=context.coordinator;return view}
    func updateUIView(_ view:Marker,context:Context){context.coordinator.enabled=enabled;context.coordinator.excluded=excluded;context.coordinator.onTouchDown=onTouchDown;context.coordinator.outside=outside;context.coordinator.attach(view.window)}
    static func dismantleUIView(_ view:Marker,coordinator:Coordinator){coordinator.attach(nil)}
}
