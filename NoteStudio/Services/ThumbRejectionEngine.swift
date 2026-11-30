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

struct ThumbTouchClassifier {
    enum Decision: Equatable, Sendable {
        case allow
        case pending
        case reject
    }

    struct Profile: Sendable {
        let palmMajorRadius: CGFloat
        let edgeGripInset: CGFloat
        let edgeThumbMajorRadius: CGFloat
        let edgeDwellSeconds: CFTimeInterval

        static func forSensitivity(_ sensitivity: ThumbRejectionSensitivity) -> Profile? {
            switch sensitivity {
            case .off:
                return nil
            case .low:
                return Profile(
                    palmMajorRadius: 29.0,
                    edgeGripInset: 18.0,
                    edgeThumbMajorRadius: 17.5,
                    edgeDwellSeconds: 0.16
                )
            case .medium:
                return Profile(
                    palmMajorRadius: 23.0,
                    edgeGripInset: 28.0,
                    edgeThumbMajorRadius: 14.0,
                    edgeDwellSeconds: 0.12
                )
            case .high:
                return Profile(
                    palmMajorRadius: 18.5,
                    edgeGripInset: 38.0,
                    edgeThumbMajorRadius: 10.5,
                    edgeDwellSeconds: 0.09
                )
            }
        }
    }

    static func isInEdgeGripZone(point: CGPoint, bounds: CGRect, inset: CGFloat) -> Bool {
        guard bounds.width > 0, bounds.height > 0, inset > 0 else { return false }
        let nearLeft = (point.x - bounds.minX) <= inset
        let nearRight = (bounds.maxX - point.x) <= inset
        let nearBottom = (bounds.maxY - point.y) <= inset
        return nearLeft || nearRight || nearBottom
    }

    static func isNearHorizontalGripEdge(point: CGPoint, bounds: CGRect, inset: CGFloat) -> Bool {
        guard bounds.width > 0, inset > 0 else { return false }
        let nearLeft = (point.x - bounds.minX) <= inset
        let nearRight = (bounds.maxX - point.x) <= inset
        return nearLeft || nearRight
    }

    // ponytail: radius + bezel-zone heuristic; calibrate thresholds per device if needed
    static func evaluateDirectTouch(
        sensitivity: ThumbRejectionSensitivity,
        location: CGPoint,
        startLocation: CGPoint,
        bounds: CGRect,
        majorRadius: CGFloat,
        elapsed: CFTimeInterval,
        isStylusWriting: Bool
    ) -> Decision {
        guard let profile = Profile.forSensitivity(sensitivity),
              bounds.width > 0,
              bounds.height > 0 else {
            return .allow
        }
        if isStylusWriting {
            return .reject
        }
        if majorRadius >= profile.palmMajorRadius {
            return .reject
        }
        let startedInEdge = isInEdgeGripZone(point: startLocation, bounds: bounds, inset: profile.edgeGripInset)
        if startedInEdge && majorRadius >= profile.edgeThumbMajorRadius {
            return .reject
        }
        let dx = location.x - startLocation.x
        let dy = location.y - startLocation.y
        let dist = hypot(dx, dy)
        if dist < 8.0 {
            if startedInEdge && elapsed >= profile.edgeDwellSeconds {
                return .reject
            }
            return .pending
        }
        if isNearHorizontalGripEdge(point: startLocation, bounds: bounds, inset: profile.edgeGripInset) && abs(dx) > abs(dy) {
            return .reject
        }
        return .allow
    }
}

final class ThumbRejectionGestureRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var sensitivityProvider: () -> ThumbRejectionSensitivity = { AppSettings.shared.thumbRejectionSensitivity }

    private struct TrackedDirectTouch {
        let touch: UITouch
        let startLocation: CGPoint
        let startTime: CFTimeInterval
        var maxRadius: CGFloat
    }

    private var trackedTouches: [ObjectIdentifier: TrackedDirectTouch] = [:]
    private var dwellTimer: Timer?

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

    deinit {
        dwellTimer?.invalidate()
    }

    @MainActor
    @discardableResult
    static func installIfNeeded(on view: UIView) -> ThumbRejectionGestureRecognizer {
        if let existing = view.gestureRecognizers?.first(where: { $0 is ThumbRejectionGestureRecognizer }) as? ThumbRejectionGestureRecognizer {
            return existing
        }
        let recognizer = ThumbRejectionGestureRecognizer()
        view.addGestureRecognizer(recognizer)
        return recognizer
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let hostView = view else {
            state = .failed
            return
        }
        let now = CACurrentMediaTime()
        for touch in touches where touch.type == .direct {
            let id = ObjectIdentifier(touch)
            if trackedTouches[id] == nil {
                trackedTouches[id] = TrackedDirectTouch(
                    touch: touch,
                    startLocation: touch.location(in: hostView),
                    startTime: now,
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
        evaluateTrackedTouches(now: now)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard !trackedTouches.isEmpty else { return }
        evaluateTrackedTouches(now: CACurrentMediaTime())
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        for touch in touches {
            trackedTouches.removeValue(forKey: ObjectIdentifier(touch))
        }
        if trackedTouches.isEmpty {
            dwellTimer?.invalidate()
            dwellTimer = nil
            state = (state == .possible) ? .failed : .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        for touch in touches {
            trackedTouches.removeValue(forKey: ObjectIdentifier(touch))
        }
        if trackedTouches.isEmpty {
            dwellTimer?.invalidate()
            dwellTimer = nil
            state = (state == .possible) ? .failed : .cancelled
        }
    }

    override func reset() {
        super.reset()
        dwellTimer?.invalidate()
        dwellTimer = nil
        trackedTouches.removeAll()
    }

    private func evaluateTrackedTouches(now: CFTimeInterval) {
        guard let hostView = view else { return }
        let sensitivity = sensitivityProvider()
        guard let profile = ThumbTouchClassifier.Profile.forSensitivity(sensitivity) else {
            dwellTimer?.invalidate()
            dwellTimer = nil
            if state == .possible {
                state = .failed
            }
            return
        }

        let bounds = hostView.bounds
        let stylusWriting = StylusActivityTracker.shared.isStylusWriting(now: now)
        var allAllowed = !trackedTouches.isEmpty
        var needsEdgeDwellTimer = false

        for (id, entry) in trackedTouches {
            let currentLoc = entry.touch.location(in: hostView)
            let maxRadius = max(entry.maxRadius, entry.touch.majorRadius)
            if maxRadius != entry.maxRadius {
                trackedTouches[id]?.maxRadius = maxRadius
            }
            let decision = ThumbTouchClassifier.evaluateDirectTouch(
                sensitivity: sensitivity,
                location: currentLoc,
                startLocation: entry.startLocation,
                bounds: bounds,
                majorRadius: maxRadius,
                elapsed: max(0, now - entry.startTime),
                isStylusWriting: stylusWriting
            )
            switch decision {
            case .reject:
                dwellTimer?.invalidate()
                dwellTimer = nil
                state = (state == .possible) ? .began : .changed
                return
            case .pending:
                allAllowed = false
                if ThumbTouchClassifier.isInEdgeGripZone(point: entry.startLocation, bounds: bounds, inset: profile.edgeGripInset) {
                    needsEdgeDwellTimer = true
                }
            case .allow:
                break
            }
        }

        if state == .possible {
            if allAllowed {
                dwellTimer?.invalidate()
                dwellTimer = nil
                state = .failed
            } else if needsEdgeDwellTimer && dwellTimer == nil {
                let delay = max(0.02, profile.edgeDwellSeconds + 0.005)
                dwellTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.dwellTimer = nil
                        guard self.state == .possible, !self.trackedTouches.isEmpty else { return }
                        self.evaluateTrackedTouches(now: CACurrentMediaTime())
                    }
                }
            }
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
