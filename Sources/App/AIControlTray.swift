import SwiftUI
import ScrcpyCore

enum AITrayPresentation { case closed, expanded, collapsed }

struct AIControlTray: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: AIProviderStore
    let conversationProfile: UUID
    let shortcutRect: CGRect
    @Binding var presentation: AITrayPresentation
    @AppStorage("ai.tray.pinned") private var pinned = true
    @AppStorage("ai.tray.x") private var savedX = 0.5
    @AppStorage("ai.tray.y") private var savedY = 1.0
    @AppStorage("ai.tray.width") private var savedWidth = 0.0
    @AppStorage("ai.tray.height") private var savedHeight = 0.0
    @AppStorage("ai.tray.right") private var rightEdge = true
    @AppStorage("ai.tray.barY") private var savedBarY = 0.78
    @Namespace private var traySpace
    @State private var viewport = CGSize.zero
    @State private var measuredHeight: CGFloat = 92
    @GestureState private var moveDelta = CGSize.zero
    @State private var resizeStart: CGRect?
    @State private var resizeDelta = CGSize.zero
    @State private var barStart: CGFloat?
    @State private var barTop: CGFloat?
    private let barSize = CGSize(width: 24,height: 48)
    private let margin: CGFloat = 8

    private var compact: Bool { viewport.width < 550 || viewport.height < 550 }
    private var displayedTurn: AITrayTurn? { turns.first { $0.id == previewTurn } ?? turns.last }
    private var displayedFailure: AITrayTurn? { displayedTurn.flatMap { $0.phase == .failed ? $0 : nil } }
    @Environment(\.scenePhase) private var scenePhase
    @State private var editing = false
    @State private var instruction = ""
    @State private var status = ""
    @State private var running: Task<Void, Never>?
    @State private var activeTurn: UUID?
    @State private var queuedResume: UUID?
    @State private var previewTurn: UUID?
    @State private var book = AITrayBook()
    @State private var managingConversations = false
    @State private var configuringModel = false
    @State private var detail: AITrayTurn?
    @State private var drafts: [UUID:String] = [:]
    @State private var editingLimit = false
    @State private var showingDiagnostics = false
    @State private var startedAt: Date?
    private var turns: [AITrayTurn] {
        get { book.active.turns }
        nonmutating set { book.conversations[book.index].turns=newValue }
    }
    private var stepLimit: Int {
        AIControlSettings.validStepLimit(book.active.stepLimit) ?? store.configuration.control.effectiveStepLimit
    }
    @State private var historyExpanded = false
    @State private var historyContentHeight: CGFloat?
    @State private var voiceMode = false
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
        GeometryReader { geometry in
            let size = geometry.size
            let bounds = windowRect(in: size)
            let maximumHeight = max(1, size.height - 2 * margin)
            let height = resizeStart != nil || savedHeight > 0 ? bounds.height : nil
            let historyHeight = height ?? max(40,min(440,maximumHeight*0.74)-175)
            ZStack(alignment:.topLeading) {
                VStack(spacing:0) {
                    windowHeader(in:size).layoutPriority(2)
                    VStack(spacing:7) {
                        contents(historyHeight:historyHeight,fixedHeight:height != nil)
                        if store.configuration.selection == nil {
                            setupPrompt.padding(.trailing,16)
                        } else {
                            composer.padding(.trailing,20).layoutPriority(2)
                        }
                    }
                }
                .padding(.horizontal,10).padding(.bottom,10)
                .frame(width:bounds.width,height:height,alignment:.bottom)
                .background(Theme.card.opacity(activeTurn != nil && !editing ? 0.78 : 0.98), in:RoundedRectangle(cornerRadius:16))
                .contentShape(Rectangle())
                .overlay(alignment:.bottomTrailing) { resizeGrip(in:size) }
                .clipShape(RoundedRectangle(cornerRadius:16))
                .overlay { RoundedRectangle(cornerRadius:16).strokeBorder(.white.opacity(0.12)).allowsHitTesting(false) }
                .shadow(color:.black.opacity(0.22),radius:10,y:4)
                .onGeometryChange(for:CGFloat.self,of:{ $0.size.height }) { measuredHeight=$0 }
                .offset(x:bounds.minX,y:bounds.minY)
                .opacity(presentation == .expanded ? 1 : 0)
                .allowsHitTesting(presentation == .expanded)
                .accessibilityElement(children:.contain)
                .accessibilityHidden(presentation != .expanded)
                .accessibilityIdentifier("aiTray")
                if presentation == .collapsed { edgeBar(in:size) }
            }
            .frame(width:size.width,height:size.height,alignment:.topLeading)
            .background(TrayOutsideTap(
                enabled:presentation == .expanded && !pinned && !providers && !configuringModel && detail == nil && !managingConversations && !editingLimit && !showingDiagnostics && !showingApproval,
                excluded:[bounds.offsetBy(dx:geometry.frame(in:.global).minX,dy:geometry.frame(in:.global).minY),shortcutRect],
                onTouchDown:true
            ) { presentation = .collapsed }.allowsHitTesting(false))
            .onAppear { viewport=size }
            .onChange(of:size) { viewport=$0 }
        }
        .coordinateSpace(name:traySpace)
        .transaction { $0.disablesAnimations=true }
        .task {
            book = AITrayHistory.load(profile: conversationProfile)
        }
        .sheet(isPresented:$configuringModel) {
            AIProviderSettings(model:model,store:store).presentationDetents([.large])
        }
        .sheet(item:$detail) { turn in
            AITurnDetails(model:model,turn:turn).presentationDetents([.large])
        }
        .sheet(isPresented: $providers) {
            AIControlSettingsView(model: model, store: store).presentationDetents([.large])
        }
        .sheet(isPresented:$managingConversations) {
            AIConversationPicker(model:model,conversations:book.conversations,selected:book.active.id,
                select:{ id in saveDraft(); book.selectedID=id;changedConversation() },
                create:{ saveDraft(); book.create();changedConversation() },
                delete:{ id in
                    let selected=book.active.id==id
                    drafts[id]=nil
                    book.delete(id);AITrayHistory.deleteTrace(profile:conversationProfile,session:id)
                    if selected { changedConversation() } else { persist() }
                }).presentationDetents([.large])
        }
        .sheet(isPresented:$editingLimit) {
            AIStepLimitEditor(model:model,title:L("会话步数上限","Conversation step limit"),
                initial:book.active.stepLimit,defaultValue:store.configuration.control.effectiveStepLimit) { value in
                    book.conversations[book.index].stepLimit=value
                    persist()
                }.presentationDetents([.medium])
        }
        .sheet(isPresented:$showingDiagnostics) {
            AIConversationDiagnostics(model:model,entries:AITrayHistory.traces(profile:conversationProfile,session:book.active.id))
                .presentationDetents([.large])
        }
        .alert(L("允许 MCP 调用？","Allow MCP call?"), isPresented: $showingApproval, presenting: approval) { _ in
            Button(L("允许一次","Allow once")) { resolveApproval(true) }
            Button(L("拒绝","Deny"), role: .cancel) { resolveApproval(false) }
        } message: { item in Text(item.message) }
        .onDisappear { stop(); voice.cancel() }
        .onChange(of: presentation) { if $0 == .collapsed { editing=false; voice.cancel(); voiceMode=false } }
        .onChange(of: instruction) { if !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { queuedResume=nil } }
        .onChange(of: scenePhase) { if $0 == .background { stop(); voice.cancel(); voiceMode=false } }
    }

    private func contents(historyHeight: CGFloat,fixedHeight:Bool) -> some View {
        VStack(spacing:7) {
            if !turns.isEmpty { history(height:historyHeight) }
            else if store.configuration.selection != nil && !editing && draft.isEmpty && !voiceMode && store.configuration.control.allows(.openSettings) {
                Button {
                    instruction=L("查看这台设备还剩多少存储空间","Check how much storage is free on this device")
                } label: {
                    Label(L("查看剩余存储空间","Check free storage"),systemImage:"internaldrive")
                        .font(.caption.weight(.medium)).foregroundStyle(Theme.accent)
                        .padding(.horizontal,10).frame(minHeight:32)
                        .background(Theme.accent.opacity(0.09),in:Capsule())
                }.buttonStyle(.plain).frame(maxWidth:.infinity,alignment:.leading)
                    .accessibilityIdentifier("aiExampleStorage")
                    .accessibilityHint(L("填入输入框，不会自动发送","Fills the input without sending"))
            }
            if let skill=store.configuration.control.skills.first(where:{ $0.enabled && $0.id == selectedSkill }) {
                Button { selectedSkill=nil } label: {
                    Label(skill.name,systemImage:"xmark.circle.fill").lineLimit(1).font(.caption)
                }.disabled(running != nil).frame(maxWidth:.infinity,alignment:.leading)
            }
            if fixedHeight { Spacer(minLength:0) }
            if let failure = displayedFailure {
                HStack(spacing:8) {
                    Image(systemName:"exclamationmark.circle.fill").accessibilityHidden(true)
                    Text(failure.outcome).font(.caption.weight(.medium))
                        .lineLimit(3).frame(maxWidth:.infinity,alignment:.leading)
                        .accessibilityIdentifier("aiCurrentFailure")
                        .onTapGesture { detail=failure }
                    retryButton(failure)
                }
                .foregroundStyle(Color(red:1,green:0.77,blue:0.72))
                .padding(.horizontal,8).padding(.vertical,4).frame(minHeight:36)
                .background(Color(red:0.25,green:0.16,blue:0.18),in:RoundedRectangle(cornerRadius:8))
                .layoutPriority(1)
            }
            if voiceMode { voiceControls }
            if (editing || voiceMode), let choice=store.configuration.selection,
               let provider=store.configuration.provider(for:choice) {
                Text(L("指令和界面内容将发送给 ","Task and screen content go to ") + provider.name)
                    .font(.caption2).foregroundStyle(Theme.muted).frame(maxWidth:.infinity,alignment:.leading)
            }
            if !status.isEmpty { statusLine }
        }
    }

    private var statusLine: some View {
        HStack(spacing:6) {
            if activeTurn != nil { ProgressView().controlSize(.small).tint(Theme.accent) }
            Text(status).font(.caption).lineLimit(2).foregroundStyle(Theme.muted)
                .frame(maxWidth:.infinity,alignment:.leading).accessibilityIdentifier("aiTaskStatus")
            if let turn=turns.first(where: { $0.id==activeTurn }) {
                let remaining=max(0,stepLimit-turn.progress.step+1)
                Button {
                    editingLimit=true
                } label: {
                    Text(L("剩余 \(remaining) 步","Steps left · \(remaining)"))
                        .font(.caption2.weight(.medium).monospacedDigit()).fixedSize()
                        .padding(.horizontal,7).frame(minHeight:28)
                        .foregroundStyle(Theme.accent)
                        .background(Theme.field,in:RoundedRectangle(cornerRadius:7))
                }.buttonStyle(.plain)
                    .accessibilityHint(L("调整会话步数上限","Adjust the conversation step limit"))
                    .accessibilityIdentifier("aiRemainingSteps")
            }
        }.layoutPriority(1)
    }

    private func saveDraft() {
        drafts[book.active.id] = instruction.isEmpty ? nil : instruction
    }

    private func changedConversation() {
        previewTurn=nil
        historyContentHeight=nil
        status=""
        instruction=drafts[book.active.id] ?? ""
        selectedSkill=nil
        voice.cancel()
        voiceMode=false
        historyExpanded = !compact
        persist()
    }

    private func windowRect(in size: CGSize, moving: CGSize? = nil) -> CGRect {
        let maxWidth = max(1,size.width-2*margin), maxHeight = max(1,size.height-2*margin)
        let width = min(maxWidth, max(268,resizeStart.map { $0.width + resizeDelta.width } ?? (savedWidth > 0 ? savedWidth : 560)))
        let baseHeight = savedHeight > 0 ? CGFloat(savedHeight) : measuredHeight
        let requestedHeight = resizeStart.map { $0.height + resizeDelta.height } ?? baseHeight
        let minimum: CGFloat = turns.isEmpty ? 174 : displayedFailure == nil ? 195 : 230
        let height = min(maxHeight,resizeStart != nil || savedHeight > 0 ? max(minimum,requestedHeight) : requestedHeight)
        let travelX=max(0,maxWidth-width), travelY=max(0,maxHeight-height)
        let delta=moving ?? moveDelta
        let x=(resizeStart?.minX ?? (margin+CGFloat(savedX)*travelX))+delta.width
        let y=(resizeStart?.minY ?? (margin+CGFloat(savedY)*travelY))+delta.height
        return CGRect(x:min(margin+travelX,max(margin,x)),y:min(margin+travelY,max(margin,y)),width:width,height:height)
    }

    private func saveOrigin(_ frame: CGRect, in size: CGSize) {
        let travelX=size.width-2*margin-frame.width, travelY=size.height-2*margin-frame.height
        if travelX > 0 { savedX=Double((frame.minX-margin)/travelX) }
        if travelY > 0 { savedY=Double((frame.minY-margin)/travelY) }
    }

    private func windowHeader(in size: CGSize) -> some View {
        HStack(spacing:0) {
            Image(systemName:"line.3.horizontal")
                .font(.system(size:15,weight:.medium)).foregroundStyle(Theme.muted)
                .frame(width:32,height:42).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:4,coordinateSpace:.named(traySpace))
                .updating($moveDelta) { value,delta,_ in delta=value.translation }
                .onEnded { saveOrigin(windowRect(in:size,moving:$0.translation),in:size) })
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(L("移动 AI 浮层","Move AI tray"))
            .accessibilityIdentifier("aiTrayDrag")
            if store.configuration.selection != nil {
                AIModelMenu(store:store,disabled:running != nil,compact:true,onError:{status=aiErrorMessage($0)})
                    .frame(maxWidth:.infinity,alignment:.leading)
            } else {
                Text(L("AI 控制","AI control")).font(.subheadline.weight(.semibold))
                    .lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            }
            Button {
                editing=false;saveDraft();book.create();changedConversation()
            } label: {
                Image(systemName:"plus").font(.system(size:15,weight:.semibold)).frame(width:38,height:42)
            }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                .accessibilityLabel(L("新建会话","New conversation"))
                .accessibilityIdentifier("aiTrayNewConversation").disabled(running != nil)
            Button {
                editing=false;managingConversations=true
            } label: {
                Image(systemName:"bubble.left.and.bubble.right").font(.system(size:16))
                    .frame(width:38,height:42)
            }.buttonStyle(.plain).accessibilityLabel(L("切换会话","Conversations"))
                .accessibilityIdentifier("aiConversations").disabled(running != nil)
            options
            Button { pinned.toggle() } label: {
                Image(systemName:pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? Theme.accent : Theme.muted).frame(width:38,height:42)
            }.buttonStyle(.plain)
                .accessibilityLabel(pinned ? L("取消钉住","Unpin AI tray") : L("钉住","Pin AI tray"))
                .accessibilityIdentifier("aiTrayPin")
        }
    }

    private func resizeGrip(in size: CGSize) -> some View {
        Path { edge in
            edge.move(to:CGPoint(x:6,y:24))
            edge.addLine(to:CGPoint(x:17,y:24))
            edge.addQuadCurve(to:CGPoint(x:24,y:17),control:CGPoint(x:24,y:24))
            edge.addLine(to:CGPoint(x:24,y:6))
        }.stroke(Theme.accent,style:StrokeStyle(lineWidth:2.5,lineCap:.round))
            .frame(width:27,height:27)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:3,coordinateSpace:.named(traySpace))
                .onChanged { value in
                    if resizeStart == nil { resizeStart=windowRect(in:size) }
                    resizeDelta=value.translation
                }.onEnded { value in
                    resizeDelta=value.translation
                    let frame=windowRect(in:size)
                    savedWidth=Double(frame.width); savedHeight=Double(frame.height)
                    saveOrigin(frame,in:size); resizeStart=nil; resizeDelta = .zero
                })
            .accessibilityLabel(L("调整 AI 浮层大小","Resize AI tray"))
            .accessibilityIdentifier("aiTrayResize")
    }

    private func edgeBar(in size: CGSize) -> some View {
        let travel=max(0,size.height-barSize.height)
        let y=barTop ?? CGFloat(savedBarY)*travel
        return Button { presentation = .expanded } label: {
            Image(systemName:activeTurn != nil ? "ellipsis" : displayedFailure == nil ? "sparkles" : "exclamationmark")
                .font(.system(size:12,weight:.bold))
                .foregroundStyle(displayedFailure == nil ? Color(red:0.76,green:0.95,blue:0.88) : Color(red:1,green:0.72,blue:0.66))
                .frame(width:barSize.width,height:barSize.height)
                .background(Color(red:0.16,green:0.27,blue:0.29),in:RoundedRectangle(cornerRadius:8))
        }.buttonStyle(.plain).accessibilityLabel(displayedFailure == nil
            ? L("展开 AI 浮层","Expand AI tray") : L("展开 AI 浮层，任务失败","Expand AI tray, task failed"))
            .accessibilityIdentifier("aiTrayExpand")
            .highPriorityGesture(DragGesture(minimumDistance:6,coordinateSpace:.named(traySpace))
                .onChanged { value in
                    if barStart == nil { barStart=y }
                    barTop=min(travel,max(0,(barStart ?? y)+value.translation.height))
                    if value.location.x < size.width*0.35 { rightEdge=false }
                    else if value.location.x > size.width*0.65 { rightEdge=true }
                }.onEnded { value in
                    if travel > 0 { savedBarY=Double(min(travel,max(0,(barStart ?? y)+value.translation.height))/travel) }
                    barTop=nil;barStart=nil
                })
            .offset(x:rightEdge ? max(0,size.width-barSize.width) : 0,y:y)
    }

    private var setupPrompt: some View {
        VStack(alignment:.leading,spacing:10) {
            Text(L("先连接模型，再告诉 AI 想让 Android 做什么。",
                   "Connect a model, then describe what you want to do on Android."))
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal:false,vertical:true)
            Button { configuringModel=true } label: {
                Label(L("添加提供商与模型","Add a provider and model"),systemImage:"plus")
            }.buttonStyle(AppButton(primary:true)).disabled(store.unableToLoad)
                .accessibilityIdentifier("aiSetupModel")
        }
    }

    private var composer: some View {
        let placeholder = resumableTurn == nil ? L("想让 Android 做什么？","What should Android do?") : L("继续上次任务，或输入新指令","Resume the task or enter a new command")
        let sendLabel = resumableTurn == nil ? L("发送","Send") : L("继续","Resume")
        return HStack(alignment:.bottom,spacing:6) {
            HStack(alignment:.bottom,spacing:4) {
                AIInstructionField(text:$instruction,editing:$editing,placeholder:placeholder,enabled:activeTurn == nil,submit:submitComposer)
                    .overlay(alignment:.topLeading) {
                        if instruction.isEmpty {
                            Text(placeholder).font(.system(size:15)).foregroundStyle(Theme.muted).lineLimit(1)
                                .padding(.top,10).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                if AIVoiceInput.supported {
                    icon(voice.recording ? "stop.circle" : "mic",
                         voice.recording ? L("结束录音","Finish recording") : L("语音输入","Voice input"),
                         id:"aiVoice", action:pressMicrophone)
                        .disabled(voice.busy || running != nil)
                        .contextMenu { languages }
                }
            }
            .padding(.leading,10).background(Theme.field.opacity(activeTurn != nil && !editing ? 0.7 : 1),
                                               in:RoundedRectangle(cornerRadius:10))
            if activeTurn != nil {
                icon("stop.fill",L("停止","Stop"),id:"aiTaskStop",action:stop)
                    .foregroundStyle(Theme.background).background(Color(red:1,green:0.66,blue:0.6),in:Circle())
            } else {
                icon(resumableTurn == nil ? "arrow.up" : "play.fill",sendLabel,id:"aiTaskStart",action:submitComposer)
                    .foregroundStyle(canSubmitComposer ? Theme.background : Theme.muted)
                    .background(canSubmitComposer ? Theme.accent : Theme.field,in:Circle())
                    .disabled(!canSubmitComposer)
                    .contextMenu { settingsActions }
            }
        }
    }

    private var draft: String { instruction.trimmingCharacters(in:.whitespacesAndNewlines) }

    private var resumableTurn: AITrayTurn? {
        guard draft.isEmpty,let last=turns.last,last.phase == .stopped else { return nil }
        return last
    }

    private var canSubmitComposer: Bool {
        if canSend { return !draft.isEmpty || resumableTurn != nil }
        return running != nil && activeTurn == nil && queuedResume == nil && resumableTurn != nil
    }

    @MainActor private func submitComposer() {
        guard canSubmitComposer else { return }
        if running != nil { queuedResume=resumableTurn?.id;return }
        send(retrying:resumableTurn?.id)
    }

    private var canSend: Bool {
        running == nil && model.aiSession != nil && store.configuration.selection != nil &&
            !voice.busy && !voice.recording
    }

    private func history(height: CGFloat) -> some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                Button {
                    historyExpanded.toggle()
                    editing=false
                } label: {
                    HStack(spacing:6) {
                        Image(systemName:historyExpanded ? "chevron.down" : "chevron.up")
                        Text(historyExpanded ? L("收起对话","Collapse chat") : displayedTurn?.instruction ?? "")
                            .lineLimit(1).truncationMode(.tail)
                    }.font(.subheadline.weight(.medium)).foregroundStyle(historyExpanded ? Theme.accent : Theme.muted)
                        .frame(maxWidth:.infinity,minHeight:30,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("aiHistory")
                if !historyExpanded, let turn=displayedTurn, turn.phase != .running { detailsButton(turn) }
            }
            if historyExpanded {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment:.leading, spacing:14) {
                            ForEach(turns) { turn in historyRow(turn).id(turn.id) }
                        }
                        .onGeometryChange(for:CGFloat.self,of:{ $0.size.height }) { historyContentHeight=$0 }
                    }.frame(maxHeight:min(height,historyContentHeight ?? height))
                    .onAppear { if let last=turns.last { scroll.scrollTo(last.id,anchor:.bottom) } }
                    .onChange(of:turns.count) { _ in if let last=turns.last { scroll.scrollTo(last.id,anchor:.bottom) } }
                }
            } else if let turn=displayedTurn, turn.phase != .failed && turn.phase != .running && !turn.outcome.isEmpty {
                Text(turn.outcome).font(.subheadline).lineLimit(3)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .onTapGesture { historyExpanded=true }
            }
        }
    }

    private var options: some View {
        Menu { settingsActions } label: {
            Image(systemName:"ellipsis").foregroundStyle(.white).frame(width:38,height:42)
        }.accessibilityLabel(L("AI 选项","AI options")).accessibilityIdentifier("aiTrayOptions")
    }

    private func historyRow(_ turn: AITrayTurn) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(turn.instruction).font(.subheadline).textSelection(.enabled)
                .padding(.horizontal,12).padding(.vertical,9)
                .background(Theme.accent.opacity(0.14),in:RoundedRectangle(cornerRadius:14))
                .padding(.leading,20).frame(maxWidth:.infinity,alignment:.trailing)
            if turn.id != displayedFailure?.id && !turn.outcome.isEmpty {
                Text(turn.outcome).font(.subheadline).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true)
                retryButton(turn)
            }
            HStack {
                if let time=turn.sentAt {
                    Text(time,style:.time).font(.caption2).foregroundStyle(Theme.muted)
                }
                Spacer()
                detailsButton(turn)
            }
        }
    }

    private func detailsButton(_ turn:AITrayTurn) -> some View {
        Button { editing=false;detail=turn } label: {
            HStack(spacing:4) {
                if let duration=turn.elapsed {
                    Text(duration.formatted(.number.precision(.fractionLength(1)))+" s")
                        .monospacedDigit()
                }
                Image(systemName:"info.circle")
            }.font(.caption).foregroundStyle(Theme.muted).frame(minHeight:30).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(L("任务详情","Task details"))
            .accessibilityIdentifier("aiTurnDetails")
    }

    @ViewBuilder private func retryButton(_ turn: AITrayTurn) -> some View {
        if turn.phase == .failed {
            let needsLimit=turn.progress.step>stepLimit
            Button {
                if needsLimit {editingLimit=true} else {send(retrying:turn.id)}
            } label: {
                Label(needsLimit ? L("调整步数","Adjust limit") : L("重试","Retry"),
                      systemImage:needsLimit ? "slider.horizontal.3" : "arrow.clockwise").font(.caption.weight(.semibold))
            }.buttonStyle(.plain).disabled(needsLimit ? running != nil : !canSend).accessibilityIdentifier("aiTaskRetry")
        }
    }

    private func icon(_ symbol:String,_ title:String,id:String,action:@escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:16,weight:.semibold)).frame(width:38,height:38)
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier(id)
    }

    @ViewBuilder private var settingsActions: some View {
        Button(L("AI 控制设置","AI control settings")) { providers=true }.disabled(running != nil)

        let skills=store.configuration.control.skills.filter(\.enabled)
        if !skills.isEmpty {
            Menu(L("选择技能","Choose skill")) {
                Button(L("不使用技能","No skill")) { selectedSkill=nil }
                ForEach(skills) { skill in Button(skill.name) { selectedSkill=skill.id } }
            }.disabled(running != nil)
        }
        Button(L("会话步数上限","Conversation step limit")) { editingLimit=true }
        Button(L("查看诊断明细","View diagnostics")) { showingDiagnostics=true }.disabled(running != nil)
        Button(L("收起浮层","Collapse tray")) { presentation = .collapsed }
        Button(L("关闭浮层","Close tray")) { presentation = .closed }
    }

    @ViewBuilder private var languages: some View {
        ForEach(["zh-CN","en-US","ja-JP","ko-KR","fr-FR","de-DE","es-ES","it-IT","pt-BR"],id:\.self) { language in
            Button(model.effectiveLocale.localizedString(forIdentifier:language) ?? language) { voiceLanguage=language }
        }
    }

    private var voiceControls: some View {
        HStack(spacing:6) {
            Text(model.profile.forwardMic
                 ? L("请先关闭麦克风转发。","Turn off microphone forwarding to use voice input.")
                 : voice.message.isEmpty ? L("语音输入","Voice input") : voice.message).font(.caption)
            Spacer(minLength:0)
            Menu { languages } label: { Image(systemName:"globe") }
                .disabled(voice.busy || voice.recording).accessibilityLabel(L("识别语言","Recognition language"))
            Button { voice.cancel();voiceMode=false } label: { Image(systemName:"xmark") }
                .accessibilityLabel(L("关闭语音输入","Close voice input"))
        }.buttonStyle(.plain)
    }

    private func pressMicrophone() {
        if voice.recording { voice.finishRecording(); return }
        editing=false;voiceMode=true
        guard !model.profile.forwardMic else { return }
        voice.start(language:voiceLanguage,playingRemoteAudio:model.profile.forwardAudio) { text in
            instruction += (instruction.isEmpty ? "" : " ") + text
            voiceMode=false
        }
    }

    private func persist() {
        book.conversations[book.index].updatedAt=Date()
        do { try AITrayHistory.save(book,profile:conversationProfile) }
        catch { status=L("会话历史无法保存到本机。","Could not save conversation history on this device.") }
    }

    private func update(_ id:UUID,_ edit:(inout AITrayTurn) -> Void) {
        guard let index=turns.firstIndex(where:{$0.id==id}) else { return }
        edit(&turns[index])
        persist()
    }

    @MainActor private func stop() {
        queuedResume=nil
        running?.cancel()
        resolveApproval(false)
        if let id=activeTurn {
            activeTurn=nil
            endTurn(id,phase:.stopped,text:L("任务已停止。","Task stopped."))
            status=""
        }
    }

    @MainActor private func resolveApproval(_ decision: Bool) {
        guard let current = approval else { return }
        approval=nil;showingApproval=false
        current.reply.resume(returning:decision)
    }

    @MainActor private func send(retrying:UUID?=nil) {
        guard canSend, let session=model.aiSession, let choice=store.configuration.selection,
              let provider=store.configuration.provider(for:choice) else { return }
        let turn:AITrayTurn
        if let retrying {
            guard let previous=turns.first(where:{$0.id==retrying && ($0.phase == .failed || $0.phase == .stopped)}) else { return }
            if previous.progress.step>stepLimit {editing=false;editingLimit=true;return}
            turn=previous
            update(turn.id) { $0.phase = .running; $0.outcome="";$0.limited=nil;$0.finishedAt=nil }
        } else {
            let text=draft
            guard !text.isEmpty, text.utf8.count <= 8192 else {
                status=L("任务文字最多 8 KB。","Task text must not exceed 8 KB.");return
            }
            turn=AITrayTurn(instruction:text,skillID:selectedSkill,sentAt:Date())
            turns.append(turn)
            instruction=""
            persist()
        }
        editing=false;voiceMode=false
        if compact { historyExpanded=false }
        else if turns.count==1 && retrying==nil { historyExpanded=true }
        activeTurn=turn.id
        startedAt=Date()
        previewTurn=turn.id
        status=L("正在读取远端界面…","Reading the Android screen…")
        let configuration=store.configuration.control
        let sessionID=book.active.id
        let skill=configuration.skills.first { $0.id==turn.skillID && $0.enabled }
        let conversation=AITrayHistory.recentContext(turns,excluding:turn.id)
        running=Task {
            session.keepScreenOnForAI(true)
            defer {
                session.keepScreenOnForAI(false)
                running=nil
                if let resume=queuedResume {
                    queuedResume=nil
                    if draft.isEmpty { send(retrying:resume) }
                }
            }
            do {
                let text=try await run(turn,using:choice,provider:provider,session:session,settings:configuration,skill:skill,conversation:conversation,sessionID:sessionID)
                finish(turn.id,phase:.completed,text:text)
            } catch is CancellationError {
                finish(turn.id,phase:.stopped,text:L("任务已停止。","Task stopped."))
            } catch AIControlFailure.tooManySteps(let limit) {
                finish(turn.id,phase:.failed,text:L("已用完本次任务的 \(limit) 步。提高上限后可继续。","This task used its \(limit)-step limit. Raise it to continue."),limited:true)
            } catch {
                finish(turn.id,phase:.failed,text:taskError(error))
            }
        }
    }

    @MainActor private func finish(_ id:UUID,phase:AITrayTurn.Phase,text:String,limited:Bool=false) {
        guard activeTurn==id else { return }
        activeTurn=nil;status=""
        endTurn(id,phase:phase,text:text,limited:limited)
    }

    @MainActor private func endTurn(_ id:UUID,phase:AITrayTurn.Phase,text:String,limited:Bool=false) {
        let now=Date(), elapsed=startedAt.map { max(0,now.timeIntervalSince($0)) } ?? 0
        startedAt=nil
        update(id) {
            $0.phase=phase;$0.outcome=text;$0.finishedAt=now;$0.limited=limited
            $0.elapsed=($0.elapsed ?? 0)+elapsed
        }
    }

    @MainActor private func run(_ turn: AITrayTurn, using choice: AIModelChoice, provider: AIProvider, session: ScrcpySession,
                                settings: AIControlSettings, skill: AISkill?, conversation: [AIConversationContext], sessionID:UUID) async throws -> String {
        guard let modelOptions = provider.model(named: choice.model) else { throw AIProviderError.model }
        let imageAllowed = modelOptions.acceptsImages && settings.allows(.image)
        let enabled = AIControlTool.allCases.filter { settings.allows($0) && ($0 != .image && $0 != .point || imageAllowed) }
        var catalog = enabled.map(\.example).joined(separator: "\n")
        if enabled.contains(.key) { catalog += "\n" + AIKeyStroke.description }
        if enabled.contains(.rotate) { catalog += "\nrotate direction is left or right." }
        if enabled.contains(.vibrate) { catalog += "\nvibrate durationMs must be 50–500." }
        if enabled.contains(.display) { catalog += "\ndisplay on=true wakes Android; on=false turns off only the physical display." }
        if enabled.contains(.power) { catalog += "\npower briefly presses Android's power button and toggles sleep." }
        if enabled.contains(.searchWeb) { catalog += "\nsearch_web opens results in Android's browser. engine: baidu, google, or bing. query: search terms." }
        if enabled.contains(.openSettings) { catalog += "\nopen_settings page is main or storage. It opens Android system settings directly." }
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
        if !enabled.isEmpty || !tools.isEmpty { catalog += "\n"+AIControlMove.sequenceExample }
        if enabled.contains(.calculate) {
            catalog += "\ncalculate operations: add, subtract, multiply, divide. Left and right are decimal strings, each with at most 16 digits."
        }
        if enabled.contains(.writeFile) || enabled.contains(.readFile) {
            catalog += "\nWorkspace names: lowercase letters, digits, underscore or hyphen; extensions txt, md, json, csv. Up to 32 files and 4096 UTF-8 bytes each. Explicit overwrite=true replaces an existing file."
        }
        let directory=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("AIWorkspace",isDirectory:true).appendingPathComponent(conversationProfile.uuidString,isDirectory:true)
        let local=AILocalTools(directory:directory,city:settings.city)
        let skillPrompt = skill.map { "\nUser-selected skill \($0.name):\n\($0.instructions)" } ?? ""
        var connections: [UUID: AIMCPClient.Connection] = [:]
        defer { for connection in connections.values { connection.close() } }
        var progress = turn.progress
        var cityObservation: String?
        var navigationAttempts: [String:Int] = [:]
        var wakePending=false
        var confirmObservation=false
        observe: while true {
            try check(session)
            let limit=stepLimit
            guard progress.step<=limit else { throw AIControlFailure.tooManySteps(limit) }
            status = L("正在读取远端界面…","Reading the Android screen…")
            let width = model.videoWidth, height = model.videoHeight
            if confirmObservation {
                let delivered=await Task.detached { session.waitForControlDelivery() }.value
                try check(session)
                guard delivered else { throw AIControlFailure.unreadable }
                try await Task.sleep(nanoseconds:80_000_000)
            }
            let wakefulness=await Task.detached { (try? session.controlWakefulness()) ?? "Unknown" }.value
            try check(session)
            let asleep = wakefulness == "Asleep" || wakefulness == "Dozing"
            var nodes: [AIControlNode] = []
            var consistency = "unavailable"
            if !asleep {
                var previous: [AIControlNode]?
                for sample in 0..<(confirmObservation ? 3 : 1) {
                    if sample>0 { try await Task.sleep(nanoseconds:80_000_000) }
                    nodes=await Task.detached { (try? AIControlHierarchy.parse(session.readControlHierarchy())) ?? [] }.value
                    try check(session)
                    if nodes.isEmpty { consistency="unavailable";break }
                    if let previous,nodes==previous {
                        consistency="stable"
                        break
                    }
                    consistency=confirmObservation ? "changing" : "initial"
                    previous=nodes
                }
            }
            let renderer=model.renderer
            var frame: (data:Data,width:Int,height:Int)?
            if imageAllowed && !asleep && (progress.wantsImage || nodes.isEmpty || consistency=="changing") {
                frame=await Task.detached { renderer.latestJPEG() }.value
            }
            if width != model.videoWidth || height != model.videoHeight { continue }
            confirmObservation=false
            let jpeg=frame?.data
            let frameSize=frame.map { "\nScreenshot: \($0.width) × \($0.height) pixels. Coordinates in point/swipe are normalized 0–1000 across the full frame." } ?? ""
            try check(session)
            let previousResult = progress.actionPending == true
                ? "The previous action may have executed. Observe the current screen before repeating it."
                : progress.toolResult
            let currentTask = "Task: \(turn.instruction)\(skillPrompt)"
            let wakePlan = asleep && enabled.contains(.display) && enabled.contains(.swipe) && progress.step < limit
                ? "\nWake and dismiss swipe lock in one request when needed: "+AIControlMove.wakeSequence : ""
            let observation = "\nRemaining action steps: \(limit - progress.step + 1)\nAvailable actions:\n\(catalog)\nWakefulness: \(wakefulness)\(wakePlan)\nPhysical display off was requested by the app: \(model.remoteScreenOff)\nUIAutomator consistency: \(consistency)\nScreen stream: \(width) × \(height) pixels\nFrame attached: \(jpeg != nil)\(frameSize)\nImages enabled: \(imageAllowed)\nRecent actions: \(progress.actions.suffix(5).joined(separator: ", "))\nLatest tool result: \(previousResult)\nUI nodes: "
            let remaining = AIObservationBudget.availableBytes(prefix: currentTask + observation,
                system: AIControlMove.instructions, model: modelOptions, sendsImage: jpeg != nil)
            let context = AIConversationContext.prompt(conversation,budget:remaining / 3)
            let prefix = currentTask + context + observation
            let screen = try AIObservationBudget.encode(nodes, prefix: prefix, system: AIControlMove.instructions,
                                                        model: modelOptions, sendsImage: jpeg != nil)
            let prompt = prefix + screen
            status=L("正在向模型请求下一步…","Asking the model for the next action…")
            let move: AIControlMove
            do {
                move=try await requestMove(provider:provider,modelName:choice.model,prompt:prompt,jpeg:jpeg,
                    turn:turn.id,sessionID:sessionID,step:progress.step,attempt:1,diagnostics:settings.diagnosticsEnabled==true)
            } catch let reason as AIControlMove.ReplyError {
                try check(session)
                status=taskError(reason)+L("正在重试这一步…"," Retrying this step…")
                update(turn.id) { $0.activity.append(status) }
                move=try await requestMove(provider:provider,modelName:choice.model,prompt:prompt,jpeg:jpeg,
                    turn:turn.id,sessionID:sessionID,step:progress.step,attempt:2,diagnostics:settings.diagnosticsEnabled==true,repair:reason)
            }
            let isSequence=move.action == .sequence
            let actions=move.actions.flatMap { isSequence ? $0 : nil } ?? [move]
            if isSequence {
                guard actions.allSatisfy({ action in
                    if action.action == .mcp { return action.tool.flatMap { tools[$0] } != nil }
                    return enabled.contains { $0.rawValue==action.action.rawValue }
                }) else { throw AIControlFailure.toolDisabled }
            }
            var sequenceResults: [String] = []
            var sequenceStopped=false
            var plannedNavigation: Set<String> = []
            var lastActionEnd=DispatchTime.now().uptimeNanoseconds
            for (index,move) in actions.enumerated() {
                let delay = isSequence ? UInt64(move.delayMs ?? 0) * 1_000_000 : 0
                let deadline=lastActionEnd+delay, now=DispatchTime.now().uptimeNanoseconds
                if now < deadline { try await Task.sleep(nanoseconds:deadline-now) }
                let liveLimit=stepLimit
                guard progress.step<=liveLimit else { throw AIControlFailure.tooManySteps(liveLimit) }
                try check(session)
                let touchAfterWake=wakePending && [.tap,.point,.swipe].contains(move.action)
                if touchAfterWake {
                    try await waitForInteractiveDisplay(session)
                    wakePending=false
                }
                if [.tap,.point,.swipe].contains(move.action) && (width != model.videoWidth || height != model.videoHeight) {
                    progress.step += 1
                    update(turn.id) { $0.progress=progress }
                    if isSequence {
                        sequenceResults.append("Screen dimensions changed. Recheck the current UI before using coordinates.")
                        sequenceStopped=true
                        break
                    }
                    continue observe
                }
                let tapNode=move.action == .tap ? nodes.first(where: { $0.id==move.node }) : nil
                if index > 0, move.action == .tap {
                    let delivered=await Task.detached { session.waitForControlDelivery() }.value
                    try check(session)
                    guard delivered else { throw AIControlFailure.unreadable }
                    let current=await Task.detached {
                        (try? AIControlHierarchy.parse(session.readControlHierarchy())) ?? []
                    }.value
                    try check(session)
                    guard let tapNode,width==model.videoWidth,height==model.videoHeight,
                          current.filter({ tapNode.matchesTarget($0) }).count==1 else {
                        progress.step += 1
                        sequenceResults.append("The next tap target moved, changed or is ambiguous. Inspect the current UI.")
                        sequenceStopped=true
                        break
                    }
                }
                if let tool = AIControlTool(rawValue: move.action.rawValue),
                   !enabled.contains(tool) { throw AIControlFailure.toolDisabled }
                if [.tap,.point,.swipe,.text,.openSettings].contains(move.action) {
                    let target=[move.node,move.x,move.y,move.toX,move.toY].map { String($0 ?? -1) }.joined(separator:",")
                    let nodeKey=nodes.map { "\($0.resource):\($0.text):\($0.x):\($0.y)" }.joined(separator:"|")
                    let key=move.action.rawValue+target+(move.text ?? "")+(move.page ?? "")+"\n"+nodeKey
                    if plannedNavigation.insert(key).inserted {
                        let count=navigationAttempts[key,default:0]
                        navigationAttempts[key]=count+1
                        if count>=2 {
                            if count>=3 { throw AIControlFailure.stalled }
                            progress.step += 1
                            progress.toolResult="The same navigation action was blocked because it already tried twice on this unchanged UI. Choose a different visible route or finish with the blocker."
                            update(turn.id) { $0.progress=progress }
                            if isSequence {
                                sequenceResults.append(progress.toolResult)
                                sequenceStopped=true
                                break
                            }
                            continue observe
                        }
                    }
                }
                var activity=describe(move,nodes:nodes,tools:tools)
                if let activity { status=L("正在","Running: ") + activity }
                progress.step += 1
                progress.wantsImage = false
                progress.actionPending = true
                confirmObservation=true
                progress.toolResult = ""
                let actionRecord: String
                switch move.action {
                case .display: actionRecord = move.on == true ? "display(on)" : "display(off)"
                case .openSettings: actionRecord = "open_settings(" + (move.page == "storage" ? "storage" : "main") + ")"
                default: actionRecord = move.action.rawValue
                }
                progress.actions.append(actionRecord)
                if progress.actions.count>5 { progress.actions.removeFirst() }
                update(turn.id) { $0.progress=progress }
                switch move.action {
                case .sequence:
                    throw AIControlFailure.invalidAction
                case .done:
                    return move.text ?? L("任务已结束。","Task finished.")
                case .image:
                    guard imageAllowed, isSequence || jpeg == nil else { throw AIControlFailure.imageUnavailable }
                    progress.wantsImage = true
                case .tap:
                    guard let node=tapNode else { throw AIControlFailure.unreadable }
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
                    if touchAfterWake,move.action == .swipe,let x=move.x,let y=move.y,let toX=move.toX,let toY=move.toY {
                        try await Task.detached { try session.swipeOnDevice(x:x,y:y,toX:toX,toY:toY,landscape:width>height) }.value
                    } else {
                        try await gesture(move,width:width,height:height,session:session)
                    }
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
                    wakePending=on
                    if on {
                        await Task.detached { try? session.requestAndroidWake() }.value
                        try check(session)
                    }
                    progress.toolResult = on ? "Display-on command sent." : "Display-off command sent."
                case .power:
                    model.pressRemotePowerKey()
                    wakePending=asleep
                    progress.toolResult = "One power-key press sent. Check wakefulness before any next action."
                case .searchWeb:
                    guard case .object(let args)=move.arguments,case .string(let engine)=args["engine"],
                          case .string(let query)=args["query"] else { throw AIControlFailure.invalidAction }
                    do { try await Task.detached { try session.searchWeb(engine:engine,query:query) }.value }
                    catch {
                        try check(session)
                        activity=L("打开搜索结果失败","Could not open search results")
                        progress.toolResult="Android could not open the requested search results. Use a different route."
                        sequenceStopped=true
                    }
                case .openSettings:
                    guard let page=move.page,["main","storage"].contains(page) else { throw AIControlFailure.invalidAction }
                    do { try await Task.detached { try session.openControlSettings(storage:page=="storage") }.value }
                    catch {
                        try check(session)
                        activity=L("设置页面无法打开","Settings page unavailable")
                        progress.toolResult="This Android build could not open that Settings page directly. Use a different route."
                        sequenceStopped=true
                    }
                case .location:
                    if let cityObservation { progress.toolResult=cityObservation }
                    else if settings.city?.isEmpty == false { progress.toolResult=try local.run(.location,arguments:move.arguments) }
                    else {
                        status=L("正在获取所在城市…","Getting the current city…")
                        let result=await AICityLocation().read()
                        try check(session)
                        switch result {
                        case .city(let city): progress.toolResult=try AILocalTools.cityObservation(city,source:"Approximate city of the controlling device")
                        case .denied: progress.toolResult=try AILocalTools.cityObservation(nil,source:"Location permission was not granted. Ask the user for their city.")
                        case .unavailable: progress.toolResult=try AILocalTools.cityObservation(nil,source:"The controlling device could not determine a city. Ask the user.")
                        }
                        cityObservation=progress.toolResult
                    }
                case .currentTime,.calculate,.listFiles,.readFile,.writeFile:
                    guard let tool=AIControlTool(rawValue:move.action.rawValue) else { throw AIControlFailure.invalidAction }
                    do { progress.toolResult=try local.run(tool,arguments:move.arguments) }
                    catch {
                        activity=L("本机工具执行失败","Local tool failed")
                        progress.toolResult=(error as? AILocalTools.Failure)?.rawValue ?? "Could not access the requested workspace file."
                        sequenceStopped=true
                    }
                case .vibrate:
                    guard let duration = move.durationMs else { throw AIControlFailure.unreadable }
                    do { try await Task.detached { try session.vibrateForAI(milliseconds: duration) }.value }
                    catch AIControlFailure.toolFailed {
                        activity = L("远端震动不可用","Remote vibration unavailable")
                        progress.toolResult = "The remote Android vibrator could not be used."
                        sequenceStopped=true
                    }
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
                    guard approved else {
                        activity = L("已拒绝 MCP 调用","MCP call declined")
                        progress.toolResult = "The user declined the MCP call."
                        sequenceStopped=true
                        break
                    }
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
                        progress.toolResult = try AIMCPClient.output(output)
                    } catch {
                        try check(session)
                        activity = L("MCP 调用失败","MCP call failed")
                        progress.toolResult = "The MCP operation failed. It may have executed. Do not retry automatically."
                        sequenceStopped=true
                    }
                }
                lastActionEnd = DispatchTime.now().uptimeNanoseconds
                progress.actionPending = false
                try check(session)
                update(turn.id) {
                    $0.progress=progress
                    if let activity {
                        let group = isSequence ? L("合并操作","Batch")+" \(index+1)/\(actions.count) · " : ""
                        $0.activity.append(group+activity)
                    }
                }
                if isSequence,!progress.toolResult.isEmpty { sequenceResults.append(actionRecord+": "+progress.toolResult) }
                if isSequence && sequenceStopped { break }
                if index < actions.count - 1 { continue }
                if asleep && wakePending && (move.action == .power || move.action == .display) {
                    try await waitForInteractiveDisplay(session)
                }
            }
            if isSequence {
                let summary=sequenceStopped ? "The sequence stopped before running any remaining actions." : "The planned actions were dispatched."
                progress.toolResult=([summary,"Inspect the current state before repeating any action."]+sequenceResults).joined(separator:"\n")
                update(turn.id) { $0.progress=progress }
            }
        }
    }

    @MainActor private func requestMove(provider:AIProvider,modelName:String,prompt:String,jpeg:Data?,
        turn:UUID,sessionID:UUID,step:Int,attempt:Int,diagnostics:Bool,repair:AIControlMove.ReplyError?=nil) async throws -> AIControlMove {
        let system=AIControlMove.instructions+(repair.map { AIControlMove.repairInstruction+" "+$0.rawValue } ?? "")
        let started=Date()
        var reply: AIModelReply?
        var result: String?
        defer {
            if diagnostics {
                let record=AITrayHistory.Trace(turn:turn,time:started,step:step,attempt:attempt,model:modelName,
                    system:AITrayHistory.traceText(system,limit:8_000),prompt:AITrayHistory.traceText(prompt,limit:12_000),
                    image:jpeg != nil,elapsed:Date().timeIntervalSince(started),reply:AITrayHistory.traceText(reply?.text ?? "",limit:12_000),
                    reason:reply?.finishReason,usage:reply?.usage,result:result)
                do { try AITrayHistory.record(record,profile:conversationProfile,session:sessionID) }
                catch { status=L("诊断明细无法保存。","Could not save AI diagnostics.") }
            }
        }
        do {
            let response=try await AIModelClient.request(provider:provider,model:modelName,system:system,text:prompt,jpeg:jpeg)
            reply=response
            if activeTurn==turn {
                update(turn) {
                    var totals=$0.usage ?? AIModelUsage()
                    totals.add(response.usage);$0.usage=totals
                    if !response.usage.isComplete { $0.usageIncomplete=true }
                }
            }
            do { return try AIControlMove.parseReply(response.text) }
            catch let reason as AIControlMove.ReplyError {
                if response.finishReason == "length" || response.finishReason == "max_tokens" { throw AIControlFailure.truncatedReply }
                throw reason
            }
        } catch {
            result=taskError(error)
            throw error
        }
    }

    private func describe(_ move:AIControlMove,nodes:[AIControlNode],tools:[String:(AIMCPServer,AIMCPTool)]) -> String? {
        switch move.action {
        case .tap:
            guard let node=nodes.first(where:{$0.id==move.node}) else { return L("点击控件","Tap UI element") }
            let label=node.text.isEmpty ? node.resource.split(separator:"/").last.map(String.init) ?? "" : node.text
            return label.isEmpty ? L("点击控件","Tap UI element") : L("点击「","Tap “") + String(label.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60)) + L("」","”")
        case .point: return L("点击画面上的位置","Tap a position on the screen")
        case .swipe:
            guard let x=move.x,let y=move.y,let toX=move.toX,let toY=move.toY,
                  [x,y,toX,toY].allSatisfy({ (0...1000).contains($0) }) else { return nil }
            let dx=toX-x,dy=toY-y
            if abs(dx)>abs(dy) { return dx>0 ? L("向右滑动","Swipe right") : L("向左滑动","Swipe left") }
            return dy>0 ? L("向下滑动","Swipe down") : L("向上滑动","Swipe up")
        case .back: return L("返回上一页","Go back")
        case .home: return L("返回 Android 主页","Open Android Home")
        case .text: return L("输入文字","Enter text")
        case .key:
            let names=(move.modifiers ?? []) + [move.key ?? ""]
            return L("按键 ","Press ") + String(names.map { $0.uppercased() }.joined(separator:"+").prefix(60))
        case .rotate: return move.direction=="right" ? L("向右旋转","Rotate right") : L("向左旋转","Rotate left")
        case .display: return move.on==true ? L("发送亮屏指令","Send a wake-screen command") : L("发送息屏指令","Send a screen-off command")
        case .power: return L("短按远端电源键","Press the remote power button")
        case .currentTime: return L("读取当前日期时间","Read current date and time")
        case .location: return L("读取所在城市","Read configured city")
        case .calculate: return L("计算数值","Calculate a value")
        case .listFiles: return L("列出工作区文件","List workspace files")
        case .readFile: return L("读取工作区文件","Read a workspace file")
        case .writeFile: return L("写入工作区文件","Write a workspace file")
        case .searchWeb: return L("打开网页搜索结果","Open web search results")
        case .openSettings: return move.page=="storage" ? L("打开存储设置","Open Storage settings") : L("打开系统设置","Open system settings")
        case .vibrate: return L("请求远端震动","Request remote vibration")
        case .image: return L("读取投屏画面","Read a video frame")
        case .mcp:
            guard let id=move.tool,let (server,tool)=tools[id] else { return nil }
            return L("调用 ","Call ") + server.name + " / " + tool.name
        case .done,.sequence: return nil
        }
    }

    @MainActor private func check(_ session: ScrcpySession) throws {
        try Task.checkCancellation()
        guard model.aiSession === session else { throw AIControlFailure.disconnected }
    }

    @MainActor private func waitForInteractiveDisplay(_ session: ScrcpySession) async throws {
        status=L("正在等待远端屏幕就绪…","Waiting for the remote display…")
        let ready=await Task.detached { (try? session.awaitInteractiveDisplay()) == true }.value
        try check(session)
        guard ready else { throw AIControlFailure.displayNotReady }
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
        if let reason=error as? AIControlMove.ReplyError {
            switch reason {
            case .oversized: return L("模型回复超过 8192 字节。","The model reply exceeded 8192 bytes.")
            case .malformed: return L("模型未返回单个有效的 JSON 对象。","Expected one valid JSON object.")
            case .fields: return L("模型返回的操作名或字段类型有误。","Invalid action name or field type.")
            case .arguments: return L("模型返回的参数或操作顺序不符合要求。","Invalid action parameters or sequence.")
            }
        }
        switch error as? AIControlFailure {
        case .disconnected: return L("远控已断开，任务停止。","The remote session ended. Task stopped.")
        case .unreadable: return L("当前界面无法完成这个动作。","The current screen could not be used for this action.")
        case .displayNotReady: return L("远端屏幕还未就绪，已暂停后续操作。","The remote display was not ready. Remaining actions were paused.")
        case .invalidAction: return L("模型没有返回有效的操作。","The model did not return a valid action.")
        case .truncatedReply: return L("模型回复因输出上限被截断，请检查模型的输出上限后重试。",
                                       "The output limit truncated the reply. Check the model's output limit and retry.")
        case .stalled: return L("界面没有变化，已停止重复操作。","The screen did not change. Repeated actions were stopped.")
        case .imageUnavailable: return L("界面信息不足，当前模型或连接无法提供图像。","More screen detail is needed, but image input is unavailable.")
        case .tooManySteps: return L("已达到单次任务的步数上限。","The task reached its step limit.")
        case .toolDisabled: return L("模型请求了未启用的工具。","The model requested a disabled tool.")
        case .toolFailed: return L("远端工具执行失败。","The Android tool failed.")
        case nil: return aiErrorMessage(error)
        }
    }
}
