import SwiftUI
import UIKit

/// Horizontal tab swipe for the overview sheet. Declines touches that start in a marine-life
/// or buddy chip row so that row's scroll wins over map / tank / media paging.
struct DiveActivityOverviewHorizontalTabSwipeGesture: UIGestureRecognizerRepresentable {
    var onEnded: (CGSize) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(onEnded: onEnded)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.name = "DiveActivityOverview.HorizontalTabSwipe"
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delegate = context.coordinator
        context.coordinator.onEnded = onEnded
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .ended else { return }
        let translation = recognizer.translation(in: recognizer.view)
        context.coordinator.onEnded(CGSize(width: translation.x, height: translation.y))
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onEnded: (CGSize) -> Void

        init(onEnded: @escaping (CGSize) -> Void) {
            self.onEnded = onEnded
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            guard let touched = touch.view else { return true }
            return !DiveActivityOverviewChipRowPanClaim.touchClaimsChipRow(touched)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let view = gestureRecognizer.view else { return true }
            let point = gestureRecognizer.location(in: view)
            guard let hit = view.hitTest(point, with: nil) else { return true }
            return !DiveActivityOverviewChipRowPanClaim.touchClaimsChipRow(hit)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

/// Marks the horizontal scroll view that contains this anchor so the tab swipe leaves it alone.
struct DiveActivityOverviewChipRowPanClaimAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> DiveActivityOverviewChipRowPanClaimView {
        let view = DiveActivityOverviewChipRowPanClaimView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ uiView: DiveActivityOverviewChipRowPanClaimView, context: Context) {
        uiView.syncClaim()
    }
}

extension View {
    /// Place on content **inside** a marine-life or buddy horizontal `ScrollView`.
    func claimsActivityOverviewTabSwipe() -> some View {
        background {
            DiveActivityOverviewChipRowPanClaimAnchor()
        }
    }
}

final class DiveActivityOverviewChipRowPanClaimView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncClaim()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncClaim()
    }

    func syncClaim() {
        guard let scroll = DiveActivityOverviewChipRowPanClaim.enclosingScrollView(from: self) else { return }
        if DiveActivityOverviewTabPagerPresentation.shouldMarkEnclosingScrollView(
            bounds: scroll.bounds.size,
            contentSize: scroll.contentSize
        ) {
            DiveActivityOverviewChipRowPanClaim.mark(scroll)
        } else if scroll.bounds.height >= DiveActivityOverviewTabPagerPresentation.chipRowMaximumHeight {
            // Anchor resolved to the sheet scroller (tall). Do not keep a claim made while it was short.
            DiveActivityOverviewChipRowPanClaim.unmark(scroll)
        }
    }
}

enum DiveActivityOverviewChipRowPanClaim {
    nonisolated(unsafe) private static var markKey: UInt8 = 0

    @MainActor
    static func mark(_ view: UIView) {
        objc_setAssociatedObject(view, &markKey, true as NSNumber, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    @MainActor
    static func unmark(_ view: UIView) {
        objc_setAssociatedObject(view, &markKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    @MainActor
    static func isMarked(_ view: UIView) -> Bool {
        (objc_getAssociatedObject(view, &markKey) as? NSNumber)?.boolValue == true
    }

    /// First `UIScrollView` above the anchor. Inside chip-row content, that is the row — not the sheet.
    @MainActor
    static func enclosingScrollView(from anchor: UIView) -> UIScrollView? {
        var current = anchor.superview
        while let node = current {
            if let scroll = node as? UIScrollView {
                return scroll
            }
            current = node.superview
        }
        return nil
    }

    /// Tab swipe yields when the touch is in a marked chip row, or in an unmarked horizontal chip scroller.
    @MainActor
    static func touchClaimsChipRow(_ view: UIView) -> Bool {
        var current: UIView? = view
        while let node = current {
            if isMarked(node) { return true }
            if let scroll = node as? UIScrollView {
                if DiveActivityOverviewTabPagerPresentation.isHorizontalChipRowScrollView(
                    bounds: scroll.bounds.size,
                    contentSize: scroll.contentSize
                ) {
                    return true
                }
                if scroll.bounds.height >= DiveActivityOverviewTabPagerPresentation.chipRowMaximumHeight {
                    return false
                }
            }
            current = node.superview
        }
        return false
    }
}
