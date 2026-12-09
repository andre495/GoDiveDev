import SwiftUI

/// Main-thread latch shared by the pinch and the fullscreen swipe.
///
/// Updated from the magnify callbacks so paging and dismiss see the pinch in the same event.
final class MediaMomentaryPinchZoomSession {
    private var drag = MediaMomentaryPinchZoom.DragSuppression()
    private var tap = MediaMomentaryPinchZoom.TapGuard()
    private var isDragInProgress = false

    func pinchBegan(now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        drag.pinchBegan()
        tap.pinchBegan(now: now)
    }

    func pinchEnded(now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        drag.pinchEnded(dragInProgress: isDragInProgress, now: now)
        tap.pinchEnded(now: now)
    }

    func dragChanged() {
        isDragInProgress = true
    }

    var appliesDragTranslation: Bool {
        drag.appliesDragTranslation(now: Date().timeIntervalSinceReferenceDate)
    }

    func consumeDragEndIfNeeded() -> Bool {
        let ignore = drag.consumeDragEndIfNeeded(now: Date().timeIntervalSinceReferenceDate)
        isDragInProgress = false
        return ignore
    }

    func shouldIgnoreTap(now: TimeInterval = Date().timeIntervalSinceReferenceDate) -> Bool {
        tap.shouldIgnoreTap(isPinchActive: drag.isPinchActive, now: now)
    }
}

extension View {
    /// Scales this view for a pinch, then snaps back on release.
    ///
    /// **`MagnifyGesture`** is exclusive-before **`drag`**, so a two-finger pinch is claimed
    /// before the one-finger page/dismiss swipe can treat the movement as a scroll.
    func mediaMomentaryPinchZoom<Drag: Gesture>(
        isEnabled: Bool = true,
        session: MediaMomentaryPinchZoomSession? = nil,
        before drag: Drag,
        onActiveChange: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        modifier(
            MediaMomentaryPinchZoomModifier(
                isEnabled: isEnabled,
                session: session,
                drag: drag,
                onActiveChange: onActiveChange
            )
        )
    }
}

private struct MediaMomentaryPinchZoomModifier<Drag: Gesture>: ViewModifier {
    var isEnabled: Bool
    var session: MediaMomentaryPinchZoomSession?
    var drag: Drag
    var onActiveChange: (Bool) -> Void

    @State private var scale: CGFloat = MediaMomentaryPinchZoom.identityScale
    @State private var anchor = MediaMomentaryPinchZoom.Anchor.center
    @State private var isActive = false

    func body(content: Content) -> some View {
        let scaled = content
            .scaleEffect(scale, anchor: UnitPoint(x: anchor.x, y: anchor.y))
            .animation(nil, value: scale)
        Group {
            if isEnabled {
                scaled.gesture(pinchThenDrag)
            } else {
                scaled.gesture(drag)
            }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                endPinch()
            }
        }
        .onDisappear {
            endPinch()
        }
    }

    private var pinchThenDrag: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                let starting = !isActive
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    anchor = MediaMomentaryPinchZoom.Anchor(
                        x: value.startAnchor.x,
                        y: value.startAnchor.y
                    )
                    scale = MediaMomentaryPinchZoom.clampedScale(value.magnification)
                    isActive = true
                }
                guard starting else { return }
                session?.pinchBegan()
                onActiveChange(true)
            }
            .onEnded { _ in
                endPinch()
            }
            .exclusively(before: drag)
    }

    private func endPinch() {
        let shouldNotify = isActive || scale != MediaMomentaryPinchZoom.identityScale
        guard shouldNotify else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scale = MediaMomentaryPinchZoom.identityScale
            anchor = .center
            isActive = false
        }
        session?.pinchEnded()
        onActiveChange(false)
    }
}
