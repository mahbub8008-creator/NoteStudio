import CoreGraphics
import QuartzCore
import UIKit

/// Two-tier vector ink view:
/// - Committed strokes are rasterized into a scale-aware native BGRA bitmap context with O(1) incremental stroke append
///   and zero memory overhead when a page has no pen ink.
/// - The active in-progress stroke (including predicted Apple Pencil samples) renders on a dedicated `CAShapeLayer`
///   with implicit animations disabled for zero-latency 120Hz responsiveness.
final class CustomPenCanvasView: UIView {
    private(set) var strokes: [PenStroke] = []
    private(set) var activeStroke: PenStroke?

    private let activeShapeLayer = CAShapeLayer()
    private var backingContext: CGContext?
    private var backingPixelWidth: Int = 0
    private var backingPixelHeight: Int = 0
    private var renderZoomScale: CGFloat = 1.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupView()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupView() {
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        layer.contentsGravity = .resize

        activeShapeLayer.fillRule = .nonZero
        activeShapeLayer.lineCap = .round
        activeShapeLayer.lineJoin = .round
        layer.addSublayer(activeShapeLayer)
    }

    var contentBounds: CGRect {
        guard !strokes.isEmpty else { return .zero }
        var unionRect = CGRect.null
        for stroke in strokes {
            let box = stroke.boundingBox
            if !box.isNull && !box.isEmpty {
                unionRect = unionRect.union(box)
            }
        }
        return unionRect.isNull ? .zero : unionRect
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activeShapeLayer.frame = bounds
        CATransaction.commit()

        guard bounds.width > 1, bounds.height > 1 else { return }
        if strokes.isEmpty {
            releaseBackingStore()
            return
        }
        let target = targetPixelDimensions(for: bounds.size)
        if backingContext == nil || target.width != backingPixelWidth || target.height != backingPixelHeight {
            rebuildBackingStore()
        }
    }

    func setRenderZoomScale(_ zoomScale: CGFloat) {
        guard zoomScale.isFinite, zoomScale > 0 else { return }
        let clamped = min(6.0, max(0.5, zoomScale))
        guard abs(clamped - renderZoomScale) >= 0.15 else { return }
        renderZoomScale = clamped
        guard !strokes.isEmpty, bounds.width > 1, bounds.height > 1 else { return }
        let target = targetPixelDimensions(for: bounds.size)
        if target.width != backingPixelWidth || target.height != backingPixelHeight {
            rebuildBackingStore()
        }
    }

    func setStrokes(_ newStrokes: [PenStroke]) {
        strokes = newStrokes
        activeStroke = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activeShapeLayer.path = nil
        if newStrokes.isEmpty {
            releaseBackingStore()
        } else {
            rebuildBackingStore()
        }
        CATransaction.commit()
    }

    func appendCommittedStroke(_ stroke: PenStroke) {
        guard !stroke.points.isEmpty else {
            setActiveStroke(nil)
            return
        }
        strokes.append(stroke)
        activeStroke = nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activeShapeLayer.path = nil

        if bounds.width > 1, bounds.height > 1 {
            let target = targetPixelDimensions(for: bounds.size)
            if let ctx = backingContext,
               target.width == backingPixelWidth,
               target.height == backingPixelHeight {
                PenStrokeProcessor.drawStroke(stroke, in: ctx, cacheable: true)
                layer.contents = ctx.makeImage()
            } else {
                rebuildBackingStore()
            }
        }
        CATransaction.commit()
    }

    func setActiveStroke(_ stroke: PenStroke?) {
        activeStroke = stroke
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let stroke, !stroke.points.isEmpty {
            let geom = PenStrokeProcessor.makeRenderGeometry(for: stroke, cacheable: false)
            let cgColor = UIColor(hex: geom.colorHex).cgColor
            activeShapeLayer.opacity = Float(geom.opacity)
            if geom.isFilledRibbon {
                activeShapeLayer.fillColor = cgColor
                activeShapeLayer.strokeColor = nil
                activeShapeLayer.lineDashPattern = nil
            } else {
                activeShapeLayer.fillColor = nil
                activeShapeLayer.strokeColor = cgColor
                activeShapeLayer.lineWidth = geom.lineWidth
                activeShapeLayer.lineDashPattern = geom.dashPattern.isEmpty
                    ? nil
                    : geom.dashPattern.map { NSNumber(value: Double($0)) }
            }
            activeShapeLayer.path = geom.cgPath
        } else {
            activeShapeLayer.path = nil
        }
        CATransaction.commit()
    }

    // MARK: - Backing Bitmap Cache

    private func targetPixelDimensions(for size: CGSize) -> (width: Int, height: Int) {
        let screenScale = max(2.0, traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0)
        let desiredScale = min(6.0, screenScale * max(1.0, renderZoomScale))
        // Cap max backing dimension at 4096px so large whiteboards stay memory-safe
        let maxPixelDimension: CGFloat = 4096.0
        let maxSide = max(1.0, max(size.width, size.height))
        let effectiveScale = max(0.5, min(desiredScale, maxPixelDimension / maxSide))
        let pw = max(1, Int((size.width * effectiveScale).rounded()))
        let ph = max(1, Int((size.height * effectiveScale).rounded()))
        return (pw, ph)
    }

    private func releaseBackingStore() {
        backingContext = nil
        backingPixelWidth = 0
        backingPixelHeight = 0
        layer.contents = nil
    }

    private func rebuildBackingStore() {
        guard !strokes.isEmpty, bounds.width > 1, bounds.height > 1 else {
            releaseBackingStore()
            return
        }

        let target = targetPixelDimensions(for: bounds.size)
        let ctx: CGContext
        if let existing = backingContext,
           target.width == backingPixelWidth,
           target.height == backingPixelHeight {
            ctx = existing
            ctx.clear(CGRect(origin: .zero, size: bounds.size))
        } else {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let created = CGContext(
                data: nil,
                width: target.width,
                height: target.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return
            }
            let sx = CGFloat(target.width) / bounds.width
            let sy = CGFloat(target.height) / bounds.height
            created.translateBy(x: 0, y: CGFloat(target.height))
            created.scaleBy(x: sx, y: -sy)
            created.interpolationQuality = .high
            backingContext = created
            backingPixelWidth = target.width
            backingPixelHeight = target.height
            ctx = created
        }

        PenStrokeProcessor.drawStrokes(strokes, in: ctx)
        layer.contents = ctx.makeImage()
    }
}
