import SwiftUI

/// Live overview panel height fraction (resting detent or grabber drag) for progressive map content reveal.
private struct DiveOverviewPanelHeightFractionKey: EnvironmentKey {
    static let defaultValue: CGFloat = DiveActivityOverviewPanelMetrics.referenceLargeHeightFraction
}

/// One-shot request for **`OverviewPanelScrollArea`** to `scrollTo` a section id.
struct DiveOverviewPanelScrollRequest: Equatable, Sendable, Hashable {
    var sectionID: String
    var nonce: Int
}

private struct DiveOverviewPanelScrollRequestKey: EnvironmentKey {
    static let defaultValue: DiveOverviewPanelScrollRequest? = nil
}

/// Minimized overview: expand the sheet from taps that are not the site-title button.
private struct DiveOverviewCollapsedExpandKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var diveOverviewPanelHeightFraction: CGFloat {
        get { self[DiveOverviewPanelHeightFractionKey.self] }
        set { self[DiveOverviewPanelHeightFractionKey.self] = newValue }
    }

    var diveOverviewPanelScrollRequest: DiveOverviewPanelScrollRequest? {
        get { self[DiveOverviewPanelScrollRequestKey.self] }
        set { self[DiveOverviewPanelScrollRequestKey.self] = newValue }
    }

    var diveOverviewCollapsedExpand: (() -> Void)? {
        get { self[DiveOverviewCollapsedExpandKey.self] }
        set { self[DiveOverviewCollapsedExpandKey.self] = newValue }
    }
}

extension View {
    /// Expands a minimized overview when that action is installed. No-op on the site-title button.
    func diveOverviewCollapsedExpandOnTap(enabled: Bool = true) -> some View {
        modifier(DiveOverviewCollapsedExpandOnTapModifier(enabled: enabled))
    }
}

private struct DiveOverviewCollapsedExpandOnTapModifier: ViewModifier {
    var enabled: Bool = true
    @Environment(\.diveOverviewCollapsedExpand) private var expand

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled, let expand {
            Button(action: expand) {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Expands dive details")
        } else {
            content
        }
    }
}

extension Animation {
    /// Shared spring for embedded overview panel height + map panel content reveals.
    static var diveOverviewPanelDetent: Animation {
        .interactiveSpring(response: 0.38, dampingFraction: 0.88, blendDuration: 0.15)
    }
}
