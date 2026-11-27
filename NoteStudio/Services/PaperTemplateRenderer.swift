import CoreGraphics
import SwiftUI
import UIKit

enum PaperTemplateRenderer {
    static func draw(
        template: PaperTemplate,
        theme: PaperTheme,
        in rect: CGRect,
        context: CGContext
    ) {
        context.saveGState()
        context.setFillColor(theme.backgroundColor.cgColor)
        context.fill(rect)

        let lineColor = theme.lineColor.cgColor
        let marginColor = theme.marginColor.cgColor

        switch template {
        case .blank:
            break

        case .ruledNarrow:
            drawRuled(in: rect, spacing: 24, topMargin: 56, leftMargin: 64, lineColor: lineColor, marginColor: marginColor, context: context)

        case .ruledWide:
            drawRuled(in: rect, spacing: 32, topMargin: 64, leftMargin: 64, lineColor: lineColor, marginColor: marginColor, context: context)

        case .gridSmall:
            drawGrid(in: rect, spacing: 18, lineColor: lineColor, context: context)

        case .gridMedium:
            drawGrid(in: rect, spacing: 28, lineColor: lineColor, context: context)

        case .dotted:
            drawDotted(in: rect, spacing: 24, dotColor: lineColor, context: context)

        case .cornell:
            drawCornell(in: rect, lineColor: lineColor, marginColor: marginColor, context: context)

        case .planner:
            drawPlanner(in: rect, lineColor: lineColor, accentColor: marginColor, context: context)
        }

        context.restoreGState()
    }

    private static func drawRuled(
        in rect: CGRect,
        spacing: CGFloat,
        topMargin: CGFloat,
        leftMargin: CGFloat,
        lineColor: CGColor,
        marginColor: CGColor,
        context: CGContext
    ) {
        context.setStrokeColor(lineColor)
        context.setLineWidth(0.75)

        var y = rect.minY + topMargin
        while y < rect.maxY - 24 {
            context.move(to: CGPoint(x: rect.minX, y: y))
            context.addLine(to: CGPoint(x: rect.maxX, y: y))
            y += spacing
        }
        context.strokePath()

        if rect.width > leftMargin + 40 {
            context.setStrokeColor(marginColor)
            context.setLineWidth(1.0)
            context.move(to: CGPoint(x: rect.minX + leftMargin, y: rect.minY))
            context.addLine(to: CGPoint(x: rect.minX + leftMargin, y: rect.maxY))
            context.strokePath()
        }
    }

    private static func drawGrid(
        in rect: CGRect,
        spacing: CGFloat,
        lineColor: CGColor,
        context: CGContext
    ) {
        context.setStrokeColor(lineColor)
        context.setLineWidth(0.6)

        var x = rect.minX + spacing
        while x < rect.maxX {
            context.move(to: CGPoint(x: x, y: rect.minY))
            context.addLine(to: CGPoint(x: x, y: rect.maxY))
            x += spacing
        }

        var y = rect.minY + spacing
        while y < rect.maxY {
            context.move(to: CGPoint(x: rect.minX, y: y))
            context.addLine(to: CGPoint(x: rect.maxX, y: y))
            y += spacing
        }
        context.strokePath()
    }

    private static func drawDotted(
        in rect: CGRect,
        spacing: CGFloat,
        dotColor: CGColor,
        context: CGContext
    ) {
        context.setFillColor(dotColor)
        let radius: CGFloat = 1.35
        var y = rect.minY + spacing
        while y < rect.maxY - spacing * 0.5 {
            var x = rect.minX + spacing
            while x < rect.maxX - spacing * 0.5 {
                context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                x += spacing
            }
            y += spacing
        }
    }

    private static func drawCornell(
        in rect: CGRect,
        lineColor: CGColor,
        marginColor: CGColor,
        context: CGContext
    ) {
        let headerY = rect.minY + max(72, rect.height * 0.10)
        let summaryY = rect.maxY - max(108, rect.height * 0.15)
        let cueX = rect.minX + max(150, rect.width * 0.28)

        // Ruled lines inside note-taking zone
        context.setStrokeColor(lineColor)
        context.setLineWidth(0.75)
        var y = headerY + 28
        while y < summaryY - 12 {
            context.move(to: CGPoint(x: rect.minX + 20, y: y))
            context.addLine(to: CGPoint(x: rect.maxX - 20, y: y))
            y += 26
        }
        context.strokePath()

        // Cornell divider borders
        context.setStrokeColor(marginColor)
        context.setLineWidth(1.4)
        context.move(to: CGPoint(x: rect.minX + 20, y: headerY))
        context.addLine(to: CGPoint(x: rect.maxX - 20, y: headerY))
        context.move(to: CGPoint(x: rect.minX + 20, y: summaryY))
        context.addLine(to: CGPoint(x: rect.maxX - 20, y: summaryY))
        context.move(to: CGPoint(x: cueX, y: headerY))
        context.addLine(to: CGPoint(x: cueX, y: summaryY))
        context.strokePath()
    }

    private static func drawPlanner(
        in rect: CGRect,
        lineColor: CGColor,
        accentColor: CGColor,
        context: CGContext
    ) {
        let pad: CGFloat = 28
        let headerY = rect.minY + 76
        let midX = rect.minX + rect.width * 0.48
        let midY = headerY + (rect.maxY - headerY) * 0.52

        context.setStrokeColor(accentColor)
        context.setLineWidth(1.4)
        context.move(to: CGPoint(x: rect.minX + pad, y: headerY))
        context.addLine(to: CGPoint(x: rect.maxX - pad, y: headerY))
        context.move(to: CGPoint(x: midX, y: headerY + 12))
        context.addLine(to: CGPoint(x: midX, y: rect.maxY - pad))
        context.move(to: CGPoint(x: midX + 14, y: midY))
        context.addLine(to: CGPoint(x: rect.maxX - pad, y: midY))
        context.strokePath()

        // Schedule rows on left column
        context.setStrokeColor(lineColor)
        context.setLineWidth(0.75)
        var y = headerY + 34
        while y < rect.maxY - pad {
            context.move(to: CGPoint(x: rect.minX + pad, y: y))
            context.addLine(to: CGPoint(x: midX - 14, y: y))
            y += 32
        }

        // Tasks top-right + Notes bottom-right
        var ry = headerY + 34
        while ry < rect.maxY - pad {
            if abs(ry - midY) > 12 {
                context.move(to: CGPoint(x: midX + 16, y: ry))
                context.addLine(to: CGPoint(x: rect.maxX - pad, y: ry))
                if ry < midY {
                    let box = CGRect(x: midX + 18, y: ry - 15, width: 11, height: 11)
                    context.addRect(box)
                }
            }
            ry += 28
        }
        context.strokePath()
    }
}

final class PaperTemplateUIView: UIView {
    var template: PaperTemplate {
        didSet { setNeedsDisplay() }
    }
    var theme: PaperTheme {
        didSet { setNeedsDisplay() }
    }

    init(template: PaperTemplate = .ruledNarrow, theme: PaperTheme = .white) {
        self.template = template
        self.theme = theme
        super.init(frame: .zero)
        isOpaque = true
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        PaperTemplateRenderer.draw(template: template, theme: theme, in: bounds, context: ctx)
    }
}

struct PaperTemplateBackgroundView: View {
    let template: PaperTemplate
    let theme: PaperTheme

    var body: some View {
        Canvas { context, size in
            context.withCGContext { cgContext in
                PaperTemplateRenderer.draw(
                    template: template,
                    theme: theme,
                    in: CGRect(origin: .zero, size: size),
                    context: cgContext
                )
            }
        }
    }
}
