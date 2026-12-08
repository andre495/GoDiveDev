import SwiftUI

/// One stop on a top-chrome fade. Opacity is applied as a **mask**, not as alpha inside a
/// `LinearGradient` color stop — gradient alpha on dynamic colors clips to a hard edge.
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

    /// Luminance mask. Black carries coverage; the last stop is clear so the tail actually fades out.
    static func mask(stops: [AppTopChromeFadeStop]) -> LinearGradient {
        LinearGradient(
            stops: stops.map { stop in
                Gradient.Stop(
                    color: stop.opacity <= 0.001 ? Color.clear : Color.black.opacity(stop.opacity),
                    location: stop.location
                )
            },
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Opaque ocean fill whose alpha comes from **`AppTopChromeFadeCurve.mask`**, sized to the band
/// so the fade is not stretched across the screen and clipped.
struct AppTopChromeFadeFill: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let base: Color
    let solid: Color
    let height: CGFloat
    let stops: [AppTopChromeFadeStop]

    var body: some View {
        let band = Rectangle()
            .fill(reduceTransparency ? solid : base)
            .frame(maxWidth: .infinity)
            .frame(height: max(0, height), alignment: .top)
        Group {
            if reduceTransparency {
                band
            } else {
                // Frame first so the mask spans this band, not the full screen behind it.
                band.mask { AppTopChromeFadeCurve.mask(stops: stops) }
            }
        }
        .compositingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
