import Observation
import SwiftUI

@Observable
final class HighlighterRenderState {
    var strokes: [HighlightStroke] = []
    var activeStroke: HighlightStroke?
    var isDarkPaper: Bool = false
}

struct HighlighterRenderView: View {
    let state: HighlighterRenderState

    var body: some View {
        Canvas { context, _ in
            for stroke in state.strokes {
                draw(stroke: stroke, in: &context)
            }
            if let active = state.activeStroke {
                draw(stroke: active, in: &context)
            }
        }
        .blendMode(state.isDarkPaper ? .normal : .multiply)
        .allowsHitTesting(false)
    }

    private func draw(stroke: HighlightStroke, in context: inout GraphicsContext) {
        let cgPath = HighlightStrokeProcessor.makeSmoothCGPath(for: stroke)
        var outer = context
        outer.opacity = stroke.opacity
        outer.drawLayer { layerCtx in
            layerCtx.opacity = 1.0
            layerCtx.stroke(
                Path(cgPath),
                with: .color(Color(hex: stroke.colorHex)),
                style: StrokeStyle(
                    lineWidth: CGFloat(stroke.width),
                    lineCap: stroke.tipStyle == .flat ? .butt : .round,
                    lineJoin: .round
                )
            )
        }
    }
}
