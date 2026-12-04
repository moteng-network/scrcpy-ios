import SwiftUI
import ScrcpyCore

enum ZoomCommand { case zoomIn, zoomOut, fit, actual }

struct RemoteCanvas: UIViewRepresentable {
    @ObservedObject var model: AppModel
    func makeUIView(context: Context) -> CanvasView {
        let view = CanvasView(model: model)
        model.cancelInput = { [weak view] in view?.cancelAll() }
        model.zoomCommand = { [weak view] in view?.applyZoom($0) }
        return view
    }
    func updateUIView(_ view: CanvasView, context: Context) { view.width = model.videoWidth; view.height = model.videoHeight; view.surfaceAccessibility.accessibilityValue = "\(view.width)x\(view.height)"; view.setNeedsLayout() }
    static func dismantleUIView(_ view: CanvasView, coordinator: ()) { view.teardown() }
}

final class CanvasView: UIView, UIKeyInput {
    private weak var model: AppModel?
    private let display: VideoRenderer
    private let zoomMap: ZoomMap
    lazy var surfaceAccessibility = UIAccessibilityElement(accessibilityContainer: self)
    var width: Int, height: Int
    private struct Finger { var id: UInt64; var start: CGPoint; var point: CGPoint; var edge: Int?; var sent = false; var handled = false }
    private var fingers: [ObjectIdentifier: Finger] = [:], nextID: UInt64 = 0
    private var zoom: CGFloat = 1.0, pan: CGPoint = .zero
    private let emptyKeyboard = UIView(frame: .zero)
    override var inputView: UIView? { emptyKeyboard }
    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    init(model: AppModel) {
        self.model = model
        display = model.renderer
        zoomMap = ZoomMap(video: model.renderer.overview)
        width = model.videoWidth
        height = model.videoHeight
        super.init(frame: .zero)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        layer.addSublayer(display.layer)
        surfaceAccessibility.accessibilityIdentifier = "remoteSurface"
        surfaceAccessibility.accessibilityLabel = L("远控屏幕", "Remote screen")
        addSubview(zoomMap)
        accessibilityElements = [surfaceAccessibility, zoomMap]
        zoomMap.onPreviewVisible = { [weak display] visible in display?.setOverviewVisible(visible) }
        zoomMap.onLocate = { [weak self] point in self?.locateViewport(point) }
        zoomMap.onScale = { [weak self] factor in self?.scaleViewport(factor) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        pan = clampPan(pan)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display.layer.frame = displayedRect
        CATransaction.commit()
        surfaceAccessibility.accessibilityFrameInContainerSpace = bounds
        updateZoomLabel()
        zoomMap.frame = bounds
        zoomMap.update(content: displayedRect, source: CGSize(width: width, height: height),
                       enabled: model?.ready == true && model?.pipActive == false)
    }

    func teardown() {
        cancelAll()
        display.setOverviewVisible(false)
    }

    private func locateViewport(_ point: CGPoint) {
        cancelAll()
        pan = clampPan(CGPoint(x: (0.5 - point.x) * displayedRect.width,
                               y: (0.5 - point.y) * displayedRect.height))
        setNeedsLayout()
    }

    private func scaleViewport(_ factor: CGFloat) {
        cancelAll()
        let next = max(1, min(maxZoom, zoom * factor))
        pan = CGPoint(x: pan.x * next / zoom, y: pan.y * next / zoom)
        zoom = next
        pan = clampPan(pan)
        setNeedsLayout()
    }
    // 适应屏幕（fit）时一个远端像素对应的本机点数。
    private var fitScale: CGFloat { min(bounds.width / CGFloat(max(width,1)), bounds.height / CGFloat(max(height,1))) }
    private var screenScale: CGFloat { window?.screen.scale ?? UIScreen.main.scale }
    private var denom: CGFloat { fitScale * screenScale }
    private var minZoom: CGFloat { denom > 0 ? min(1, 1 / denom) : 1 }
    private var maxZoom: CGFloat { max(6, denom > 0 ? 1 / denom : 6) } // 100% 可能高于 6 倍，放大不能反向缩小
    private var fitRect: CGRect {
        let s = fitScale
        return CGRect(x: (bounds.width - CGFloat(width) * s) / 2, y: (bounds.height - CGFloat(height) * s) / 2, width: CGFloat(width) * s, height: CGFloat(height) * s)
    }
    // 缩放与平移后的实际显示矩形：层 frame 与触摸映射共用，保证画面和坐标一致。
    private var displayedRect: CGRect {
        let base = fitRect
        let scaled = CGRect(x: base.midX - base.width * zoom / 2, y: base.midY - base.height * zoom / 2, width: base.width * zoom, height: base.height * zoom)
        return scaled.offsetBy(dx: pan.x, dy: pan.y)
    }
    private func clampPan(_ p: CGPoint) -> CGPoint {
        let base = fitRect, w = base.width * zoom, h = base.height * zoom
        let maxX = max(0, (w - bounds.width) / 2), maxY = max(0, (h - bounds.height) / 2)
        return CGPoint(x: min(maxX, max(-maxX, p.x)), y: min(maxY, max(-maxY, p.y)))
    }
    func applyZoom(_ command: ZoomCommand) {
        cancelAll() // 缩放前释放已有触点，避免坐标映射改变后残留触点误触远端
        switch command {
        case .fit: zoom = 1; pan = .zero
        case .actual: zoom = denom > 0 ? 1 / denom : 1; pan = .zero
        case .zoomIn: zoom = min(maxZoom, zoom * 1.25)
        case .zoomOut: zoom = max(minZoom, zoom / 1.25)
        }
        pan = clampPan(pan); setNeedsLayout(); updateZoomLabel()
    }
    private func updateZoomLabel() {
        guard fitScale > 0 else { return }
        let percent = Int((fitScale * screenScale * zoom * 100).rounded())
        if percent != model?.zoomPercent { model?.zoomPercent = percent }
    }
    private func emit(_ action: UInt8, _ finger: Finger, point: CGPoint? = nil) {
        let p = point ?? finger.point, frame = displayedRect; guard frame.width > 0 && frame.height > 0 else { return }
        let x = min(width - 1, max(0, Int((p.x - frame.minX) * CGFloat(width) / frame.width)))
        let y = min(height - 1, max(0, Int((p.y - frame.minY) * CGFloat(height) / frame.height)))
        model?.touch(action, pointer: finger.id, x: x, y: y, pressure: action == 1 ? 0 : 1)
    }
    private func edge(_ point: CGPoint) -> Int? {
        let frame = displayedRect
        let distances = [abs(point.x-frame.minX),abs(point.x-frame.maxX),abs(point.y-frame.maxY),abs(point.y-frame.minY)]
        let candidates = [point.x <= frame.minX+28, point.x >= frame.maxX-28, point.y >= frame.maxY-28, point.y <= frame.minY+28]
        return (0..<4).filter { candidates[$0] }.min { distances[$0] < distances[$1] }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        becomeFirstResponder()
        let content = displayedRect
        if touches.contains(where: { content.contains($0.location(in: self)) }) {
            zoomMap.remoteTouchBegan()
        }
        for touch in touches {
            let point = touch.location(in: self); var finger = Finger(id: nextID, start: point, point: point, edge: edge(point)); nextID &+= 1
            if !fingers.isEmpty {
                for (id, var other) in fingers where !other.handled {
                    if !other.sent && displayedRect.contains(other.start) {
                        emit(0, other, point: other.start)
                        other.sent = true
                    }
                    other.edge = nil
                    fingers[id] = other
                }
                finger.edge = nil
            }
            if finger.edge == nil && displayedRect.contains(point) { emit(0,finger); finger.sent = true }
            fingers[ObjectIdentifier(touch)] = finger
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch); guard var finger = fingers[id] else { continue }; finger.point = touch.location(in: self)
            if !finger.handled {
                if let edge = finger.edge {
                    let dx = finger.point.x - finger.start.x, dy = finger.point.y - finger.start.y, frame = displayedRect
                    let inward = [dx, -dx, -dy, dy][edge], cross = edge < 2 ? abs(dy) : abs(dx)
                    let crossed = [finger.point.x >= frame.minX+10, finger.point.x <= frame.maxX-10, finger.point.y <= frame.maxY-10, finger.point.y >= frame.minY+10][edge]
                    if inward >= 22 && inward > cross * 1.15 && crossed {
                        if finger.sent { emit(1,finger) }; finger.handled = true; model?.navigate(edge)
                    } else if hypot(dx,dy) > 14 && (inward < 0 || cross > max(inward,1) * 1.5) {
                        finger.edge = nil
                        if displayedRect.contains(finger.start) { emit(0,finger,point:finger.start); finger.sent = true }
                    }
                }
                if finger.sent && !finger.handled { emit(2,finger) }
            }
            fingers[id] = finger
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard var finger = fingers.removeValue(forKey: id) else { continue }
            if finger.handled { continue }
            finger.point = touch.location(in: self)
            if !finger.sent && displayedRect.contains(finger.start) { emit(0,finger,point:finger.start); finger.sent = true }
            if finger.sent { emit(1,finger) }
        }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelAll() }
    func cancelAll() {
        let active = fingers.values; fingers.removeAll()
        for finger in active where finger.sent && !finger.handled { emit(1,finger) }
    }
    func insertText(_ text: String) { for char in text { if let stroke = KeyStroke.character(char) { model?.key(stroke.code,meta:stroke.meta) } else { model?.text(String(char)) } } }
    func deleteBackward() { model?.key(67) }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key else { continue }; let hid = Int(key.keyCode.rawValue)
            var code: UInt32?
            if (4...29).contains(hid) { code = UInt32(29+hid-4) }
            else if (30...38).contains(hid) { code = UInt32(8+hid-30) }
            else if (58...69).contains(hid) { code = UInt32(131+hid-58) }
            else { code = [39:7,40:66,41:111,42:67,43:61,44:62,45:69,46:70,47:71,48:72,49:73,51:74,52:75,53:68,54:55,55:56,56:76,74:122,75:92,76:112,77:123,78:93,79:22,80:21,81:20,82:19][hid].map(UInt32.init) }
            if let code {
                var meta: UInt32 = 0
                if key.modifierFlags.contains(.control) { meta |= 0x3000 }; if key.modifierFlags.contains(.alternate) { meta |= 0x12 }; if key.modifierFlags.contains(.shift) { meta |= 0x41 }; if key.modifierFlags.contains(.command) { meta |= 0x30000 }
                model?.key(code,meta:meta); handled = true
            }
        }
        if !handled { super.pressesBegan(presses,with:event) }
    }
}
