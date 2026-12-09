import SwiftUI
#if canImport(UIKit)
import UIKit
import ObjectiveC
#endif

/// One stop on a top-chrome fade. Alpha is applied on a **`CAGradientLayer`** color, not a SwiftUI mask.
struct AppTopChromeFadeStop: Equatable, Sendable {
    var opacity: Double
    var location: CGFloat
}

enum AppTopChromeFadeCurve {
    /// Tall fade under logbook / field guide / search / notifications / explore list chrome.
    static let tallChrome: [AppTopChromeFadeStop] = [
        .init(opacity: 0.95, location: 0),
        .init(opacity: 0.76, location: 0.24),
        .init(opacity: 0.52, location: 0.48),
        .init(opacity: 0.22, location: 0.72),
        .init(opacity: 0, location: 1),
    ]

    /// Short status-bar feather on list pages and the Explore map.
    static let statusBar: [AppTopChromeFadeStop] = [
        .init(opacity: 0.96, location: 0),
        .init(opacity: 0.72, location: 0.45),
        .init(opacity: 0.34, location: 0.78),
        .init(opacity: 0, location: 1),
    ]

    /// Mostly transparent brand-header feather. Peaks at **`AppStatusBarEdgeScrimMetrics.brandHeaderMaxScrimOpacity`**.
    static var brandStatusBar: [AppTopChromeFadeStop] {
        let peak = AppStatusBarEdgeScrimMetrics.brandHeaderMaxScrimOpacity
        return [
            .init(opacity: peak, location: 0),
            .init(opacity: peak * 0.38, location: 0.12),
            .init(opacity: peak * 0.30, location: 0.42),
            .init(opacity: peak * 0.18, location: 0.72),
            .init(opacity: peak * 0.08, location: 0.90),
            .init(opacity: 0, location: 1),
        ]
    }
}

/// Ocean fill faded with **`CAGradientLayer`** alpha. SwiftUI gradient masks flatten to a hard edge
/// on current iOS 26, and the system scroll-edge **`.hard`** style paints this same solid band.
struct AppTopChromeFadeFill: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let base: Color
    let solid: Color
    let height: CGFloat
    let stops: [AppTopChromeFadeStop]

    var body: some View {
        AppTopChromeFadeLayer(
            base: base,
            solid: solid,
            isSolid: reduceTransparency,
            stops: stops
        )
        .frame(maxWidth: .infinity)
        .frame(height: max(0, height), alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if canImport(UIKit)
/// Hides the iOS 26 hard scroll-edge band (solid status-bar cutoff) so the custom fade can show.
enum AppTopScrollEdgeEffect {
    private static var didHideKey: UInt8 = 0

    static func hideHardTopBand(in root: UIView) {
        guard objc_getAssociatedObject(root, &didHideKey) == nil else { return }
        var foundScrollView = false
        func walk(_ view: UIView) {
            if let scrollView = view as? UIScrollView {
                scrollView.topEdgeEffect.isHidden = true
                foundScrollView = true
            }
            for subview in view.subviews {
                walk(subview)
            }
        }
        walk(root)
        if foundScrollView {
            objc_setAssociatedObject(root, &didHideKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

private struct AppTopChromeFadeLayer: UIViewRepresentable {
    var base: Color
    var solid: Color
    var isSolid: Bool
    var stops: [AppTopChromeFadeStop]

    func makeUIView(context: Context) -> FadeView {
        FadeView()
    }

    func updateUIView(_ uiView: FadeView, context: Context) {
        uiView.base = UIColor(base)
        uiView.solid = UIColor(solid)
        uiView.isSolid = isSolid
        uiView.stops = stops
        uiView.apply()
    }

    final class FadeView: UIView {
        let gradient = CAGradientLayer()
        var base: UIColor = .clear
        var solid: UIColor = .clear
        var isSolid = false
        var stops: [AppTopChromeFadeStop] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            isOpaque = false
            isUserInteractionEnabled = false
            backgroundColor = .clear
            gradient.startPoint = CGPoint(x: 0.5, y: 0)
            gradient.endPoint = CGPoint(x: 0.5, y: 1)
            layer.insertSublayer(gradient, at: 0)
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: FadeView, _) in
                view.apply()
            }
        }

        required init?(coder: NSCoder) {
            return nil
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            gradient.frame = bounds
        }

        func apply() {
            let traits = traitCollection
            let resolved = (isSolid ? solid : base).resolvedColor(with: traits)
            if isSolid {
                gradient.colors = [resolved.cgColor, resolved.cgColor]
                gradient.locations = [0, 1]
            } else {
                gradient.colors = stops.map { resolved.withAlphaComponent($0.opacity).cgColor }
                gradient.locations = stops.map { NSNumber(value: Double($0.location)) }
            }
        }
    }
}
#endif

extension View {
    /// These screens draw their own top fade. Hide iOS 26’s hard scroll-edge band so it does not cut the content off.
    func appHidesSystemTopScrollEdge() -> some View {
        scrollEdgeEffectHidden(true, for: .top)
    }
}

/// Opaque fade over scrolling logbook rows, under **`LogbookTopChrome`** (status bar + search / **+**).
struct LogbookTopChromeScrim: View {
    /// Safe-area top + measured **`LogbookTopChrome`** height.
    let topObstructionHeight: CGFloat
    /// Fade tail below the chrome row into list content.
    var featherHeight: CGFloat = 52

    private var bandHeight: CGFloat { topObstructionHeight + featherHeight }

    var body: some View {
        AppTopChromeFadeFill(
            base: AppTheme.Colors.listTopChromeScrimBase,
            solid: AppTheme.Colors.listTopChromeScrimSolid,
            height: bandHeight,
            stops: AppTopChromeFadeCurve.tallChrome
        )
    }
}
