import SwiftUI

/// Deep ocean fade over **Explore** map content, under **`ExploreTopChrome`** (light mode).
struct ExploreMapTopChromeScrim: View {
    @Environment(\.colorScheme) private var colorScheme

    /// Safe-area top + measured **`ExploreTopChrome`** height.
    let topObstructionHeight: CGFloat

    /// Same tail as Activity Log (**`listScrollFadeFeatherHeight`**).
    private var feather: CGFloat { CollapsibleInlineTitleHeaderPresentation.listScrollFadeFeatherHeight }

    private var bandHeight: CGFloat { topObstructionHeight + feather }

    private var usesLightMapChrome: Bool { colorScheme == .light }

    var body: some View {
        AppTopChromeFadeFill(
            base: usesLightMapChrome
                ? AppTheme.Colors.mapChromeScrimBase
                : AppTheme.Colors.listTopChromeScrimBase,
            solid: usesLightMapChrome
                ? AppTheme.Colors.exploreMapTopChromeScrimSolid
                : AppTheme.Colors.listTopChromeScrimSolid,
            height: bandHeight,
            stops: AppTopChromeFadeCurve.tallChrome
        )
    }
}
