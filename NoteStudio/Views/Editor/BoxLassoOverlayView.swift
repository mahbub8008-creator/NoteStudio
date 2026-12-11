import QuartzCore
import UIKit

final class BoxLassoOverlayView: UIView, UIGestureRecognizerDelegate, UIColorPickerViewControllerDelegate {
    var pencilOnly: Bool = true
    var lassoMode: LassoMode = .box
    var onBecameActive: (() -> Void)?
    var onRequestSelection: ((CGRect) -> Bool)?
    var onRequestFreeformSelection: (([CGPoint]) -> Bool)?
    var onCopyScreenshot: ((CGRect) -> Bool)?
    var onBeginTransformSelection: (() -> Void)?
    var onTranslateSelection: ((CGSize) -> CGRect?)?
    var onScaleSelection: ((CGPoint, CGFloat, CGFloat) -> CGRect?)?
    var onEndTransformSelection: (() -> Void)?
    var onRecolorSelection: ((String) -> Void)?
    var onDuplicateSelection: (() -> CGRect?)?
    var onDeleteSelection: (() -> Void)?
    var onCreateLink: ((CGRect) -> Void)?
    var onClearSelection: (() -> Void)?

    private(set) var selectionBounds: CGRect?
    private var hasSelectedStrokes: Bool = false
    private let marqueeLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private let resizeHandleView = UIView()
    private let actionBar = UIView()
    private let colorRow = UIStackView()
    private let copyBtn = UIButton(type: .system)
    private let separatorView = UIView()
    private var colorBtn: UIButton!
    private var dupBtn: UIButton!
    private var linkBtn: UIButton!
    private var delBtn: UIButton!
    private var isColorPickerExpanded = false
    private var showingCopiedFeedback = false
    private var copiedFeedbackWorkItem: DispatchWorkItem?

    private enum DragMode {
        case none
        case marquee(start: CGPoint)
        case freeform
        case move(lastPoint: CGPoint)
        case resize(anchor: CGPoint, startSize: CGSize)
    }

    private var dragMode: DragMode = .none
    private var freeformPoints: [CGPoint] = []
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
        marqueeLayer.lineJoin = .round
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
        actionBar.layer.cornerRadius = 14
        actionBar.layer.borderWidth = 1.0
        actionBar.layer.shadowOpacity = 1.0
        actionBar.layer.shadowRadius = 6
        actionBar.layer.shadowOffset = CGSize(width: 0, height: 2)
        actionBar.isHidden = true

        let mainStack = UIStackView()
        mainStack.axis = .vertical
        mainStack.spacing = 5
        mainStack.alignment = .center
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        let buttonsRow = UIStackView()
        buttonsRow.axis = .horizontal
        buttonsRow.spacing = 4
        buttonsRow.alignment = .center

        copyBtn.translatesAutoresizingMaskIntoConstraints = false
        copyBtn.setContentHuggingPriority(.required, for: .horizontal)
        copyBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        copyBtn.addTarget(self, action: #selector(handleCopyScreenshot), for: .touchUpInside)
        applyCopyButtonStyle(copied: false)

        colorBtn = makeBarButton(systemName: "paintpalette", tint: StudioTheme.uiTextPrimary, action: #selector(handleToggleColors))
        dupBtn = makeBarButton(systemName: "plus.square.on.square", tint: StudioTheme.uiTextPrimary, action: #selector(handleDuplicate))
        linkBtn = makeBarButton(systemName: "link", tint: StudioTheme.uiTextPrimary, action: #selector(handleCreateLink))
        linkBtn.accessibilityLabel = "Link Selection"
        delBtn = makeBarButton(systemName: "trash", tint: .systemRed, action: #selector(handleDelete))
        let doneBtn = makeBarButton(systemName: "xmark", tint: StudioTheme.uiTextSecondary, action: #selector(handleDone))
        doneBtn.accessibilityLabel = "Close Selection"

        separatorView.backgroundColor = StudioTheme.uiBorder
        separatorView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            separatorView.widthAnchor.constraint(equalToConstant: 1),
            separatorView.heightAnchor.constraint(equalToConstant: 16)
        ])

        buttonsRow.addArrangedSubview(copyBtn)
        buttonsRow.addArrangedSubview(separatorView)
        buttonsRow.addArrangedSubview(colorBtn)
        buttonsRow.addArrangedSubview(dupBtn)
        buttonsRow.addArrangedSubview(linkBtn)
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
            mainStack.topAnchor.constraint(equalTo: actionBar.topAnchor, constant: 5),
            mainStack.bottomAnchor.constraint(equalTo: actionBar.bottomAnchor, constant: -5),
            mainStack.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 7),
            mainStack.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -7)
        ])

        addSubview(actionBar)
        updateThemeColors()
    }

    private func applyCopyButtonStyle(copied: Bool) {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 9, bottom: 4, trailing: 10)
        config.imagePadding = 4
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        config.image = UIImage(systemName: copied ? "checkmark" : "camera.viewfinder", withConfiguration: symbolConfig)
        var titleAttr = AttributedString(copied ? "Copied" : "Copy")
        titleAttr.uiKit.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        config.attributedTitle = titleAttr
        let tint = copied ? UIColor.systemGreen : StudioTheme.uiAccent
        config.baseForegroundColor = tint
        config.baseBackgroundColor = tint
        copyBtn.configuration = config
        copyBtn.accessibilityLabel = copied ? "Copied Screenshot" : "Copy Screenshot"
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
        separatorView.backgroundColor = resolvedBorder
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

    private func shouldAllowTouch(_ touch: UITouch) -> Bool {
        let pt = touch.location(in: self)
        if !actionBar.isHidden && actionBar.frame.insetBy(dx: -6, dy: -6).contains(pt) {
            return false
        }
        if touch.view is UIControl {
            return false
        }
        if touch.type == .pencil {
            return true
        }
        if pencilOnly {
            return false
        }
        guard touch.type == .direct else { return true }
        return PalmTouchClassifier.evaluateDirectTouch(
            sensitivity: AppSettings.shared.palmRejectionSensitivity,
            location: pt,
            startLocation: pt,
            majorRadius: touch.majorRadius,
            isStylusWriting: StylusActivityTracker.shared.isStylusWriting()
        ) != .reject
    }

    private func setupGesture() {
        let gesture = BoxLassoTouchGesture(target: self, action: #selector(handleLassoDrag(_:)))
        gesture.delegate = self
        gesture.cancelsTouchesInView = true
        gesture.delaysTouchesBegan = false
        gesture.delaysTouchesEnded = false
        gesture.shouldAcceptTouch = { [weak self] touch in
            self?.shouldAllowTouch(touch) ?? false
        }
        addGestureRecognizer(gesture)
    }

    func updateSelectionBounds(_ bounds: CGRect?) {
        selectionBounds = bounds
        layoutSelectionChrome()
    }

    func clearSelectionUI() {
        selectionBounds = nil
        hasSelectedStrokes = false
        isColorPickerExpanded = false
        resetCopiedFeedback()
        colorRow.isHidden = true
        marqueeLayer.isHidden = true
        freeformPoints.removeAll(keepingCapacity: true)
        layoutSelectionChrome()
    }

    private func resetCopiedFeedback() {
        copiedFeedbackWorkItem?.cancel()
        copiedFeedbackWorkItem = nil
        if showingCopiedFeedback {
            showingCopiedFeedback = false
            applyCopyButtonStyle(copied: false)
        }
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

        colorBtn.isHidden = !hasSelectedStrokes
        dupBtn.isHidden = !hasSelectedStrokes
        linkBtn.isHidden = !hasSelectedStrokes
        delBtn.isHidden = !hasSelectedStrokes
        separatorView.isHidden = !hasSelectedStrokes
        if !hasSelectedStrokes {
            isColorPickerExpanded = false
        }
        colorRow.isHidden = !isColorPickerExpanded

        actionBar.setNeedsLayout()
        actionBar.layoutIfNeeded()
        let barSize = actionBar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let barW = ceil(barSize.width)
        let barH = ceil(max(38, barSize.height))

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
        let pt = recognizer.trackedLocation(in: self)

        switch recognizer.state {
        case .began:
            onBecameActive?()
            if let sel = selectionBounds {
                let handleCenter = CGPoint(x: sel.maxX + 4, y: sel.maxY + 4)
                if hypot(pt.x - handleCenter.x, pt.y - handleCenter.y) <= 28 {
                    let anchor = CGPoint(x: sel.minX, y: sel.minY)
                    dragMode = .resize(anchor: anchor, startSize: CGSize(width: max(20, sel.width), height: max(20, sel.height)))
                    liveTransformScaleX = 1.0
                    liveTransformScaleY = 1.0
                    if hasSelectedStrokes {
                        onBeginTransformSelection?()
                    }
                    return
                }
                if sel.insetBy(dx: -8, dy: -8).contains(pt) {
                    dragMode = .move(lastPoint: pt)
                    if hasSelectedStrokes {
                        onBeginTransformSelection?()
                    }
                    return
                }
            }
            if selectionBounds != nil {
                selectionBounds = nil
                hasSelectedStrokes = false
                onClearSelection?()
            }
            isColorPickerExpanded = false
            resetCopiedFeedback()
            layoutSelectionChrome()

            if lassoMode == .freeform {
                dragMode = .freeform
                freeformPoints = [pt]
                updateFreeformMarquee()
            } else {
                dragMode = .marquee(start: pt)
                updateMarquee(from: pt, to: pt)
            }

        case .changed:
            switch dragMode {
            case .marquee(let start):
                updateMarquee(from: start, to: pt)

            case .freeform:
                if let last = freeformPoints.last {
                    if hypot(pt.x - last.x, pt.y - last.y) >= 2.5 {
                        freeformPoints.append(pt)
                        updateFreeformMarquee()
                    }
                } else {
                    freeformPoints = [pt]
                }

            case .move(let lastPoint):
                let delta = CGSize(width: pt.x - lastPoint.x, height: pt.y - lastPoint.y)
                dragMode = .move(lastPoint: pt)
                if hasSelectedStrokes {
                    _ = onTranslateSelection?(delta)
                    if let sel = selectionBounds {
                        selectionBounds = sel.offsetBy(dx: delta.width, dy: delta.height)
                    }
                    layoutSelectionChrome()
                } else if let sel = selectionBounds {
                    let newX = min(max(0, sel.minX + delta.width), max(0, bounds.width - sel.width))
                    let newY = min(max(0, sel.minY + delta.height), max(0, bounds.height - sel.height))
                    selectionBounds = CGRect(x: newX, y: newY, width: sel.width, height: sel.height)
                    layoutSelectionChrome()
                }

            case .resize(let anchor, let startSize):
                if hasSelectedStrokes {
                    let desiredW = max(24, pt.x - anchor.x)
                    let desiredH = max(24, pt.y - anchor.y)
                    let targetScaleX = desiredW / startSize.width
                    let targetScaleY = desiredH / startSize.height
                    let stepScaleX = targetScaleX / max(0.05, liveTransformScaleX)
                    let stepScaleY = targetScaleY / max(0.05, liveTransformScaleY)
                    liveTransformScaleX = targetScaleX
                    liveTransformScaleY = targetScaleY
                    _ = onScaleSelection?(anchor, stepScaleX, stepScaleY)
                    selectionBounds = CGRect(x: anchor.x, y: anchor.y, width: desiredW, height: desiredH)
                    layoutSelectionChrome()
                } else {
                    let maxW = max(24, bounds.width - anchor.x)
                    let maxH = max(24, bounds.height - anchor.y)
                    let desiredW = min(maxW, max(24, pt.x - anchor.x))
                    let desiredH = min(maxH, max(24, pt.y - anchor.y))
                    selectionBounds = CGRect(x: anchor.x, y: anchor.y, width: desiredW, height: desiredH)
                    layoutSelectionChrome()
                }

            case .none:
                break
            }

        case .ended, .cancelled, .failed:
            let finishedNormally = (recognizer.state == .ended)
            switch dragMode {
            case .marquee(let start):
                marqueeLayer.isHidden = true
                if finishedNormally {
                    let rect = normalizedRect(from: start, to: pt).intersection(bounds)
                    if !rect.isNull && rect.width >= 8 && rect.height >= 8 {
                        hasSelectedStrokes = onRequestSelection?(rect) ?? false
                        selectionBounds = rect
                    } else {
                        selectionBounds = nil
                        hasSelectedStrokes = false
                        onClearSelection?()
                    }
                } else {
                    selectionBounds = nil
                    hasSelectedStrokes = false
                    onClearSelection?()
                }
                layoutSelectionChrome()

            case .freeform:
                marqueeLayer.isHidden = true
                let pts = freeformPoints
                freeformPoints.removeAll(keepingCapacity: true)
                if finishedNormally {
                    let polyBounds = BoxLassoSelectionEngine.polygonBounds(pts).intersection(bounds)
                    if pts.count >= 3 && !polyBounds.isNull && polyBounds.width >= 8 && polyBounds.height >= 8 {
                        hasSelectedStrokes = onRequestFreeformSelection?(pts) ?? false
                        selectionBounds = polyBounds
                    } else {
                        selectionBounds = nil
                        hasSelectedStrokes = false
                        onClearSelection?()
                    }
                } else {
                    selectionBounds = nil
                    hasSelectedStrokes = false
                    onClearSelection?()
                }
                layoutSelectionChrome()

            case .move, .resize:
                if hasSelectedStrokes {
                    onEndTransformSelection?()
                }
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

    private func updateFreeformMarquee() {
        guard freeformPoints.count >= 2 else {
            marqueeLayer.isHidden = true
            return
        }
        let path = UIBezierPath()
        path.move(to: freeformPoints[0])
        for pt in freeformPoints.dropFirst() {
            path.addLine(to: pt)
        }
        if freeformPoints.count >= 3 {
            path.close()
        }
        marqueeLayer.path = path.cgPath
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

    @objc private func handleCopyScreenshot() {
        guard let sel = selectionBounds, !sel.isEmpty else { return }
        guard onCopyScreenshot?(sel) == true else { return }

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showingCopiedFeedback = true
        applyCopyButtonStyle(copied: true)
        layoutSelectionChrome()

        copiedFeedbackWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.showingCopiedFeedback = false
                self.applyCopyButtonStyle(copied: false)
                self.layoutSelectionChrome()
            }
        }
        copiedFeedbackWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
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
        let updated = onDuplicateSelection?()
        if let sel = selectionBounds {
            let shifted = sel.offsetBy(dx: 24, dy: 24)
            let clampedX = min(max(0, shifted.minX), max(0, bounds.width - shifted.width))
            let clampedY = min(max(0, shifted.minY), max(0, bounds.height - shifted.height))
            selectionBounds = CGRect(x: clampedX, y: clampedY, width: shifted.width, height: shifted.height)
        } else if let updated {
            selectionBounds = updated
        }
        layoutSelectionChrome()
    }

    @objc private func handleCreateLink() {
        guard let sel = selectionBounds, !sel.isEmpty else { return }
        onCreateLink?(sel)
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

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        shouldAllowTouch(touch)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

private final class BoxLassoTouchGesture: UIGestureRecognizer {
    var shouldAcceptTouch: ((UITouch) -> Bool)?
    private var trackedTouch: UITouch?
    private var lastLocation: CGPoint = .zero

    func trackedLocation(in targetView: UIView?) -> CGPoint {
        if let tracked = trackedTouch {
            return tracked.location(in: targetView)
        }
        return lastLocation
    }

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
            lastLocation = pencil.location(in: view)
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
        lastLocation = direct.location(in: view)
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch else { return }
        if tracked.type == .pencil {
            if touches.contains(tracked) {
                StylusActivityTracker.shared.recordStylusActivity(source: self)
                lastLocation = tracked.location(in: view)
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
            lastLocation = tracked.location(in: view)
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if let tracked = trackedTouch, touches.contains(tracked) {
            lastLocation = tracked.location(in: view)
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
            lastLocation = tracked.location(in: view)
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
