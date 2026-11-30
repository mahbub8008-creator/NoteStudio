import QuartzCore
import UIKit

final class BoxLassoOverlayView: UIView, UIGestureRecognizerDelegate, UIColorPickerViewControllerDelegate {
    var pencilOnly: Bool = true
    var onBecameActive: (() -> Void)?
    var onRequestSelection: ((CGRect) -> CGRect?)?
    var onBeginTransformSelection: (() -> Void)?
    var onTranslateSelection: ((CGSize) -> CGRect?)?
    var onScaleSelection: ((CGPoint, CGFloat, CGFloat) -> CGRect?)?
    var onEndTransformSelection: (() -> Void)?
    var onRecolorSelection: ((String) -> Void)?
    var onDuplicateSelection: (() -> CGRect?)?
    var onDeleteSelection: (() -> Void)?
    var onClearSelection: (() -> Void)?

    private var selectionBounds: CGRect?
    private let marqueeLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private let resizeHandleView = UIView()
    private let actionBar = UIView()
    private let colorRow = UIStackView()
    private var isColorPickerExpanded = false

    private enum DragMode {
        case none
        case marquee(start: CGPoint)
        case move(lastPoint: CGPoint)
        case resize(anchor: CGPoint, startSize: CGSize)
    }

    private var dragMode: DragMode = .none
    private var liveTransformScaleX: CGFloat = 1.0
    private var liveTransformScaleY: CGFloat = 1.0

    private let quickColors = ["#111827", "#2563EB", "#DC2626", "#16A34A", "#9333EA", "#FFE600"]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        setupVisuals()
        setupGesture()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupVisuals() {
        marqueeLayer.lineWidth = 1.6
        marqueeLayer.lineDashPattern = [5, 4]
        marqueeLayer.isHidden = true
        layer.addSublayer(marqueeLayer)

        selectionLayer.lineWidth = 1.8
        selectionLayer.lineDashPattern = [6, 4]
        selectionLayer.isHidden = true
        layer.addSublayer(selectionLayer)

        resizeHandleView.frame = CGRect(x: 0, y: 0, width: 18, height: 18)
        resizeHandleView.backgroundColor = StudioTheme.uiAccent
        resizeHandleView.layer.cornerRadius = 9
        resizeHandleView.layer.borderColor = UIColor.white.cgColor
        resizeHandleView.layer.borderWidth = 2.2
        resizeHandleView.layer.shadowColor = UIColor.black.cgColor
        resizeHandleView.layer.shadowOpacity = 0.2
        resizeHandleView.layer.shadowRadius = 2
        resizeHandleView.isHidden = true
        resizeHandleView.isUserInteractionEnabled = false
        addSubview(resizeHandleView)

        actionBar.backgroundColor = StudioTheme.uiSurfaceElevated
        actionBar.layer.cornerRadius = 16
        actionBar.layer.borderWidth = 1.0
        actionBar.layer.shadowOpacity = 1.0
        actionBar.layer.shadowRadius = 8
        actionBar.layer.shadowOffset = CGSize(width: 0, height: 3)
        actionBar.isHidden = true

        let mainStack = UIStackView()
        mainStack.axis = .vertical
        mainStack.spacing = 6
        mainStack.alignment = .center
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        let buttonsRow = UIStackView()
        buttonsRow.axis = .horizontal
        buttonsRow.spacing = 6
        buttonsRow.alignment = .center

        let colorBtn = makeBarButton(systemName: "paintpalette", tint: StudioTheme.uiTextPrimary, action: #selector(handleToggleColors))
        let dupBtn = makeBarButton(systemName: "plus.square.on.square", tint: StudioTheme.uiTextPrimary, action: #selector(handleDuplicate))
        let delBtn = makeBarButton(systemName: "trash", tint: .systemRed, action: #selector(handleDelete))
        let doneBtn = makeBarButton(systemName: "xmark.circle.fill", tint: StudioTheme.uiTextSecondary, action: #selector(handleDone))

        buttonsRow.addArrangedSubview(colorBtn)
        buttonsRow.addArrangedSubview(dupBtn)
        buttonsRow.addArrangedSubview(delBtn)
        buttonsRow.addArrangedSubview(doneBtn)

        colorRow.axis = .horizontal
        colorRow.spacing = 8
        colorRow.alignment = .center
        colorRow.isHidden = true

        for (index, hex) in quickColors.enumerated() {
            let swatch = UIButton(type: .system)
            swatch.tag = index
            swatch.backgroundColor = UIColor(hex: hex)
            swatch.layer.cornerRadius = 10
            swatch.layer.borderWidth = 1
            swatch.layer.borderColor = StudioTheme.uiBorder.cgColor
            swatch.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                swatch.widthAnchor.constraint(equalToConstant: 20),
                swatch.heightAnchor.constraint(equalToConstant: 20)
            ])
            swatch.addTarget(self, action: #selector(handleColorSwatch(_:)), for: .touchUpInside)
            colorRow.addArrangedSubview(swatch)
        }

        let customColorBtn = UIButton(type: .system)
        let customConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        customColorBtn.setImage(UIImage(systemName: "plus.circle.fill", withConfiguration: customConfig), for: .normal)
        customColorBtn.tintColor = StudioTheme.uiAccent
        customColorBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            customColorBtn.widthAnchor.constraint(equalToConstant: 22),
            customColorBtn.heightAnchor.constraint(equalToConstant: 22)
        ])
        customColorBtn.addTarget(self, action: #selector(handleOpenCustomColorPicker), for: .touchUpInside)
        colorRow.addArrangedSubview(customColorBtn)

        mainStack.addArrangedSubview(buttonsRow)
        mainStack.addArrangedSubview(colorRow)

        actionBar.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: actionBar.topAnchor, constant: 6),
            mainStack.bottomAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: -6),
            mainStack.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 10),
            mainStack.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -10)
        ])

        addSubview(actionBar)
        updateThemeColors()
    }

    private func updateThemeColors() {
        let resolvedAccent = StudioTheme.uiAccent.resolvedColor(with: traitCollection)
        let resolvedBorder = StudioTheme.uiBorder.resolvedColor(with: traitCollection)
        let resolvedShadow = StudioTheme.uiShadow.resolvedColor(with: traitCollection)

        marqueeLayer.fillColor = resolvedAccent.withAlphaComponent(0.10).cgColor
        marqueeLayer.strokeColor = resolvedAccent.cgColor
        selectionLayer.fillColor = resolvedAccent.withAlphaComponent(0.05).cgColor
        selectionLayer.strokeColor = resolvedAccent.cgColor
        actionBar.layer.borderColor = resolvedBorder.cgColor
        actionBar.layer.shadowColor = resolvedShadow.cgColor
        for swatch in colorRow.arrangedSubviews where swatch.layer.cornerRadius == 10 {
            swatch.layer.borderColor = resolvedBorder.cgColor
        }
    }

    private func makeBarButton(systemName: String, tint: UIColor, action: Selector) -> UIButton {
        let btn = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        btn.setImage(UIImage(systemName: systemName, withConfiguration: config), for: .normal)
        btn.tintColor = tint
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 30),
            btn.heightAnchor.constraint(equalToConstant: 28)
        ])
        btn.addTarget(self, action: action, for: .touchUpInside)
        return btn
    }

    private func setupGesture() {
        let gesture = BoxLassoTouchGesture(target: self, action: #selector(handleLassoDrag(_:)))
        gesture.delegate = self
        gesture.cancelsTouchesInView = false
        gesture.delaysTouchesBegan = false
        gesture.delaysTouchesEnded = false
        gesture.shouldAcceptTouch = { [weak self] touch in
            guard let self else { return false }
            // Never swallow taps on the floating action bar
            let pt = touch.location(in: self)
            if !self.actionBar.isHidden && self.actionBar.frame.insetBy(dx: -4, dy: -4).contains(pt) {
                return false
            }
            if touch.type == .pencil { return true }
            if self.pencilOnly { return false }
            guard touch.type == .direct else { return true }
            return ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: AppSettings.shared.thumbRejectionSensitivity,
                location: pt,
                startLocation: pt,
                bounds: self.bounds,
                majorRadius: touch.majorRadius,
                elapsed: 0,
                isStylusWriting: StylusActivityTracker.shared.isStylusWriting()
            ) != .reject
        }
        addGestureRecognizer(gesture)
    }

    func updateSelectionBounds(_ bounds: CGRect?) {
        selectionBounds = bounds
        layoutSelectionChrome()
    }

    func clearSelectionUI() {
        selectionBounds = nil
        isColorPickerExpanded = false
        colorRow.isHidden = true
        marqueeLayer.isHidden = true
        layoutSelectionChrome()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateThemeColors()
        layoutSelectionChrome()
    }

    private func layoutSelectionChrome() {
        guard let sel = selectionBounds, !sel.isEmpty else {
            selectionLayer.isHidden = true
            resizeHandleView.isHidden = true
            actionBar.isHidden = true
            return
        }

        let padded = sel.insetBy(dx: -4, dy: -4)
        selectionLayer.path = UIBezierPath(roundedRect: padded, cornerRadius: 6).cgPath
        selectionLayer.isHidden = false

        resizeHandleView.center = CGPoint(x: padded.maxX, y: padded.maxY)
        resizeHandleView.isHidden = false

        colorRow.isHidden = !isColorPickerExpanded
        let barSize = actionBar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let barW = max(144, barSize.width)
        let barH = max(40, barSize.height)

        let preferredY = padded.minY - barH - 10
        let finalY: CGFloat
        if preferredY >= 8 {
            finalY = preferredY
        } else {
            finalY = min(max(8, bounds.height - barH - 8), padded.maxY + 12)
        }
        let finalX = min(max(8, padded.midX - barW * 0.5), max(8, bounds.width - barW - 8))

        actionBar.frame = CGRect(x: finalX, y: finalY, width: barW, height: barH)
        actionBar.isHidden = false
    }

    @objc private func handleLassoDrag(_ recognizer: BoxLassoTouchGesture) {
        let pt = recognizer.location(in: self)

        switch recognizer.state {
        case .began:
            onBecameActive?()
            if let sel = selectionBounds {
                let handleCenter = CGPoint(x: sel.maxX + 4, y: sel.maxY + 4)
                if hypot(pt.x - handleCenter.x, pt.y - handleCenter.y) <= 24 {
                    let anchor = CGPoint(x: sel.minX, y: sel.minY)
                    dragMode = .resize(anchor: anchor, startSize: CGSize(width: max(20, sel.width), height: max(20, sel.height)))
                    liveTransformScaleX = 1.0
                    liveTransformScaleY = 1.0
                    onBeginTransformSelection?()
                    return
                }
                if sel.insetBy(dx: -8, dy: -8).contains(pt) {
                    dragMode = .move(lastPoint: pt)
                    onBeginTransformSelection?()
                    return
                }
            }
            isColorPickerExpanded = false
            dragMode = .marquee(start: pt)
            updateMarquee(from: pt, to: pt)

        case .changed:
            switch dragMode {
            case .marquee(let start):
                updateMarquee(from: start, to: pt)

            case .move(let lastPoint):
                let delta = CGSize(width: pt.x - lastPoint.x, height: pt.y - lastPoint.y)
                dragMode = .move(lastPoint: pt)
                if let updated = onTranslateSelection?(delta) {
                    selectionBounds = updated
                    layoutSelectionChrome()
                }

            case .resize(let anchor, let startSize):
                let desiredW = max(24, pt.x - anchor.x)
                let desiredH = max(24, pt.y - anchor.y)
                let targetScaleX = desiredW / startSize.width
                let targetScaleY = desiredH / startSize.height
                let stepScaleX = targetScaleX / max(0.05, liveTransformScaleX)
                let stepScaleY = targetScaleY / max(0.05, liveTransformScaleY)
                liveTransformScaleX = targetScaleX
                liveTransformScaleY = targetScaleY
                if let updated = onScaleSelection?(anchor, stepScaleX, stepScaleY) {
                    selectionBounds = updated
                    layoutSelectionChrome()
                }

            case .none:
                break
            }

        case .ended, .cancelled, .failed:
            switch dragMode {
            case .marquee(let start):
                marqueeLayer.isHidden = true
                let rect = normalizedRect(from: start, to: pt)
                if rect.width >= 10 || rect.height >= 10 {
                    selectionBounds = onRequestSelection?(rect)
                } else {
                    selectionBounds = nil
                    onClearSelection?()
                }
                layoutSelectionChrome()

            case .move, .resize:
                onEndTransformSelection?()
                layoutSelectionChrome()

            case .none:
                break
            }
            dragMode = .none

        default:
            break
        }
    }

    private func updateMarquee(from start: CGPoint, to current: CGPoint) {
        let rect = normalizedRect(from: start, to: current)
        marqueeLayer.path = UIBezierPath(roundedRect: rect, cornerRadius: 4).cgPath
        marqueeLayer.isHidden = false
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    @objc private func handleToggleColors() {
        isColorPickerExpanded.toggle()
        layoutSelectionChrome()
    }

    @objc private func handleColorSwatch(_ sender: UIButton) {
        guard quickColors.indices.contains(sender.tag) else { return }
        onRecolorSelection?(quickColors[sender.tag])
        isColorPickerExpanded = false
        layoutSelectionChrome()
    }

    @objc private func handleOpenCustomColorPicker() {
        guard let hostVC = nearestViewController() else { return }
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.delegate = self
        if let popover = picker.popoverPresentationController {
            popover.sourceView = actionBar
            popover.sourceRect = actionBar.bounds
        }
        hostVC.present(picker, animated: true)
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        onRecolorSelection?(viewController.selectedColor.hexString)
        isColorPickerExpanded = false
        layoutSelectionChrome()
    }

    private func nearestViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let next = responder?.next {
            if let vc = next as? UIViewController {
                return vc
            }
            responder = next
        }
        return nil
    }

    @objc private func handleDuplicate() {
        if let updated = onDuplicateSelection?() {
            selectionBounds = updated
            layoutSelectionChrome()
        }
    }

    @objc private func handleDelete() {
        onDeleteSelection?()
        clearSelectionUI()
    }

    @objc private func handleDone() {
        onClearSelection?()
        clearSelectionUI()
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

private final class BoxLassoTouchGesture: UIGestureRecognizer {
    var shouldAcceptTouch: ((UITouch) -> Bool)?
    private var trackedTouch: UITouch?

    private func activeAcceptedDirectCount(in event: UIEvent, fallback: Set<UITouch>) -> Int {
        let all = event.allTouches ?? fallback
        return all.filter { touch in
            touch.type == .direct
                && touch.phase != .ended
                && touch.phase != .cancelled
                && (shouldAcceptTouch?(touch) ?? true)
        }.count
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let tracked = trackedTouch {
            if tracked.type == .pencil {
                return
            }
            if touches.contains(where: { $0.type == .pencil }) || activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
                trackedTouch = nil
                state = .cancelled
            }
            return
        }

        if let pencil = touches.first(where: { $0.type == .pencil }), shouldAcceptTouch?(pencil) ?? true {
            StylusActivityTracker.shared.beginStylusTouch(source: self)
            trackedTouch = pencil
            state = .began
            return
        }

        guard let direct = touches.first(where: { shouldAcceptTouch?($0) ?? true }) else {
            state = .failed
            return
        }
        if activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
            state = .failed
            return
        }
        trackedTouch = direct
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch else { return }
        if tracked.type == .pencil {
            if touches.contains(tracked) {
                StylusActivityTracker.shared.recordStylusActivity(source: self)
                state = .changed
            }
            return
        }
        if activeAcceptedDirectCount(in: event, fallback: touches) > 1 {
            trackedTouch = nil
            state = .cancelled
            return
        }
        if touches.contains(tracked) {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            trackedTouch = nil
            state = .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            if tracked.type == .pencil {
                StylusActivityTracker.shared.endStylusTouch(source: self)
            }
            trackedTouch = nil
            state = .cancelled
        }
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
        StylusActivityTracker.shared.endStylusTouch(source: self)
    }
}
