import SwiftUI

/// Collapsed group header (shared date, site, and place) that expands to each person’s activity.
struct ActivityGroupCardView: View {
    let group: ActivityGroupMatching.Group
    var onOpen: (ActivityGroupMatching.Participant) -> Void
    var onLeave: () -> Void
    var cornerSharers: [TripActivitySharePresentation.TripAllSharerBadge] = []
    var viewerProfilePhoto: Data? = nil

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            if !cornerSharers.isEmpty {
                TripAllSharerAvatars(
                    badges: cornerSharers,
                    viewerProfilePhoto: viewerProfilePhoto
                )
            }
            Button {
                isExpanded.toggle()
            } label: {
                HStack(alignment: .top, spacing: AppTheme.Spacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: group.headerLine)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.textPrimary)
                            .multilineTextAlignment(.leading)
                        Text(ActivityGroupMatching.sharedWhenLine(start: group.earliestStart))
                            .font(.caption)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                        if let site = group.siteName, !site.isEmpty {
                            Text(verbatim: site)
                                .font(.caption)
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                                .lineLimit(1)
                        }
                        if let place = group.locationName, place.caseInsensitiveCompare(group.siteName ?? "") != .orderedSame {
                            Text(verbatim: place)
                                .font(.caption)
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.headerLine)
            .accessibilityHint(isExpanded ? "Collapse activities" : "Expand activities")

            if group.includesViewer {
                Button("Leave group", action: onLeave)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.accent)
                    .accessibilityIdentifier("ActivityGroupCard.Leave")
            }

            if isExpanded {
                VStack(spacing: 0) {
                    ForEach(group.participants) { participant in
                        Button {
                            onOpen(participant)
                        } label: {
                            HStack {
                                Text(verbatim: participant.rowTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.Colors.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: AppTheme.Spacing.sm)
                                Text(ActivityGroupMatching.sharedWhenLine(start: participant.start))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.Colors.secondaryText)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, AppTheme.Spacing.sm)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ActivityGroupCard.Member.\(participant.activityDocumentID)")
                    }
                }
            }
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
        .accessibilityIdentifier("ActivityGroupCard")
    }
}
