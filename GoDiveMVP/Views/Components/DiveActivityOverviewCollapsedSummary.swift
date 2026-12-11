import SwiftUI

/// Compact dive summary shown when the overview bottom panel is minimized.
struct DiveActivityOverviewCollapsedSummary: View {
    let dateText: String
    let titleText: String
    let linkedCatalogSiteID: UUID?
    var onOpenLinkedSite: (() -> Void)?
    var onEditActivityName: (() -> Void)?
    let diveNumberText: String
    let maxDepthText: String
    var swimDistanceText: String? = nil
    let durationText: String
    var sharedFromLine: String? = nil

    var body: some View {
        if siteTitleIsInteractive {
            summaryStack(siteTitleIsButton: true)
                .accessibilityElement(children: .contain)
        } else {
            summaryStack(siteTitleIsButton: false)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(collapsedSummaryAccessibilityLabel)
                .diveOverviewCollapsedExpandOnTap()
        }
    }

    private func summaryStack(siteTitleIsButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let sharedFromLine, !sharedFromLine.isEmpty {
                Text(verbatim: sharedFromLine)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .accessibilityIdentifier("DiveOverview.SharedFrom")
                    .diveOverviewCollapsedExpandOnTap(enabled: siteTitleIsButton)
            }
            siteTitle(isButton: siteTitleIsButton)

            VStack(alignment: .leading, spacing: 6) {
                Text(dateText)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.tabUnselected)

                HStack(spacing: AppTheme.Spacing.sm) {
                    summaryChip(label: "Dive", value: diveNumberText)
                    if let swimDistanceText {
                        summaryChip(label: "Distance", value: swimDistanceText)
                    }
                    summaryChip(label: "Depth", value: maxDepthText)
                    summaryChip(label: "Time", value: durationText)
                }
            }
            .diveOverviewCollapsedExpandOnTap(enabled: siteTitleIsButton)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func siteTitle(isButton: Bool) -> some View {
        DiveActivityLinkedSiteTitle(
            title: titleText,
            linkedCatalogSiteID: linkedCatalogSiteID,
            font: .headline.weight(.semibold),
            onOpenLinkedSite: isButton ? onOpenLinkedSite : nil,
            onEditActivityName: isButton ? onEditActivityName : nil
        )
    }

    private var siteTitleIsInteractive: Bool {
        let linked = DiveActivityOverviewPresentation.siteTitleLinksToCatalogOverview(
            linkedCatalogSiteID: linkedCatalogSiteID
        )
        if linked {
            return onOpenLinkedSite != nil || onEditActivityName != nil
        }
        return onEditActivityName != nil
    }

    private var collapsedSummaryAccessibilityLabel: String {
        var parts: [String] = []
        if let sharedFromLine, !sharedFromLine.isEmpty {
            parts.append(sharedFromLine)
        }
        parts.append(contentsOf: ["\(titleText)", dateText, "dive \(diveNumberText)"])
        if let swimDistanceText {
            parts.append("swim distance \(swimDistanceText)")
        }
        parts.append("max depth \(maxDepthText)")
        parts.append("duration \(durationText)")
        return parts.joined(separator: ", ")
    }

    private func summaryChip(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(AppTheme.Colors.tabUnselected)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
