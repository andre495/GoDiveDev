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
    /// Scales this view for a pinch and keeps that scale after release.
    ///
    /// **`MagnifyGesture`** is exclusive-before **`drag`**, so a two-finger pinch is claimed
    /// before the one-finger page/dismiss swipe. While the zoom is held, one-finger movement
    /// pans the media instead of paging or dismissing. Pinching back to 1× restores that swipe.
    func mediaMomentaryPinchZoom<Drag: Gesture>(
        isEnabled: Bool = true,
        session: MediaMomentaryPinchZoomSession? = nil,
        before drag: Drag,
        resetToken: AnyHashable? = nil,
        onActiveChange: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        modifier(
            MediaMomentaryPinchZoomModifier(
                isEnabled: isEnabled,
                session: session,
                pagingDrag: drag,
                usesPagingDrag: true,
                resetToken: resetToken,
                onActiveChange: onActiveChange,
                onHeldChange: { _ in },
                onSingleTap: nil
            )
        )
    }

    /// Landscape activity media: pinch holds, and a one-finger drag pans until the scale returns to 1×.
    /// Paging stays with the surrounding scroll view while the zoom is at identity.
    func mediaMomentaryPinchZoom(
        isEnabled: Bool = true,
        session: MediaMomentaryPinchZoomSession? = nil,
        resetToken: AnyHashable? = nil,
        onActiveChange: @escaping (Bool) -> Void = { _ in },
        onHeldChange: @escaping (Bool) -> Void = { _ in },
        onSingleTap: (() -> Void)? = nil
    ) -> some View {
        modifier(
            MediaMomentaryPinchZoomModifier(
                isEnabled: isEnabled,
                session: session,
                pagingDrag: DragGesture(minimumDistance: .infinity),
                usesPagingDrag: false,
                resetToken: resetToken,
                onActiveChange: onActiveChange,
                onHeldChange: onHeldChange,
                onSingleTap: onSingleTap
            )
        )
    }
}

private struct MediaMomentaryPinchZoomModifier<Drag: Gesture>: ViewModifier {
    var isEnabled: Bool
    var session: MediaMomentaryPinchZoomSession?
    var pagingDrag: Drag
    var usesPagingDrag: Bool
    var resetToken: AnyHashable?
    var onActiveChange: (Bool) -> Void
    var onHeldChange: (Bool) -> Void
    var onSingleTap: (() -> Void)?

    @State private var scale: CGFloat = MediaMomentaryPinchZoom.identityScale
    @State private var offset: CGSize = .zero
    @State private var bounds: CGSize = .zero
    @State private var pinchBaseline = MediaMomentaryPinchZoom.PinchBaseline(
        scale: MediaMomentaryPinchZoom.identityScale,
        offset: .zero,
        anchor: .center
    )
    @State private var panBaselineOffset: CGSize = .zero
    @State private var isActive = false
    @State private var holdsZoom = false
    @State private var isPanning = false

    func body(content: Content) -> some View {
        zoomedContent(content)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newBounds in
                guard newBounds != bounds else { return }
                bounds = newBounds
                guard holdsZoom || isActive else { return }
                offset = MediaMomentaryPinchZoom.clampedOffset(offset, scale: scale, bounds: newBounds)
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled {
                    resetToIdentity()
                }
            }
            .onChange(of: resetToken) { _, _ in
                resetToIdentity()
            }
            .onDisappear {
                guard isEnabled else { return }
                resetToIdentity()
            }
    }

    @ViewBuilder
    private func zoomedContent(_ content: Content) -> some View {
        if isEnabled {
            let transformed = content
                .scaleEffect(scale, anchor: .center)
                .offset(offset)
                .animation(nil, value: scale)
                .animation(nil, value: offset)
                .clipped()
            if usesPagingDrag {
                if holdsZoom {
                    transformed.gesture(pinchGesture.exclusively(before: panGesture))
                } else {
                    transformed.gesture(pinchGesture.exclusively(before: pagingDrag))
                }
            } else if holdsZoom {
                transformed
                    .highPriorityGesture(pinchGesture.exclusively(before: panGesture))
                    .simultaneousGesture(tapGesture)
            } else {
                transformed
                    .highPriorityGesture(pinchGesture)
                    .simultaneousGesture(tapGesture)
            }
        } else if usesPagingDrag {
            content.gesture(pagingDrag)
        } else {
            content
        }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                guard bounds.width > 1, bounds.height > 1 else { return }
                let starting = !isActive
                if starting {
                    isPanning = false
                    pinchBaseline = MediaMomentaryPinchZoom.PinchBaseline(
                        scale: scale,
                        offset: offset,
                        anchor: MediaMomentaryPinchZoom.unitAnchor(
                            x: value.startAnchor.x,
                            y: value.startAnchor.y
                        )
                    )
                }
                let next = MediaMomentaryPinchZoom.transform(
                    baseline: pinchBaseline,
                    magnification: value.magnification,
                    bounds: bounds
                )
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    scale = next.scale
                    offset = next.offset
                    isActive = true
                }
                guard starting else { return }
                session?.pinchBegan()
                onActiveChange(true)
            }
            .onEnded { _ in
                guard isActive else { return }
                commitPinch()
            }
    }

    private var panGesture: some Gesture {
        DragGesture(
            minimumDistance: MediaMomentaryPinchZoom.panMinimumDistance,
            coordinateSpace: .local
        )
        .onChanged { value in
            guard holdsZoom, !isActive, bounds.width > 1, bounds.height > 1 else { return }
            if !isPanning {
                panBaselineOffset = offset
                isPanning = true
            }
            let next = MediaMomentaryPinchZoom.panned(
                panBaselineOffset,
                translation: CGSize(width: value.translation.width, height: value.translation.height),
                scale: scale,
                bounds: bounds
            )
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                offset = next
            }
        }
        .onEnded { _ in
            isPanning = false
        }
    }

    private var tapGesture: some Gesture {
        TapGesture().onEnded { _ in
            guard let onSingleTap else { return }
            guard !(session?.shouldIgnoreTap() ?? false) else { return }
            onSingleTap()
        }
    }

    private func commitPinch() {
        let settled = MediaMomentaryPinchZoom.settled(
            MediaMomentaryPinchZoom.Transform(scale: scale, offset: offset)
        )
        let wasHeld = holdsZoom
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scale = settled.scale
            offset = settled.offset
            holdsZoom = settled.holdsZoom
            isActive = false
        }
        session?.pinchEnded()
        onActiveChange(false)
        if wasHeld != settled.holdsZoom {
            onHeldChange(settled.holdsZoom)
        }
    }

    private func resetToIdentity() {
        let shouldNotifyActive = isActive
        let shouldNotifyHeld = holdsZoom
        guard shouldNotifyActive
            || shouldNotifyHeld
            || scale != MediaMomentaryPinchZoom.identityScale
            || offset != .zero
        else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scale = MediaMomentaryPinchZoom.identityScale
            offset = .zero
            holdsZoom = false
            isActive = false
            isPanning = false
        }
        if shouldNotifyActive {
            session?.pinchEnded()
            onActiveChange(false)
        }
        if shouldNotifyHeld {
            onHeldChange(false)
        }
    }
}
