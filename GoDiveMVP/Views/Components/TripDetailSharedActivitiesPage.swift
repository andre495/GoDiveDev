import SwiftUI

/// Shared-trip activities: Me (your linked dives and in-window snorkels) and Buddies.
struct TripDetailSharedActivitiesPage: View {
    @Binding var scope: TripActivitiesFeedScope
    let linkedDiveRows: [DiveLogbookRowDisplayData]
    let ownSnorkelRows: [TripActivitySharePresentation.OwnSnorkelRow]
    let buddyRows: [LogbookBuddyFeedPresentation.Row]
    let isLoadingBuddies: Bool
    let onOpenDive: (UUID) -> Void
    let onOpenSnorkel: (UUID) -> Void
    let onOpenBuddy: (LogbookBuddyFeedPresentation.Row) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            TripDetailSegmentToggle(
                accessibilityLabel: "Trip activities",
                accessibilityIdentifier: "TripDetail.Activities.Scope",
                segments: TripActivitiesFeedScope.allCases.map { scope in
                    .init(
                        id: scope.rawValue,
                        title: scope.segmentTitle,
                        systemImage: scope.systemImage,
                        accessibilityIdentifier: "TripDetail.Activities.Scope.\(scope.rawValue)"
                    )
                },
                selectedID: scope.rawValue,
                onSelect: { id in
                    if let next = TripActivitiesFeedScope(rawValue: id) {
                        scope = next
                    }
                }
            )

            switch scope {
            case .me:
                meContent
            case .buddies:
                TripDetailBuddyActivitiesSection(
                    rows: buddyRows,
                    isLoading: isLoadingBuddies,
                    emptyMessage: TripActivitySharePresentation.buddiesEmptyMessage,
                    onOpenRow: onOpenBuddy
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var meContent: some View {
        if linkedDiveRows.isEmpty, ownSnorkelRows.isEmpty {
            Text(DiveTripPresentation.linkedDivesEmptyMessage)
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("TripDetail.Activities.Me.Empty")
        } else {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                if !linkedDiveRows.isEmpty {
                    LinkedDiveLogbookListRows(
                        rows: linkedDiveRows,
                        listAccessibilityIdentifier: "TripDetail.Activities.Me.Dives",
                        onOpenDive: onOpenDive
                    )
                }
                if !ownSnorkelRows.isEmpty {
                    VStack(spacing: AppTheme.Spacing.md) {
                        ForEach(ownSnorkelRows) { row in
                            Button {
                                onOpenSnorkel(row.id)
                            } label: {
                                ownSnorkelRow(row)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("TripDetail.Activities.Me.Snorkel.\(row.id.uuidString)")
                        }
                    }
                }
            }
        }
    }

    private func ownSnorkelRow(_ row: TripActivitySharePresentation.OwnSnorkelRow) -> some View {
        HStack(alignment: .center, spacing: AppTheme.Spacing.md) {
            Image(systemName: LogbookActivityRowPresentation.snorkelLeadingSymbolName)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.accent)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Snorkel")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                Text(TripActivitySharePresentation.ownSnorkelSubtitle(
                    siteName: row.siteName,
                    startTime: row.startTime
                ))
                .font(.caption)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(LogbookActivityRowLayout.cardPadding)
        .background {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius, style: .continuous)
                .fill(AppTheme.Colors.surfaceElevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius, style: .continuous)
                .stroke(AppTheme.Colors.tabUnselected.opacity(0.12), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(TripActivitySharePresentation.ownSnorkelSubtitle(
            siteName: row.siteName,
            startTime: row.startTime
        ))
    }
}
