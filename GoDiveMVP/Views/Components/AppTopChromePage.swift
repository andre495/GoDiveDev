import SwiftUI

/// Safe-area and header measurements for **`AppTopChromePage`** (Activity Log’s formula).
struct AppTopChromePageMetrics: Equatable, Sendable {
    var safeAreaTop: CGFloat
    var safeAreaBottom: CGFloat
    var headerClearance: CGFloat

    var topInset: CGFloat { safeAreaTop + headerClearance }

    var bottomInset: CGFloat { safeAreaBottom + AppTheme.Spacing.md }

    /// Clear pan shield inside **`AppTopChromePage`**.
    ///
    /// The page is already laid out below the status bar, so this is header chrome only.
    /// **`topInset`** (status bar + header) extends past the first list row and steals taps
    /// from short controls there — the trip header when a trip is the top logbook row.
    var chromeHitShieldHeight: CGFloat { headerClearance }
}

/// Activity Log’s page stack: full-bleed content, one top fade, chrome kept in the safe area.
///
/// The reader stays in the top safe area. Scroll surfaces that should reach the screen edge use
/// **`appFullBleedUnderTopChrome()`**. One fade sits above that content and shifts up by the status-bar inset.
struct AppTopChromePage<Content: View, Chrome: View>: View {
    @Binding var headerClearance: CGFloat
    var ignoresKeyboard: Bool
    var content: (AppTopChromePageMetrics) -> Content
    var chrome: (AppTopChromePageMetrics) -> Chrome

    init(
        headerClearance: Binding<CGFloat>,
        ignoresKeyboard: Bool = false,
        @ViewBuilder content: @escaping (AppTopChromePageMetrics) -> Content,
        @ViewBuilder chrome: @escaping (AppTopChromePageMetrics) -> Chrome
    ) {
        _headerClearance = headerClearance
        self.ignoresKeyboard = ignoresKeyboard
        self.content = content
        self.chrome = chrome
    }

    var body: some View {
        GeometryReader { proxy in
            let metrics = AppTopChromePageMetrics(
                safeAreaTop: AppScrollUnderHeaderListLayout.resolvedSafeAreaTop(proxy.safeAreaInsets.top),
                safeAreaBottom: AppScrollUnderHeaderListLayout.resolvedSafeAreaBottom(
                    proxy.safeAreaInsets.bottom
                ),
                headerClearance: headerClearance
            )

            ZStack(alignment: .top) {
                content(metrics)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                LogbookTopChromeScrim(
                    topObstructionHeight: metrics.topInset,
                    featherHeight: CollapsibleInlineTitleHeaderPresentation.listScrollFadeFeatherHeight
                )
                .padding(.top, -metrics.safeAreaTop)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                .zIndex(0.5)

                // Absorbs pans in the chrome band so the header controls stay tappable.
                // Height is chrome only — the reader already starts below the status bar.
                Color.clear
                    .frame(height: metrics.chromeHitShieldHeight)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                    .zIndex(0.75)

                chrome(metrics)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .zIndex(1)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .modifier(AppTopChromeKeyboardIgnore(isEnabled: ignoresKeyboard))
        }
        .ignoresSafeArea(edges: .bottom)
        .onPreferenceChange(AppHeaderMetrics.HeightKey.self) { height in
            if height > 0 { headerClearance = height }
        }
    }
}

private struct AppTopChromeKeyboardIgnore: ViewModifier {
    var isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.ignoresSafeArea(.keyboard, edges: .bottom)
        } else {
            content
        }
    }
}

extension View {
    /// Pulls a scroll surface to the physical top and bottom, same as Activity Log’s page **`TabView`**.
    func appFullBleedUnderTopChrome() -> some View {
        ignoresSafeArea(edges: [.top, .bottom])
    }
}
