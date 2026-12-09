import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Main-thread latch shared by the pinch recognizer and SwiftUI drag/tap handlers.
///
/// Updated from the UIKit pinch callback so paging and dismiss see the pinch in the same event,
/// without waiting for another SwiftUI render.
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
    /// Scales this view while two fingers are down, then snaps back to identity on release.
    ///
    /// Uses a UIKit pinch recognizer installed beside the content. A SwiftUI magnification gesture
    /// on a paging `ScrollView` takes the touch stream and blocks one-finger swipes.
    func mediaMomentaryPinchZoom(
        isEnabled: Bool = true,
        session: MediaMomentaryPinchZoomSession? = nil,
        onActiveChange: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        modifier(
            MediaMomentaryPinchZoomModifier(
                isEnabled: isEnabled,
                session: session,
                onActiveChange: onActiveChange
            )
        )
    }
}

private struct MediaMomentaryPinchZoomModifier: ViewModifier {
    var isEnabled: Bool
    var session: MediaMomentaryPinchZoomSession?
    var onActiveChange: (Bool) -> Void

    @State private var scale: CGFloat = MediaMomentaryPinchZoom.identityScale
    @State private var anchor = MediaMomentaryPinchZoom.Anchor.center
    @State private var isActive = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: UnitPoint(x: anchor.x, y: anchor.y))
            .animation(nil, value: scale)
            .background {
                #if canImport(UIKit)
                MediaMomentaryPinchZoomInstaller(
                    isEnabled: isEnabled,
                    scale: $scale,
                    anchor: $anchor,
                    isActive: $isActive,
                    session: session,
                    onActiveChange: onActiveChange
                )
                #endif
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled {
                    reset()
                }
            }
            .onDisappear {
                reset()
            }
    }

    private func reset() {
        guard isActive || scale != MediaMomentaryPinchZoom.identityScale else { return }
        let wasActive = isActive
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scale = MediaMomentaryPinchZoom.identityScale
            anchor = .center
            isActive = false
        }
        guard wasActive else { return }
        session?.pinchEnded()
        onActiveChange(false)
    }
}

#if canImport(UIKit)
private struct MediaMomentaryPinchZoomInstaller: UIViewRepresentable {
    var isEnabled: Bool
    @Binding var scale: CGFloat
    @Binding var anchor: MediaMomentaryPinchZoom.Anchor
    @Binding var isActive: Bool
    var session: MediaMomentaryPinchZoomSession?
    var onActiveChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MediaMomentaryPinchZoomHostView {
        let view = MediaMomentaryPinchZoomHostView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: MediaMomentaryPinchZoomHostView, context: Context) {
        context.coordinator.bind(
            scale: $scale,
            anchor: $anchor,
            isActive: $isActive,
            session: session,
            onActiveChange: onActiveChange
        )
        uiView.coordinator = context.coordinator
        uiView.isPinchEnabled = isEnabled
        uiView.installIfNeeded()
    }

    static func dismantleUIView(_ uiView: MediaMomentaryPinchZoomHostView, coordinator: Coordinator) {
        uiView.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var scale: Binding<CGFloat> = .constant(MediaMomentaryPinchZoom.identityScale)
        var anchor: Binding<MediaMomentaryPinchZoom.Anchor> = .constant(.center)
        var isActive: Binding<Bool> = .constant(false)
        var session: MediaMomentaryPinchZoomSession?
        var onActiveChange: (Bool) -> Void = { _ in }
        var fixedAnchor = MediaMomentaryPinchZoom.Anchor.center

        private struct SuspendedScroll {
            weak var scrollView: UIScrollView?
            var wasEnabled: Bool
        }

        private var suspendedScrolls: [SuspendedScroll] = []

        func bind(
            scale: Binding<CGFloat>,
            anchor: Binding<MediaMomentaryPinchZoom.Anchor>,
            isActive: Binding<Bool>,
            session: MediaMomentaryPinchZoomSession?,
            onActiveChange: @escaping (Bool) -> Void
        ) {
            self.scale = scale
            self.anchor = anchor
            self.isActive = isActive
            self.session = session
            self.onActiveChange = onActiveChange
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began:
                fixedAnchor = MediaMomentaryPinchZoom.anchor(
                    location: recognizer.location(in: recognizer.view),
                    bounds: recognizer.view?.bounds.size ?? .zero
                )
                apply(scale: MediaMomentaryPinchZoom.clampedScale(recognizer.scale), anchor: fixedAnchor)
                suspendAncestorScrolling(from: recognizer.view)
                guard !isActive.wrappedValue else { return }
                isActive.wrappedValue = true
                session?.pinchBegan()
                onActiveChange(true)
            case .changed:
                apply(scale: MediaMomentaryPinchZoom.clampedScale(recognizer.scale), anchor: fixedAnchor)
                suspendAncestorScrolling(from: recognizer.view)
            case .ended, .cancelled, .failed:
                finish(recognizer)
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        func cancelActivePinch() {
            guard isActive.wrappedValue else {
                restoreAncestorScrolling()
                return
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                anchor.wrappedValue = .center
                scale.wrappedValue = MediaMomentaryPinchZoom.identityScale
                isActive.wrappedValue = false
            }
            restoreAncestorScrolling()
            session?.pinchEnded()
            onActiveChange(false)
        }

        func restoreAncestorScrolling() {
            for entry in suspendedScrolls {
                entry.scrollView?.isScrollEnabled = entry.wasEnabled
            }
            suspendedScrolls.removeAll()
        }

        private func apply(scale: CGFloat, anchor: MediaMomentaryPinchZoom.Anchor) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.anchor.wrappedValue = anchor
                self.scale.wrappedValue = scale
            }
        }

        private func finish(_ recognizer: UIPinchGestureRecognizer) {
            let wasActive = isActive.wrappedValue
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                anchor.wrappedValue = .center
                scale.wrappedValue = MediaMomentaryPinchZoom.identityScale
                isActive.wrappedValue = false
            }
            recognizer.scale = 1
            restoreAncestorScrolling()
            guard wasActive else { return }
            session?.pinchEnded()
            onActiveChange(false)
        }

        private func suspendAncestorScrolling(from view: UIView?) {
            var current = view
            while let candidate = current {
                if let scroll = candidate as? UIScrollView {
                    if let index = suspendedScrolls.firstIndex(where: { $0.scrollView === scroll }) {
                        scroll.isScrollEnabled = false
                        _ = index
                    } else {
                        suspendedScrolls.append(
                            SuspendedScroll(scrollView: scroll, wasEnabled: scroll.isScrollEnabled)
                        )
                        scroll.isScrollEnabled = false
                    }
                }
                current = candidate.superview
            }
        }
    }
}

private final class MediaMomentaryPinchZoomHostView: UIView {
    weak var coordinator: MediaMomentaryPinchZoomInstaller.Coordinator?
    var isPinchEnabled = true {
        didSet { pinchRecognizer?.isEnabled = isPinchEnabled }
    }

    private var pinchRecognizer: UIPinchGestureRecognizer?
    private weak var installedHost: UIView?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            detach()
        } else {
            installIfNeeded()
        }
    }

    func installIfNeeded() {
        guard let host = superview, window != nil, let coordinator else { return }
        if installedHost === host, pinchRecognizer != nil {
            pinchRecognizer?.isEnabled = isPinchEnabled
            return
        }
        detach()
        enableMultipleTouch(from: host)
        let pinch = UIPinchGestureRecognizer(
            target: coordinator,
            action: #selector(MediaMomentaryPinchZoomInstaller.Coordinator.handlePinch(_:))
        )
        pinch.cancelsTouchesInView = false
        pinch.delaysTouchesBegan = false
        pinch.delaysTouchesEnded = false
        pinch.delegate = coordinator
        pinch.isEnabled = isPinchEnabled
        host.addGestureRecognizer(pinch)
        pinchRecognizer = pinch
        installedHost = host
    }

    func detach() {
        coordinator?.cancelActivePinch()
        if let pinchRecognizer, let installedHost {
            installedHost.removeGestureRecognizer(pinchRecognizer)
        }
        pinchRecognizer = nil
        installedHost = nil
    }

    private func enableMultipleTouch(from view: UIView) {
        var current: UIView? = view
        while let candidate = current {
            candidate.isMultipleTouchEnabled = true
            current = candidate.superview
        }
    }
}
#endif
