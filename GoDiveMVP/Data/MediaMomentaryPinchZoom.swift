import CoreGraphics
import Foundation

/// Temporary pinch zoom for fullscreen photo and video viewers.
///
/// The scale tracks the fingers and returns to identity when the pinch ends — it does not stick,
/// and it does not pause playback. One-finger paging and swipe-to-dismiss stay available because
/// a pinch suppresses those drags only while the two-finger gesture (and its ending event) is active.
enum MediaMomentaryPinchZoom: Sendable {
    static let identityScale: CGFloat = 1
    static let minimumScale: CGFloat = 1
    static let maximumScale: CGFloat = 4

    struct Anchor: Sendable, Equatable {
        var x: CGFloat
        var y: CGFloat

        static let center = Anchor(x: 0.5, y: 0.5)
    }

    /// Pinch-in stops at **`minimumScale`** so a close pinch does not shrink the media into the dismiss gesture.
    static func clampedScale(_ magnification: CGFloat) -> CGFloat {
        guard magnification.isFinite else { return identityScale }
        return min(maximumScale, max(minimumScale, magnification))
    }

    /// Unit anchor in the media view. Fixed for the gesture so the point under the fingers stays put.
    static func anchor(location: CGPoint, bounds: CGSize) -> Anchor {
        guard bounds.width > 1, bounds.height > 1, location.x.isFinite, location.y.isFinite else {
            return .center
        }
        return Anchor(
            x: min(1, max(0, location.x / bounds.width)),
            y: min(1, max(0, location.y / bounds.height))
        )
    }

    /// Suppresses pager / dismiss drags that share the pinch, including the drag's end event.
    struct DragSuppression: Sendable, Equatable {
        /// Catches a swipe callback that arrives just after the fingers lift.
        static let tailWindow: TimeInterval = 0.25

        private(set) var isPinchActive = false
        private(set) var swallowsDragEnd = false
        private(set) var suppressDragUntil: TimeInterval?

        mutating func pinchBegan() {
            isPinchActive = true
            swallowsDragEnd = true
            suppressDragUntil = nil
        }

        mutating func pinchEnded(dragInProgress: Bool, now: TimeInterval) {
            isPinchActive = false
            if !dragInProgress {
                swallowsDragEnd = false
            }
            if now.isFinite {
                suppressDragUntil = now + Self.tailWindow
            }
        }

        func appliesDragTranslation(now: TimeInterval) -> Bool {
            if isPinchActive || swallowsDragEnd { return false }
            if let suppressDragUntil, now.isFinite, now < suppressDragUntil { return false }
            return true
        }

        /// `true` when this drag end belongs to the pinch and must not change pages or dismiss.
        mutating func consumeDragEndIfNeeded(now: TimeInterval) -> Bool {
            let withinTail = suppressDragUntil.map { now.isFinite && now < $0 } ?? false
            let swallow = swallowsDragEnd || isPinchActive || withinTail
            swallowsDragEnd = false
            if !withinTail {
                suppressDragUntil = nil
            }
            return swallow
        }
    }

    /// A pinch's finger-up can be delivered as a tap. Ignore taps through a short window after release.
    struct TapGuard: Sendable, Equatable {
        static let window: TimeInterval = 0.35

        private(set) var suppressUntil: TimeInterval?

        /// Covers the whole pinch, so a finger-up tap is ignored even if it is delivered before `.ended`.
        mutating func pinchBegan(now: TimeInterval) {
            guard now.isFinite else { return }
            suppressUntil = now + 86_400
        }

        mutating func pinchEnded(now: TimeInterval) {
            guard now.isFinite else { return }
            suppressUntil = now + Self.window
        }

        func shouldIgnoreTap(isPinchActive: Bool, now: TimeInterval) -> Bool {
            if isPinchActive { return true }
            guard now.isFinite, let suppressUntil else { return false }
            return now < suppressUntil
        }
    }
}
