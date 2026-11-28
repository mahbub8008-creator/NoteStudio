import CoreGraphics
import SwiftUI

enum FloatingToolbarLayoutEngine {
    static func resolveDrop(
        center: CGPoint,
        containerSize: CGSize,
        snapThreshold: CGFloat = 68
    ) -> (dock: ToolbarDockPosition, normalizedPoint: CGPoint) {
        let w = max(1, containerSize.width)
        let h = max(1, containerSize.height)
        let normX = min(0.95, max(0.05, center.x / w))
        let normY = min(0.95, max(0.05, center.y / h))
        let normalized = CGPoint(x: normX, y: normY)

        let distances: [(ToolbarDockPosition, CGFloat)] = [
            (.top, max(0, center.y)),
            (.bottom, max(0, h - center.y)),
            (.left, max(0, center.x)),
            (.right, max(0, w - center.x))
        ]

        if let closest = distances.min(by: { $0.1 < $1.1 }), closest.1 <= snapThreshold {
            return (closest.0, normalized)
        }
        return (.floating, normalized)
    }

    static func clampedCenter(
        for dock: ToolbarDockPosition,
        normalizedPoint: CGPoint,
        toolbarSize: CGSize,
        containerSize: CGSize,
        inset: CGFloat = 14
    ) -> CGPoint {
        let w = max(1, containerSize.width)
        let h = max(1, containerSize.height)

        let halfW = toolbarSize.width * 0.5
        let halfH = toolbarSize.height * 0.5

        let minX = min(w * 0.5, inset + halfW)
        let maxX = max(w * 0.5, w - inset - halfW)
        let minY = min(h * 0.5, inset + halfH)
        let maxY = max(h * 0.5, h - inset - halfH)

        let rawX = normalizedPoint.x * w
        let rawY = normalizedPoint.y * h

        let clampedX = min(maxX, max(minX, rawX))
        let clampedY = min(maxY, max(minY, rawY))

        switch dock {
        case .top:
            return CGPoint(x: w * 0.5, y: minY)
        case .bottom:
            return CGPoint(x: w * 0.5, y: maxY)
        case .left:
            return CGPoint(x: minX, y: h * 0.5)
        case .right:
            return CGPoint(x: maxX, y: h * 0.5)
        case .floating:
            return CGPoint(x: clampedX, y: clampedY)
        }
    }
}

private struct FloatingToolbarSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = CGSize(width: 396, height: 78)
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0 && next.height > 0 {
            value = next
        }
    }
}

struct FloatingToolbarContainer: View {
    let session: EditorSessionController
    @Environment(AppSettings.self) private var settings

    let onSnapFeedback: (Bool) -> Void

    @State private var toolbarSize: CGSize = CGSize(width: 396, height: 78)
    @State private var dragStartCenter: CGPoint?
    @State private var dragTranslation: CGSize = .zero
    @State private var isDragging: Bool = false

    var body: some View {
        GeometryReader { geo in
            let containerSize = geo.size
            let savedNormalized = CGPoint(x: settings.toolbarFloatingX, y: settings.toolbarFloatingY)
            let baseCenter = FloatingToolbarLayoutEngine.clampedCenter(
                for: settings.toolbarDockPosition,
                normalizedPoint: savedNormalized,
                toolbarSize: toolbarSize,
                containerSize: containerSize
            )
            let anchorCenter = dragStartCenter ?? baseCenter
            let liveCenter = CGPoint(
                x: anchorCenter.x + dragTranslation.width,
                y: anchorCenter.y + dragTranslation.height
            )
            let snapCandidate: ToolbarDockPosition = isDragging
                ? FloatingToolbarLayoutEngine.resolveDrop(center: liveCenter, containerSize: containerSize).dock
                : settings.toolbarDockPosition
            let activeIsVertical = snapCandidate.isVertical

            ZStack(alignment: .topLeading) {
                if isDragging && snapCandidate != .floating {
                    dockSnapGuide(for: snapCandidate, in: containerSize)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                CustomPencilToolbar(
                    session: session,
                    isVertical: activeIsVertical,
                    dockPosition: snapCandidate,
                    isDragging: isDragging,
                    maxAvailableSize: CGSize(
                        width: max(220, containerSize.width - 28),
                        height: max(220, containerSize.height - 28)
                    ),
                    onDragChanged: { translation in
                        if dragStartCenter == nil {
                            dragStartCenter = baseCenter
                        }
                        isDragging = true
                        dragTranslation = translation
                    },
                    onDragEnded: { translation in
                        let start = dragStartCenter ?? baseCenter
                        let finalCenter = CGPoint(
                            x: start.x + translation.width,
                            y: start.y + translation.height
                        )
                        let resolved = FloatingToolbarLayoutEngine.resolveDrop(
                            center: finalCenter,
                            containerSize: containerSize
                        )
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            settings.toolbarDockPosition = resolved.dock
                            settings.toolbarFloatingX = Double(resolved.normalizedPoint.x)
                            settings.toolbarFloatingY = Double(resolved.normalizedPoint.y)
                            dragStartCenter = nil
                            dragTranslation = .zero
                            isDragging = false
                        }
                    },
                    onSnapFeedback: onSnapFeedback
                )
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: FloatingToolbarSizePreferenceKey.self, value: proxy.size)
                    }
                )
                .onPreferenceChange(FloatingToolbarSizePreferenceKey.self) { newSize in
                    if newSize.width > 0 && newSize.height > 0 {
                        toolbarSize = newSize
                    }
                }
                .position(liveCenter)
            }
            .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private func dockSnapGuide(for dock: ToolbarDockPosition, in size: CGSize) -> some View {
        let guideColor = Color.accentColor.opacity(0.20)
        let borderColor = Color.accentColor.opacity(0.55)
        let isExpanded = settings.toolbarContextRowExpanded
        let horizontalThickness: CGFloat = isExpanded ? 76 : 46
        let horizontalOffset: CGFloat = isExpanded ? 52 : 37
        let verticalThickness: CGFloat = isExpanded ? 78 : 48
        let verticalOffset: CGFloat = isExpanded ? 52 : 37

        switch dock {
        case .top:
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(guideColor)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(borderColor, lineWidth: 1.5))
                .frame(width: min(396, max(240, size.width - 64)), height: horizontalThickness)
                .position(x: size.width * 0.5, y: horizontalOffset)
        case .bottom:
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(guideColor)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(borderColor, lineWidth: 1.5))
                .frame(width: min(396, max(240, size.width - 64)), height: horizontalThickness)
                .position(x: size.width * 0.5, y: size.height - horizontalOffset)
        case .left:
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(guideColor)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(borderColor, lineWidth: 1.5))
                .frame(width: verticalThickness, height: min(396, max(240, size.height - 64)))
                .position(x: verticalOffset, y: size.height * 0.5)
        case .right:
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(guideColor)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(borderColor, lineWidth: 1.5))
                .frame(width: verticalThickness, height: min(396, max(240, size.height - 64)))
                .position(x: size.width - verticalOffset, y: size.height * 0.5)
        case .floating:
            EmptyView()
        }
    }
}
