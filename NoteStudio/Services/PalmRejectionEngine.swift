import CoreGraphics
import Foundation
import QuartzCore
import UIKit

@MainActor
final class StylusActivityTracker {
    static let shared = StylusActivityTracker()

    private var activeSources: Set<ObjectIdentifier> = []
    private(set) var lastStylusLiftTime: CFTimeInterval = -1000
    let postStrokeGraceInterval: CFTimeInterval = 0.28

    func beginStylusTouch(source: AnyObject, now: CFTimeInterval = CACurrentMediaTime()) {
        activeSources.insert(ObjectIdentifier(source))
    }

    func recordStylusActivity(source: AnyObject) {
        activeSources.insert(ObjectIdentifier(source))
    }

    func endStylusTouch(source: AnyObject, now: CFTimeInterval = CACurrentMediaTime()) {
        if activeSources.remove(ObjectIdentifier(source)) != nil {
            lastStylusLiftTime = now
        }
    }

    func isStylusWriting(now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        !activeSources.isEmpty || (now - lastStylusLiftTime) < postStrokeGraceInterval
    }

    func resetForTesting() {
        activeSources.removeAll()
        lastStylusLiftTime = -1000
    }
}

struct PalmTouchClassifier {
    enum Decision: Equatable, Sendable {
        case allow
        case pending
        case reject
    }

    static func palmRadiusThreshold(for sensitivity: PalmRejectionSensitivity) -> CGFloat? {
        switch sensitivity {
        case .off: return nil
        case .low: return 42.0
        case .medium: return 34.0
        case .high: return 28.0
        }
    }

    // ponytail: active-stylus + broad palm majorRadius heuristic; calibrate thresholds if needed
    static func evaluateDirectTouch(
        sensitivity: PalmRejectionSensitivity,
        location: CGPoint,
        startLocation: CGPoint,
        majorRadius: CGFloat,
        isStylusWriting: Bool
    ) -> Decision {
        guard let palmRadius = palmRadiusThreshold(for: sensitivity) else {
            return .allow
        }
        if isStylusWriting {
            return .reject
        }
        if majorRadius >= palmRadius {
            return .reject
        }
        let dist = hypot(location.x - startLocation.x, location.y - startLocation.y)
        return dist < 6.0 ? .pending : .allow
    }
}

final class PalmRejectionGestureRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var sensitivityProvider: () -> PalmRejectionSensitivity = { AppSettings.shared.palmRejectionSensitivity }

    private struct TrackedDirectTouch {
        let touch: UITouch
        let startLocation: CGPoint
        var maxRadius: CGFloat
    }

    private var trackedTouches: [ObjectIdentifier: TrackedDirectTouch] = [:]

    convenience init() {
        self.init(target: nil, action: nil)
    }

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    @MainActor
    @discardableResult
    static func installIfNeeded(on view: UIView) -> PalmRejectionGestureRecognizer {
        if let existing = view.gestureRecognizers?.first(where: { $0 is PalmRejectionGestureRecognizer }) as? PalmRejectionGestureRecognizer {
            return existing
        }
        let recognizer = PalmRejectionGestureRecognizer()
        view.addGestureRecognizer(recognizer)
        return recognizer
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let hostView = view else {
            state = .failed
            return
        }
        for touch in touches where touch.type == .direct {
            let id = ObjectIdentifier(touch)
            if trackedTouches[id] == nil {
                trackedTouches[id] = TrackedDirectTouch(
                    touch: touch,
                    startLocation: touch.location(in: hostView),
                    maxRadius: touch.majorRadius
                )
            }
        }
        guard !trackedTouches.isEmpty else {
            if state == .possible {
                state = .failed
            }
            return
        }
        evaluateTrackedTouches()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard !trackedTouches.isEmpty else { return }
        evaluateTrackedTouches()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        for touch in touches {
            trackedTouches.removeValue(forKey: ObjectIdentifier(touch))
        }
        if trackedTouches.isEmpty {
            state = (state == .possible) ? .failed : .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        for touch in touches {
            trackedTouches.removeValue(forKey: ObjectIdentifier(touch))
        }
        if trackedTouches.isEmpty {
            state = (state == .possible) ? .failed : .cancelled
        }
    }

    override func reset() {
        super.reset()
        trackedTouches.removeAll()
    }

    private func evaluateTrackedTouches() {
        guard let hostView = view else { return }
        let sensitivity = sensitivityProvider()
        guard PalmTouchClassifier.palmRadiusThreshold(for: sensitivity) != nil else {
            if state == .possible {
                state = .failed
            }
            return
        }

        let stylusWriting = StylusActivityTracker.shared.isStylusWriting()
        var allAllowed = !trackedTouches.isEmpty

        for (id, entry) in trackedTouches {
            let currentLoc = entry.touch.location(in: hostView)
            let maxRadius = max(entry.maxRadius, entry.touch.majorRadius)
            if maxRadius != entry.maxRadius {
                trackedTouches[id]?.maxRadius = maxRadius
            }
            let decision = PalmTouchClassifier.evaluateDirectTouch(
                sensitivity: sensitivity,
                location: currentLoc,
                startLocation: entry.startLocation,
                majorRadius: maxRadius,
                isStylusWriting: stylusWriting
            )
            switch decision {
            case .reject:
                state = (state == .possible) ? .began : .changed
                return
            case .pending:
                allAllowed = false
            case .allow:
                break
            }
        }

        if state == .possible && allAllowed {
            state = .failed
        }
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard touch.type == .direct else { return false }
        guard sensitivityProvider() != .off else { return false }
        if touch.view is UIControl || touch.view is UITextView || touch.view is UITextField {
            return false
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === self else { return false }
        if otherGestureRecognizer is UIPanGestureRecognizer || otherGestureRecognizer is UIPinchGestureRecognizer {
            return otherGestureRecognizer.view is UIScrollView
        }
        if let tap = otherGestureRecognizer as? UITapGestureRecognizer, tap.numberOfTapsRequired == 2 {
            return true
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if otherGestureRecognizer is UIPanGestureRecognizer || otherGestureRecognizer is UIPinchGestureRecognizer {
            return !(otherGestureRecognizer.view is UIScrollView)
        }
        if let tap = otherGestureRecognizer as? UITapGestureRecognizer, tap.numberOfTapsRequired == 2 {
            return false
        }
        return true
    }
}
