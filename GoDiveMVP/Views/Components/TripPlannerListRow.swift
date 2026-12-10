import SwiftUI

/// Trip list card — name and dates, countries, buddy avatars, your dive count, and media when the trip has any.
struct TripPlannerListRow: View, Equatable {
    let data: TripPlannerListRowDisplayData
    /// Opens trip overview on the **media** pager (does not trigger the row **`NavigationLink`**).
    var onTapMediaPreview: ((UUID) -> Void)?

    static func == (lhs: TripPlannerListRow, rhs: TripPlannerListRow) -> Bool {
        lhs.data == rhs.data
    }

    private var leadMediaExtent: CGFloat { 120 }
    private var extraMediaExtent: CGFloat { 88 }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.sm) {
                HStack(spacing: AppTheme.Spacing.sm) {
                    Text(data.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)

                    if let inviteBadgeTitle = data.inviteBadgeTitle {
                        Text(inviteBadgeTitle)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(AppTheme.Colors.accent.opacity(0.14))
                            )
                            .accessibilityIdentifier("TripPlanner.InviteBadge")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(data.dateRangeLine)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }

            if let countriesLine = data.countriesLine, !countriesLine.isEmpty {
                Text(countriesLine)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(alignment: .center, spacing: AppTheme.Spacing.sm) {
                if !data.buddyAvatars.isEmpty {
                    HStack(spacing: -6) {
                        ForEach(data.buddyAvatars) { buddy in
                            ProfileAvatarView(
                                profilePhoto: buddy.profilePhoto,
                                diameter: 32,
                                iconFont: .caption.weight(.semibold),
                                placeholderInitials: DiveBuddyPresentation.initials(from: buddy.displayName)
                            )
                            .goDiveUserAvatarPin(shows: buddy.showsGoDiveUserPin, avatarDiameter: 32)
                            .accessibilityLabel(buddy.displayName)
                        }
                    }
                    if let buddyOthersLabel = data.buddyOthersLabel {
                        Text(buddyOthersLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: AppTheme.Spacing.sm)

                Text(data.listCardDiveCountLabel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.accent)
                    .lineLimit(1)
            }

            if !data.carouselMediaPhotoIDs.isEmpty {
                HStack(spacing: AppTheme.Spacing.sm) {
                    ForEach(Array(data.carouselMediaPhotoIDs.enumerated()), id: \.element) { index, photoID in
                        mediaPreview(
                            photoID: photoID,
                            extent: index == 0 ? leadMediaExtent : extraMediaExtent
                        )
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(AppTheme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppTheme.Colors.surfaceElevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppTheme.Colors.tabUnselected.opacity(0.12), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(TripPlannerPresentation.listRowAccessibilityLabel(for: data))
    }

    @ViewBuilder
    private func mediaPreview(photoID: UUID, extent: CGFloat) -> some View {
        let preview = LogbookRowMediaPreviewView(
            photoID: photoID,
            extent: extent,
            allowsCompactExtent: true
        )
        if let onTapMediaPreview {
            Button {
                onTapMediaPreview(photoID)
            } label: {
                preview
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Open trip media")
            .accessibilityHint("Opens this trip's media gallery")
            .accessibilityIdentifier("TripPlanner.ListRow.MediaPreview")
        } else {
            preview
        }
    }
}
