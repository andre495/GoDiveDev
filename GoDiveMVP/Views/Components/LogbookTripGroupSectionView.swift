import SwiftUI

enum LogbookTripGroupChrome {
    static let railWidth: CGFloat = 10
    static let railLineWidth: CGFloat = 2.5
    static let titleNodeDiameter: CGFloat = 10
    static let titleNodeTopInset: CGFloat = 5

    static func accentColor(for group: LogbookTripGroupDisplayData) -> Color {
        LogbookTripGroupAccentPalette.color(at: group.accentColorIndex)
    }
}

struct LogbookTripGroupHeaderView: View, Equatable {
    let group: LogbookTripGroupDisplayData
    let onOpenTrip: (UUID) -> Void

    static func == (lhs: LogbookTripGroupHeaderView, rhs: LogbookTripGroupHeaderView) -> Bool {
        lhs.group == rhs.group
    }

    private var accentColor: Color {
        LogbookTripGroupChrome.accentColor(for: group)
    }

    private var headerTitle: String {
        let diveCount = group.dives.filter { $0.activityKind == .scubaDive }.count
        let snorkelCount = group.dives.filter { $0.activityKind == .snorkel }.count
        return LogbookTripGrouping.formattedGroupHeaderTitle(
            displayTitle: group.title,
            diveCount: diveCount,
            snorkelCount: snorkelCount
        )
    }

    var body: some View {
        Button {
            onOpenTrip(group.tripID)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(group.dateRangeLine)
                    .font(.caption)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(headerTitle), \(group.dateRangeLine)")
        .accessibilityHint("Opens trip overview")
        .accessibilityIdentifier("Logbook.TripGroup.TitleLink.\(group.tripID.uuidString)")
    }
}

/// Trip header link + standard logbook dive tiles with a leading accent rail.
struct LogbookTripGroupedDivesView: View, Equatable {
    let group: LogbookTripGroupDisplayData
    let onOpenTrip: (UUID) -> Void
    let onOpenDive: (UUID) -> Void
    let onOpenSnorkel: (UUID) -> Void
    let onSelectMediaPreview: (DiveLogbookRowDisplayData) -> Void

    static func == (lhs: LogbookTripGroupedDivesView, rhs: LogbookTripGroupedDivesView) -> Bool {
        lhs.group == rhs.group
    }

    var body: some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.md) {
            LogbookTripGroupRail(accentColor: LogbookTripGroupChrome.accentColor(for: group))

            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                LogbookTripGroupHeaderView(group: group, onOpenTrip: onOpenTrip)

                VStack(spacing: AppTheme.Spacing.sm) {
                    ForEach(group.dives, id: \.id) { row in
                        Button {
                            switch row.activityKind {
                            case .scubaDive:
                                onOpenDive(row.id)
                            case .snorkel:
                                onOpenSnorkel(row.id)
                            }
                        } label: {
                            LogbookActivityRow(
                                data: row,
                                onTapMediaPreview: row.previewMediaPhotoID == nil
                                    ? nil
                                    : { onSelectMediaPreview(row) }
                            )
                            .equatable()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("Logbook.TripGroup.Container.\(group.tripID.uuidString)")
    }
}

struct LogbookTripGroupRail: View {
    let accentColor: Color

    var body: some View {
        VStack(spacing: 0) {
            Circle()
                .fill(accentColor)
                .frame(
                    width: LogbookTripGroupChrome.titleNodeDiameter,
                    height: LogbookTripGroupChrome.titleNodeDiameter
                )
                .padding(.top, LogbookTripGroupChrome.titleNodeTopInset)

            Rectangle()
                .fill(accentColor)
                .frame(width: LogbookTripGroupChrome.railLineWidth)
                .frame(maxHeight: .infinity)
        }
        .frame(width: LogbookTripGroupChrome.railWidth)
        .accessibilityHidden(true)
    }
}
