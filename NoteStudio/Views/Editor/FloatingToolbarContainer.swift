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
        inset: CGFloat = 14,
        topInset: CGFloat? = nil
    ) -> CGPoint {
        let w = max(1, containerSize.width)
        let h = max(1, containerSize.height)

        let halfW = toolbarSize.width * 0.5
        let halfH = toolbarSize.height * 0.5

        let effectiveTopInset = topInset ?? inset
        let minX = min(w * 0.5, inset + halfW)
        let maxX = max(w * 0.5, w - inset - halfW)
        let minY = min(h * 0.5, effectiveTopInset + halfH)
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

    static func resolveFreePosition(
        center: CGPoint,
        toolbarSize: CGSize,
        containerSize: CGSize,
        inset: CGFloat = 6
    ) -> CGPoint {
        let w = max(1, containerSize.width)
        let h = max(1, containerSize.height)
        let rawNormalized = CGPoint(x: center.x / w, y: center.y / h)
        let clamped = clampedCenter(
            for: .floating,
            normalizedPoint: rawNormalized,
            toolbarSize: toolbarSize,
            containerSize: containerSize,
            inset: inset
        )
        return CGPoint(
            x: min(1.0, max(0.0, clamped.x / w)),
            y: min(1.0, max(0.0, clamped.y / h))
        )
    }
}

private struct FloatingToolbarSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = CGSize(width: 396, height: 42)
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

    var topInset: CGFloat = 6
    var topHorizontalClearance: CGFloat = 208
    var onInsertStickyNote: (() -> Void)? = nil
    var onPasteStickyNote: (() -> Void)? = nil
    let onSnapFeedback: (Bool) -> Void

    @State private var toolbarSize: CGSize = CGSize(width: 396, height: 42)
    @State private var dragStartCenter: CGPoint?
    @State private var dragTranslation: CGSize = .zero
    @State private var isDragging: Bool = false

    private let edgeInset: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let containerSize = geo.size
            let savedNormalized = CGPoint(x: settings.toolbarFloatingX, y: settings.toolbarFloatingY)
            let baseCenter = FloatingToolbarLayoutEngine.clampedCenter(
                for: settings.toolbarDockPosition,
                normalizedPoint: savedNormalized,
                toolbarSize: toolbarSize,
                containerSize: containerSize,
                inset: edgeInset,
                topInset: topInset
            )
            let anchorCenter = dragStartCenter ?? baseCenter
            let rawLiveCenter = CGPoint(
                x: anchorCenter.x + dragTranslation.width,
                y: anchorCenter.y + dragTranslation.height
            )
            let liveCenter = isDragging
                ? FloatingToolbarLayoutEngine.clampedCenter(
                    for: .floating,
                    normalizedPoint: CGPoint(
                        x: rawLiveCenter.x / max(1, containerSize.width),
                        y: rawLiveCenter.y / max(1, containerSize.height)
                    ),
                    toolbarSize: toolbarSize,
                    containerSize: containerSize,
                    inset: edgeInset,
                    topInset: topInset
                )
                : baseCenter
            let activeDockPosition: ToolbarDockPosition = isDragging ? .floating : settings.toolbarDockPosition
            let activeIsVertical = activeDockPosition.isVertical
            let maxToolbarWidth: CGFloat = (activeDockPosition == .top)
                ? max(180, containerSize.width - topHorizontalClearance)
                : max(220, containerSize.width - edgeInset * 2)

            ZStack(alignment: .topLeading) {
                CustomPencilToolbar(
                    session: session,
                    isVertical: activeIsVertical,
                    dockPosition: activeDockPosition,
                    isDragging: isDragging,
                    maxAvailableSize: CGSize(
                        width: maxToolbarWidth,
                        height: max(220, containerSize.height - edgeInset * 2)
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
                        if finalCenter.y - toolbarSize.height * 0.5 <= topInset + 28 {
                            let snappedY = Double((topInset + toolbarSize.height * 0.5) / max(1, containerSize.height))
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                settings.toolbarDockPosition = .top
                                settings.toolbarFloatingX = 0.5
                                settings.toolbarFloatingY = snappedY
                                dragStartCenter = nil
                                dragTranslation = .zero
                                isDragging = false
                            }
                        } else {
                            let normalized = FloatingToolbarLayoutEngine.resolveFreePosition(
                                center: finalCenter,
                                toolbarSize: toolbarSize,
                                containerSize: containerSize,
                                inset: edgeInset
                            )
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                settings.toolbarDockPosition = .floating
                                settings.toolbarFloatingX = Double(normalized.x)
                                settings.toolbarFloatingY = Double(normalized.y)
                                dragStartCenter = nil
                                dragTranslation = .zero
                                isDragging = false
                            }
                        }
                    },
                    onDragCancelled: {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            dragStartCenter = nil
                            dragTranslation = .zero
                            isDragging = false
                        }
                    },
                    onInsertStickyNote: onInsertStickyNote,
                    onPasteStickyNote: onPasteStickyNote,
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
}
