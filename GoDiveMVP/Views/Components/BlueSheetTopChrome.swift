import SwiftUI

// MARK: - Fade layer

enum BlueSheetTopChromeFadeStyle: Sendable {
    case homeHero
    case detailTop
}

/// Status-bar + optional hero fade behind blue-sheet top chrome.
struct BlueSheetTopChromeFadeLayer: View {
    let safeTop: CGFloat
    let topInset: CGFloat
    let style: BlueSheetTopChromeFadeStyle

    var body: some View {
        switch style {
        case .homeHero:
            LogbookTopChromeScrim(
                topObstructionHeight: topInset,
                featherHeight: BlueSheetTopChromePresentation.HomeHeroFade.logbookScrimFeather
            )
                .padding(.top, -safeTop)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                .zIndex(0.5)
        case .detailTop:
            EmptyView()
        }
    }
}

// MARK: - Home tab root

/// GoDive header + **homeHeroFade** + trailing profile (or other actions) + optional leading actions (notifications bell).
struct BlueSheetHomeTopChrome<Leading: View, Trailing: View>: View {
    let safeTop: CGFloat
    let topInset: CGFloat
    let title: String

    let trailingContent: () -> Trailing
    let leadingContent: () -> Leading

    init(
        safeTop: CGFloat,
        topInset: CGFloat,
        title: String,
        @ViewBuilder trailingContent: @escaping () -> Trailing,
        @ViewBuilder leadingContent: @escaping () -> Leading
    ) {
        self.safeTop = safeTop
        self.topInset = topInset
        self.title = title
        self.trailingContent = trailingContent
        self.leadingContent = leadingContent
    }

    var body: some View {
        // Fade is a non-hittable background — do not ZStack it as a taller sibling or the
        // feather band becomes a dead zone over featured media under the wordmark.
        AppHeader(
            title: title,
            showsBackButton: false,
            statusBarSafeAreaTop: safeTop,
            blocksHitsInEmptyChrome: BlueSheetTopChromePresentation.homeHeaderBlocksHitsInEmptyChrome,
            trailingContent: { trailingContent() },
            leadingContent: { leadingContent() }
        )
        .frame(maxWidth: .infinity, alignment: .top)
        .background(alignment: .top) {
            BlueSheetTopChromeFadeLayer(
                safeTop: safeTop,
                topInset: topInset,
                style: .homeHero
            )
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

extension BlueSheetHomeTopChrome where Leading == EmptyView {
    init(
        safeTop: CGFloat,
        topInset: CGFloat,
        title: String,
        @ViewBuilder trailingContent: @escaping () -> Trailing
    ) {
        self.init(
            safeTop: safeTop,
            topInset: topInset,
            title: title,
            trailingContent: trailingContent,
            leadingContent: { EmptyView() }
        )
    }
}

// MARK: - Pushed detail

/// Scalable **Edit** trailing action for detail top chrome.
struct BlueSheetDetailEditAction: View {
    var isEnabled: Bool = true
    let action: () -> Void
    let accessibilityIdentifier: String
    var accessibilityLabel: String?
    var style: AppEditToolbarButtonStyle = .textLabel

    var body: some View {
        AppEditToolbarButton(
            action: action,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityLabel: accessibilityLabel,
            style: style
        )
        .disabled(!isEnabled)
    }
}

/// Back + optional **Edit** row with **detailTopFade** (short status-bar scrim via list feather).
struct BlueSheetDetailTopChrome: View {
    let safeTop: CGFloat
    let topInset: CGFloat
    /// When **`false`**, trailing **Edit** is omitted (e.g. OpenDiveMap / read-only detail).
    var showsEditAction: Bool = true
    var isEditEnabled: Bool = true
    var onSettings: (() -> Void)? = nil
    var settingsAccessibilityIdentifier: String = "Detail.Settings"
    let onEdit: () -> Void
    var editAccessibilityIdentifier: String
    var editAccessibilityLabel: String?
    var editActionStyle: AppEditToolbarButtonStyle = .textLabel

    var body: some View {
        ZStack(alignment: .top) {
            BlueSheetTopChromeFadeLayer(
                safeTop: safeTop,
                topInset: topInset,
                style: .detailTop
            )

            AppHeader(
                title: "",
                showsBackButton: true,
                showsBrandWordmark: false,
                statusBarSafeAreaTop: safeTop,
                statusBarUsesListChromeFeather: BlueSheetTopChromePresentation.DetailTopFade.usesListStatusBarScrim
            ) {
                if onSettings != nil || showsEditAction {
                    HStack(spacing: AppTheme.Spacing.sm) {
                        if let onSettings {
                            Button(action: onSettings) {
                                Image(systemName: "gearshape")
                                    .appToolbarIconButtonLabel()
                            }
                            .appStandaloneIconButtonStyle()
                            .appHeaderChromeIconForeground()
                            .accessibilityLabel(TripActivitySharePresentation.settingsTitle)
                            .accessibilityIdentifier(settingsAccessibilityIdentifier)
                        }
                        if showsEditAction {
                            BlueSheetDetailEditAction(
                                isEnabled: isEditEnabled,
                                action: onEdit,
                                accessibilityIdentifier: editAccessibilityIdentifier,
                                accessibilityLabel: editAccessibilityLabel,
                                style: editActionStyle
                            )
                        }
                    }
                    .appLiquidGlassChromeContainer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .zIndex(1)
        }
    }
}
