import UIKit
import AVFoundation

/// A second presentation of the decoded frame, with the main canvas's crop drawn over it.
final class ZoomMap: UIView {
    var onLocate: ((CGPoint) -> Void)?
    var onScale: ((CGFloat) -> Void)?
    var onPreviewVisible: ((Bool) -> Void)?

    private let accent = UIColor(red: 0.94, green: 0.78, blue: 0.47, alpha: 1)
    private let panel = UIView()
    private let header = DragHeader()
    private let close = UIButton(type: .system)
    private let handle = UIButton(type: .system)
    private let preview = UIView()
    private let outline = CAShapeLayer()
    private let video: AVSampleBufferDisplayLayer
    private var target = CGRect.zero
    private var imageSize = CGSize.zero
    private var placement = CGPoint(x: 0, y: 1)
    private var dragStart = CGPoint.zero
    private var grabOffset = CGPoint.zero
    private var collapsed = false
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

        header.textColor = accent
        header.font = .systemFont(ofSize: 12, weight: .semibold)
        header.isUserInteractionEnabled = true
        header.accessibilityIdentifier = "zoomMapDrag"
        header.onStart = { [weak self] in
            guard let self else { return }
            self.dragStart = self.placement
        }
        header.onMove = { [weak self] shift in self?.movePanel(by: shift) }
        panel.addSubview(header)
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

        configure(handle, symbol: "map", id: "zoomMapExpand")
        handle.backgroundColor = panel.backgroundColor
        handle.layer.cornerRadius = 10
        handle.layer.borderColor = accent.cgColor
        handle.layer.borderWidth = 1
        handle.addTarget(self, action: #selector(expand), for: .touchUpInside)
        handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(moveHandle(_:))))
        addSubview(handle)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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
            let scale = min(min(138, bounds.width * 0.34) / source.width,
                            min(144, max(48, bounds.height * 0.36 - 36)) / source.height)
            imageSize = CGSize(width: (source.width * scale).rounded(), height: (source.height * scale).rounded())
        }
        header.text = "⋮⋮  " + L("地图", "Map")
        header.accessibilityLabel = L("移动地图", "Move overview")
        close.accessibilityLabel = L("收起地图", "Collapse overview")
        handle.accessibilityLabel = L("展开地图", "Show overview")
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
        let wide = max(100, imageSize.width + 8)
        panel.bounds.size = CGSize(width: wide, height: imageSize.height + 40)
        panel.frame.origin = CGPoint(x: 8 + placement.x * travel.width, y: 8 + placement.y * travel.height)
        header.frame = CGRect(x: 9, y: 0, width: wide - 45, height: 36)
        close.frame = CGRect(x: wide - 36, y: 0, width: 36, height: 36)
        preview.frame = CGRect(x: (wide - imageSize.width) / 2, y: 36, width: imageSize.width, height: imageSize.height)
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

private final class DragHeader: UILabel {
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
