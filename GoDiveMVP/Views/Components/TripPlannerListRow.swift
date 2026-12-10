import SwiftUI

/// Trip list card — name and dates, countries, buddy avatars, your dive count, and one photo at a time.
struct TripPlannerListRow: View, Equatable {
    let tripID: UUID
    let data: TripPlannerListRowDisplayData
    /// Opens the trip. When nil, the summary uses a **`NavigationLink`**.
    var onOpenTrip: (() -> Void)?
    /// Opens trip overview on the **media** pager (does not trigger the row navigation).
    var onTapMediaPreview: ((UUID) -> Void)?

    static func == (lhs: TripPlannerListRow, rhs: TripPlannerListRow) -> Bool {
        lhs.tripID == rhs.tripID && lhs.data == rhs.data
    }

    private var carouselHeight: CGFloat { 168 }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            summaryControl

            if !data.carouselMediaPhotoIDs.isEmpty {
                TripPlannerListMediaCarousel(
                    photoIDs: data.carouselMediaPhotoIDs,
                    height: carouselHeight,
                    onTap: onTapMediaPreview
                )
            }
        }
        .padding(AppTheme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppListTileCardChrome.fill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppListTileCardChrome.stroke, lineWidth: AppListTileCardChrome.strokeWidth)
        }
        .accessibilityElement(children: .contain)
    }

    private var summaryControl: some View {
        Group {
            if let onOpenTrip {
                Button(action: onOpenTrip) {
                    summary
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    TripDetailView(tripID: tripID)
                } label: {
                    summary
                }
                .buttonStyle(.plain)
                .navigationLinkIndicatorVisibility(.hidden)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(TripPlannerPresentation.listRowAccessibilityLabel(for: data))
    }

    private var summary: some View {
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
        }
    }
}

/// One full-width photo. Swipe sideways for the next. The scroll view sits in an overlay so its pages cannot widen the card.
private struct TripPlannerListMediaCarousel: View {
    let photoIDs: [UUID]
    let height: CGFloat
    var onTap: ((UUID) -> Void)?

    @State private var visiblePhotoID: UUID?

    private var currentIndex: Int {
        guard let visiblePhotoID, let index = photoIDs.firstIndex(of: visiblePhotoID) else { return 0 }
        return index
    }

    var body: some View {
        VStack(spacing: AppTheme.Spacing.sm) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .overlay {
                    GeometryReader { geometry in
                        pager(width: geometry.size.width, height: geometry.size.height)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if TripPlannerPresentation.showsCarouselPageControl(mediaCount: photoIDs.count) {
                HStack(spacing: 6) {
                    ForEach(photoIDs.indices, id: \.self) { index in
                        Circle()
                            .fill(
                                index == currentIndex
                                    ? AppTheme.Colors.accent
                                    : AppTheme.Colors.tabUnselected.opacity(0.35)
                            )
                            .frame(width: 6, height: 6)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .onAppear {
            if visiblePhotoID == nil {
                visiblePhotoID = photoIDs.first
            }
        }
        .onChange(of: photoIDs) { _, ids in
            if let visiblePhotoID, ids.contains(visiblePhotoID) { return }
            visiblePhotoID = ids.first
        }
    }

    private func pager(width: CGFloat, height: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(photoIDs, id: \.self) { photoID in
                    mediaPage(photoID: photoID)
                        .frame(width: width, height: height)
                        .clipped()
                        .id(photoID)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollPosition(id: $visiblePhotoID)
        .frame(width: width, height: height)
        .clipped()
    }

    @ViewBuilder
    private func mediaPage(photoID: UUID) -> some View {
        let preview = LogbookRowMediaPreviewView(
            photoID: photoID,
            extent: height,
            allowsCompactExtent: true,
            fillsContainer: true
        )
        if let onTap {
            Button {
                onTap(photoID)
            } label: {
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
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
