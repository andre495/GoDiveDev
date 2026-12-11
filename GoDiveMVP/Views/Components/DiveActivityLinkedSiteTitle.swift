import SwiftUI

/// Activity name. A linked site opens the site overview; any other name opens the name editor.
struct DiveActivityLinkedSiteTitle: View {
    let title: String
    let linkedCatalogSiteID: UUID?
    var font: Font = .title2.weight(.bold)
    var lineLimit: Int? = 3
    var onOpenLinkedSite: (() -> Void)?
    var onEditActivityName: (() -> Void)?
    /// Buddy rows place the dive symbol after the name, so the ellipsis is drawn outside this view.
    var showsEditButton: Bool = true

    private var isLinked: Bool {
        DiveActivityOverviewPresentation.siteTitleLinksToCatalogOverview(
            linkedCatalogSiteID: linkedCatalogSiteID
        )
    }

    var body: some View {
        HStack(alignment: .center, spacing: AppTheme.Spacing.sm) {
            titleControl
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

            if showsEditButton, isLinked, let onEditActivityName {
                ActivityNameEditButton(action: onEditActivityName)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var titleControl: some View {
        if isLinked, let onOpenLinkedSite {
            Button(action: onOpenLinkedSite) {
                titleLabel
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens dive site overview")
            .accessibilityIdentifier("DiveOverview.LinkedSiteTitle")
        } else if let onEditActivityName {
            Button(action: onEditActivityName) {
                titleLabel
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit activity name")
            .accessibilityIdentifier("DiveOverview.SiteTitle")
        } else {
            titleLabel
        }
    }

    private var titleLabel: some View {
        Text(title)
            .font(font)
            .foregroundStyle(isLinked ? AppTheme.Colors.linkedSiteTitleAccent : AppTheme.Colors.textPrimary)
            .multilineTextAlignment(.leading)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Trailing ellipsis on a linked activity name. Opens the name and site editor.
struct ActivityNameEditButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.tabUnselected)
                .frame(width: 44, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit name or site")
        .accessibilityIdentifier("DiveOverview.EditActivityName")
    }
}
