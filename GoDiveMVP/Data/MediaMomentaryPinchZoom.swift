import CoreGraphics
import Foundation

/// Pinch zoom for fullscreen and landscape activity media.
///
/// The scale tracks the fingers and **stays** when they lift. Pinching back to **`minimumScale`**
/// clears the pan. Playback is not paused. One-finger paging and swipe-to-dismiss stay available
/// at identity scale because a pinch suppresses those drags only while the two-finger gesture
/// (and its ending event) is active. While the zoom is held, one-finger drags pan instead.
enum MediaMomentaryPinchZoom: Sendable {
    static let identityScale: CGFloat = 1
    static let minimumScale: CGFloat = 1
    static let maximumScale: CGFloat = 4
    static let panMinimumDistance: CGFloat = 12

    struct Anchor: Sendable, Equatable {
        var x: CGFloat
        var y: CGFloat

        static let center = Anchor(x: 0.5, y: 0.5)
    }

    struct Transform: Sendable, Equatable {
        var scale: CGFloat
        var offset: CGSize

        static let identity = Transform(scale: identityScale, offset: .zero)

        var holdsZoom: Bool { scale > identityScale }
    }

    struct PinchBaseline: Sendable, Equatable {
        var scale: CGFloat
        var offset: CGSize
        var anchor: Anchor
    }

    /// Pinch-in stops at **`minimumScale`** so a close pinch does not shrink the media into the dismiss gesture.
    static func clampedScale(_ magnification: CGFloat) -> CGFloat {
        guard magnification.isFinite else { return identityScale }
        return min(maximumScale, max(minimumScale, magnification))
    }

    /// **`magnification`** is relative to the start of this pinch, so a held zoom multiplies again.
    static func magnifiedScale(baseline: CGFloat, magnification: CGFloat) -> CGFloat {
        guard baseline.isFinite else { return identityScale }
        return clampedScale(baseline * magnification)
    }

    static func unitAnchor(x: CGFloat, y: CGFloat) -> Anchor {
        Anchor(
            x: min(1, max(0, x.isFinite ? x : 0.5)),
            y: min(1, max(0, y.isFinite ? y : 0.5))
        )
    }

    /// Scale around **`baseline.anchor`** without moving that point, then keep the image covering the view.
    static func transform(
        baseline: PinchBaseline,
        magnification: CGFloat,
        bounds: CGSize
    ) -> Transform {
        let scale = magnifiedScale(baseline: baseline.scale, magnification: magnification)
        guard scale > identityScale else { return .identity }
        guard bounds.width > 1, bounds.height > 1 else {
            return Transform(scale: scale, offset: baseline.offset)
        }
        let localX = (baseline.anchor.x - 0.5) * bounds.width
        let localY = (baseline.anchor.y - 0.5) * bounds.height
        let offset = clampedOffset(
            CGSize(
                width: baseline.offset.width + localX * (baseline.scale - scale),
                height: baseline.offset.height + localY * (baseline.scale - scale)
            ),
            scale: scale,
            bounds: bounds
        )
        return Transform(scale: scale, offset: offset)
    }

    /// Drops a sub-identity result so release never sits on a fractional reset.
    static func settled(_ transform: Transform) -> Transform {
        guard transform.scale > identityScale else { return .identity }
        return transform
    }

    static func clampedOffset(_ offset: CGSize, scale: CGFloat, bounds: CGSize) -> CGSize {
        guard scale > identityScale,
              bounds.width > 1,
              bounds.height > 1,
              offset.width.isFinite,
              offset.height.isFinite
        else { return .zero }
        let maxX = (scale - 1) * bounds.width / 2
        let maxY = (scale - 1) * bounds.height / 2
        return CGSize(
            width: min(maxX, max(-maxX, offset.width)),
            height: min(maxY, max(-maxY, offset.height))
        )
    }

    static func panned(
        _ baseline: CGSize,
        translation: CGSize,
        scale: CGFloat,
        bounds: CGSize
    ) -> CGSize {
        guard translation.width.isFinite, translation.height.isFinite else {
            return clampedOffset(baseline, scale: scale, bounds: bounds)
        }
        return clampedOffset(
            CGSize(
                width: baseline.width + translation.width,
                height: baseline.height + translation.height
            ),
            scale: scale,
            bounds: bounds
        )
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
