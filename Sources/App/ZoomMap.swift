import UIKit
import AVFoundation

/// A second presentation of the decoded frame, with the main canvas's crop drawn over it.
final class ZoomMap: UIView {
    var onLocate: ((CGPoint) -> Void)?
    var onScale: ((CGFloat) -> Void)?
    var onPreviewVisible: ((Bool) -> Void)?

    private let accent = UIColor(red: 0.94, green: 0.78, blue: 0.47, alpha: 1)
    private let panel = UIView()
    private let header = DragHeader(image: UIImage(systemName: "line.3.horizontal"))
    private let pin = UIButton(type: .system)
    private let close = UIButton(type: .system)
    private let handle = UIButton(type: .system)
    private let preview = UIView()
    private let resizeGrip = UIView()
    private let resizeEdge = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let outsideTap = OutsideTapObserver()
    private let video: AVSampleBufferDisplayLayer
    private var target = CGRect.zero
    private var imageSize = CGSize.zero
    private var sourceSize = CGSize.zero
    private var baseScale: CGFloat = 1
    private var scaleLimit: CGFloat = 2
    private var panelScale = CGFloat(UserDefaults.standard.object(forKey: "controls.map.scale") as? Double ?? 1)
    private var resizeStart = CGSize.zero
    private var resizeStartScale: CGFloat = 1
    private var placement = CGPoint(x: 0, y: 1)
    private var dragStart = CGPoint.zero
    private var grabOffset = CGPoint.zero
    private var collapsed = false
    private var pinned = UserDefaults.standard.object(forKey: "controls.map.pinned") as? Bool ?? true
    private var available = false
    private var showingVideo = false
    private var handleOnRight = UserDefaults.standard.bool(forKey: "controls.map.right")
    private var handleHeight = UserDefaults.standard.object(forKey: "controls.map.handleY") as? Double ?? 1
    private var handleStartY: CGFloat = 0

    init(video: AVSampleBufferDisplayLayer) {
        self.video = video
        super.init(frame: .zero)
        isHidden = true
        panel.backgroundColor = UIColor(red: 0.14, green: 0.13, blue: 0.11, alpha: 0.96)
        panel.layer.cornerRadius = 10
        panel.layer.borderWidth = 1
        panel.layer.borderColor = accent.cgColor
        addSubview(panel)

        header.tintColor = accent
        header.contentMode = .left
        header.isUserInteractionEnabled = true
        header.isAccessibilityElement = true
        header.accessibilityIdentifier = "zoomMapDrag"
        header.onStart = { [weak self] in
            guard let self else { return }
            self.dragStart = self.placement
        }
        header.onMove = { [weak self] shift in self?.movePanel(by: shift) }
        panel.addSubview(header)
        configure(pin, symbol: "pin.fill", id: "zoomMapPin")
        pin.addTarget(self, action: #selector(togglePin), for: .touchUpInside)
        panel.addSubview(pin)
        configure(close, symbol: "minus", id: "zoomMapCollapse")
        close.addTarget(self, action: #selector(collapse), for: .touchUpInside)
        panel.addSubview(close)

        preview.clipsToBounds = true
        preview.backgroundColor = .black
        preview.layer.addSublayer(video)
        outline.strokeColor = accent.cgColor
        outline.fillColor = UIColor.clear.cgColor
        outline.lineWidth = 2
        outline.shadowColor = UIColor.black.cgColor
        outline.shadowOpacity = 1
        outline.shadowRadius = 2
        outline.shadowOffset = .zero
        preview.layer.addSublayer(outline)
        preview.accessibilityIdentifier = "zoomMapViewport"
        preview.isAccessibilityElement = true
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(scalePreview(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(moveViewport(_:)))
        pan.maximumNumberOfTouches = 1
        let tap = UITapGestureRecognizer(target: self, action: #selector(recenter(_:)))
        tap.require(toFail: pan)
        tap.require(toFail: pinch)
        preview.addGestureRecognizer(tap)
        preview.addGestureRecognizer(pan)
        preview.addGestureRecognizer(pinch)
        panel.addSubview(preview)

        resizeGrip.isAccessibilityElement = true
        resizeGrip.accessibilityIdentifier = "zoomMapResize"
        resizeEdge.strokeColor = accent.cgColor
        resizeEdge.fillColor = UIColor.clear.cgColor
        resizeEdge.lineWidth = 2
        resizeEdge.lineCap = .round
        let edge = UIBezierPath()
        edge.move(to: CGPoint(x: 6, y: 24))
        edge.addLine(to: CGPoint(x: 17, y: 24))
        edge.addQuadCurve(to: CGPoint(x: 24, y: 17), controlPoint: CGPoint(x: 24, y: 24))
        edge.addLine(to: CGPoint(x: 24, y: 6))
        resizeEdge.path = edge.cgPath
        resizeGrip.layer.addSublayer(resizeEdge)
        resizeGrip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(resizePanel(_:))))
        panel.addSubview(resizeGrip)

        configure(handle, symbol: "map", id: "zoomMapExpand")
        handle.backgroundColor = panel.backgroundColor
        handle.layer.cornerRadius = 10
        handle.layer.borderColor = accent.cgColor
        handle.layer.borderWidth = 1
        handle.addTarget(self, action: #selector(expand), for: .touchUpInside)
        handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(moveHandle(_:))))
        addSubview(handle)
        outsideTap.outside = { [weak self] in self?.collapse() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        outsideTap.attach(window)
        outsideTap.excluded = window.map { [panel.convert(panel.bounds, to: $0)] } ?? []
    }

    private func configure(_ button: UIButton, symbol: String, id: String) {
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
        button.tintColor = accent
        button.accessibilityIdentifier = id
    }

    func update(content: CGRect, source: CGSize, enabled: Bool) {
        let overflow = content.width > bounds.width + 1 || content.height > bounds.height + 1
        if enabled && !overflow { collapsed = false }
        available = enabled && overflow && !bounds.isEmpty && source.width > 0 && source.height > 0
        if available {
            let overlap = bounds.intersection(content)
            target = CGRect(x: (overlap.minX - content.minX) / content.width,
                            y: (overlap.minY - content.minY) / content.height,
                            width: overlap.width / content.width, height: overlap.height / content.height)
            sourceSize = source
            baseScale = min(min(138, bounds.width * 0.34) / source.width,
                            min(144, max(48, bounds.height * 0.36 - 36)) / source.height)
            scaleLimit = min(2, max(1, bounds.width - 24) / (source.width * baseScale),
                             max(1, bounds.height - 56) / (source.height * baseScale))
        }
        header.accessibilityLabel = L("移动地图", "Move overview")
        refreshPin()
        close.accessibilityLabel = L("收起地图", "Collapse overview")
        handle.accessibilityLabel = L("展开地图", "Show overview")
        resizeGrip.accessibilityLabel = L("调整地图大小", "Resize overview")
        preview.accessibilityLabel = L("地图视野", "Overview viewport")
        preview.accessibilityValue = "\(Int((target.midX * 100).rounded())),\(Int((target.midY * 100).rounded()))"
        refreshVisibility()
        arrange()
    }

    private func refreshVisibility() {
        isHidden = !available
        accessibilityElementsHidden = !available
        panel.isHidden = collapsed
        panel.accessibilityElementsHidden = collapsed
        handle.isHidden = !collapsed
        handle.accessibilityElementsHidden = !collapsed
        let show = available && !collapsed
        outsideTap.enabled = show && !pinned
        if show != showingVideo {
            showingVideo = show
            onPreviewVisible?(show)
        }
    }

    private var travel: CGSize {
        CGSize(width: max(0, bounds.width - panel.bounds.width - 16),
               height: max(0, bounds.height - panel.bounds.height - 16))
    }

    private func arrange() {
        let scale = baseScale * min(panelScale, scaleLimit)
        imageSize = CGSize(width: max(1, (sourceSize.width * scale).rounded()),
                           height: max(1, (sourceSize.height * scale).rounded()))
        let wide = max(88, imageSize.width + 8)
        panel.bounds.size = CGSize(width: wide, height: imageSize.height + 40)
        panel.frame.origin = CGPoint(x: 8 + placement.x * travel.width, y: 8 + placement.y * travel.height)
        header.frame = CGRect(x: 9, y: 0, width: wide - 65, height: 36)
        pin.frame = CGRect(x: wide - 56, y: 0, width: 28, height: 36)
        close.frame = CGRect(x: wide - 28, y: 0, width: 28, height: 36)
        preview.frame = CGRect(x: (wide - imageSize.width) / 2, y: 36, width: imageSize.width, height: imageSize.height)
        resizeGrip.frame = CGRect(x: wide - 27, y: panel.bounds.height - 27, width: 27, height: 27)
        outsideTap.excluded = window.map { [panel.convert(panel.bounds, to: $0)] } ?? []
        arrangeHandle()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.frame = preview.bounds
        outline.path = UIBezierPath(rect: marker.insetBy(dx: 1, dy: 1)).cgPath
        CATransaction.commit()
    }

    private var handleTravel: CGFloat { max(0, bounds.height - 44) }

    private func arrangeHandle() {
        let width = FloatingTray.handleWidth
        let x = handleOnRight ? max(0, bounds.width - width) : 0
        handle.layer.maskedCorners = handleOnRight
            ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        handle.frame = CGRect(x: x, y: CGFloat(handleHeight) * handleTravel, width: width, height: 44)
    }

    @objc private func moveHandle(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began { handleStartY = handle.frame.minY }
        if gesture.state == .began || gesture.state == .changed || gesture.state == .ended {
            let x = gesture.location(in: self).x
            if x < bounds.width * 0.35 { handleOnRight = false }
            if x > bounds.width * 0.65 { handleOnRight = true }
            if handleTravel > 0 {
                let top = handleStartY + gesture.translation(in: self).y
                handleHeight = Double(min(1, max(0, top / handleTravel)))
            }
            arrangeHandle()
        }
        if gesture.state == .ended || gesture.state == .cancelled {
            UserDefaults.standard.set(handleOnRight, forKey: "controls.map.right")
            UserDefaults.standard.set(handleHeight, forKey: "controls.map.handleY")
        }
    }

    private var marker: CGRect {
        CGRect(x: target.minX * imageSize.width, y: target.minY * imageSize.height,
               width: target.width * imageSize.width, height: target.height * imageSize.height)
    }

    // Let main-canvas touches pass through all the space around the window.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    // Preview touches are handled by its gestures and must not bubble to the remote canvas.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    @objc private func collapse() { collapsed = true; refreshVisibility() }
    @objc private func expand() { collapsed = false; refreshVisibility() }

    private func refreshPin() {
        let symbol = pinned ? "pin.fill" : "pin.slash"
        pin.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)), for: .normal)
        pin.accessibilityLabel = pinned ? L("取消钉住地图", "Unpin overview") : L("钉住地图", "Pin overview")
    }

    @objc private func togglePin() {
        pinned.toggle()
        UserDefaults.standard.set(pinned, forKey: "controls.map.pinned")
        refreshPin()
        refreshVisibility()
    }

    @objc private func resizePanel(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began {
            resizeStart = imageSize
            resizeStartScale = min(panelScale, scaleLimit)
        }
        if gesture.state == .began || gesture.state == .changed || gesture.state == .ended {
            let delta = gesture.translation(in: self)
            let projection = (delta.x * resizeStart.width + delta.y * resizeStart.height)
                / (resizeStart.width * resizeStart.width + resizeStart.height * resizeStart.height)
            panelScale = min(scaleLimit, max(0.65, resizeStartScale * (1 + projection)))
            arrange()
        }
        if gesture.state == .ended || gesture.state == .cancelled {
            UserDefaults.standard.set(Double(panelScale), forKey: "controls.map.scale")
        }
    }

    private func movePanel(by shift: CGPoint) {
        if travel.width > 0 { placement.x = min(1, max(0, dragStart.x + shift.x / travel.width)) }
        if travel.height > 0 { placement.y = min(1, max(0, dragStart.y + shift.y / travel.height)) }
        arrange()
    }

    private func locate(_ point: CGPoint) {
        guard imageSize.width > 0, imageSize.height > 0 else { return }
        onLocate?(CGPoint(x: (point.x - grabOffset.x) / imageSize.width, y: (point.y - grabOffset.y) / imageSize.height))
    }

    @objc private func recenter(_ gesture: UITapGestureRecognizer) {
        grabOffset = .zero
        locate(gesture.location(in: preview))
    }

    @objc private func moveViewport(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: preview)
        if gesture.state == .began {
            let delta = gesture.translation(in: preview)
            let start = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
            grabOffset = marker.contains(start) ? CGPoint(x: start.x - marker.midX, y: start.y - marker.midY) : .zero
        }
        if gesture.state == .began || gesture.state == .changed || gesture.state == .ended {
            locate(point)
        }
    }

    @objc private func scalePreview(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .changed || gesture.state == .ended {
            onScale?(gesture.scale)
            gesture.scale = 1
        }
    }
}

private final class DragHeader: UIImageView {
    var onStart: (() -> Void)?
    var onMove: ((CGPoint) -> Void)?
    private var start = CGPoint.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        start = touch.location(in: window)
        onStart?()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: window) else { return }
        onMove?(CGPoint(x: point.x - start.x, y: point.y - start.y))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesMoved(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}
