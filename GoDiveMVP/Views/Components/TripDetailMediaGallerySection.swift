import SwiftUI

/// Trip linked media — 3-column grid + full-screen viewer (same pattern as buddy tagged media).
struct TripDetailMediaGallerySection: View {
    let mediaItems: [DiveMediaPhoto]
    let timeZoneOffsetByMediaID: [UUID: Int?]
    let linkedMediaItems: [TripDetailLinkedMediaItem]
    let sightings: [SightingInstance]
    let marineLifeCatalog: [MarineLife]
    let ownerProfileID: UUID?
    let featuredMediaPhotoID: UUID?
    var selectedMediaID: Binding<UUID?>?
    var initialSelectedMediaID: UUID?
    var onToggleFeaturedTripMedia: (() -> Void)?
    var onOpenDive: (UUID) -> Void
    var isSharedTrip: Bool = false
    var buddyActivityRows: [LogbookBuddyFeedPresentation.Row] = []
    var isLoadingBuddyMedia: Bool = false
    var ownerDisplayName: String = TripActivitySharePresentation.ownMediaSharerFallbackName
    var ownerProfilePhoto: Data? = nil
    var onOpenBuddySharedActivity: (LogbookBuddyFeedPresentation.Row) -> Void = { _ in }
    var mediaScopeBinding: Binding<TripMediaFeedScope>? = nil

    @State private var internalSelectedMediaID: UUID?
    @State private var storedMediaScope = TripMediaFeedScope.defaultScope
    @State private var allMediaOwnSelection: LinkedMediaGridFullscreenSelection?

    private var mediaScope: TripMediaFeedScope {
        mediaScopeBinding?.wrappedValue ?? storedMediaScope
    }

    private var activeSelectedMediaID: Binding<UUID?> {
        selectedMediaID ?? $internalSelectedMediaID
    }

    private var allMediaItems: [TripActivitySharePresentation.MediaGridItem] {
        TripActivitySharePresentation.allMediaItems(
            ownMediaIDs: mediaItems.map(\.id),
            ownDisplayName: ownerDisplayName,
            buddyRows: buddyActivityRows
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            if isSharedTrip {
                TripDetailSegmentToggle(
                    accessibilityLabel: "Trip media",
                    accessibilityIdentifier: "TripDetail.Media.Scope",
                    segments: TripMediaFeedScope.allCases.map { scope in
                        .init(
                            id: scope.rawValue,
                            title: scope.segmentTitle,
                            systemImage: scope.systemImage,
                            accessibilityIdentifier: "TripDetail.Media.Scope.\(scope.rawValue)"
                        )
                    },
                    selectedID: mediaScope.rawValue,
                    onSelect: { id in
                        if let next = TripMediaFeedScope(rawValue: id) {
                            setMediaScope(next)
                        }
                    }
                )
            }
            if isSharedTrip, mediaScope == .allMedia {
                allMediaContent
            } else {
                ownMediaGrid
            }
        }
        .modifier(LinkedMediaGridFullscreenCoverGate(
            isEnabled: isSharedTrip && mediaScope == .allMedia,
            selection: $allMediaOwnSelection,
            mediaItems: mediaItems,
            timeZoneOffsetByMediaID: timeZoneOffsetByMediaID,
            linkedMediaItems: linkedMediaItems,
            gallerySelectedMediaID: activeSelectedMediaID,
            configuration: .trip,
            featuredMediaPhotoID: featuredMediaPhotoID,
            onToggleFeatured: onToggleFeaturedTripMedia,
            sightings: sightings,
            marineLifeCatalog: marineLifeCatalog,
            ownerProfileID: ownerProfileID,
            onOpenDive: onOpenDive
        ))
    }

    @ViewBuilder
    private var allMediaContent: some View {
        let buddyItems = allMediaItems.filter { !$0.isOwnMedia }
        if isLoadingBuddyMedia, buddyItems.isEmpty, mediaItems.isEmpty {
            HStack(spacing: AppTheme.Spacing.sm) {
                GoDiveRotateLoadingIndicator()
                Text(TripDetailBuddyActivitiesPresentation.loadingMessage)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .accessibilityIdentifier("TripDetail.Media.All.Loading")
        } else if buddyItems.isEmpty {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                if !mediaItems.isEmpty {
                    ownMediaGrid
                }
                if !isLoadingBuddyMedia {
                    TripBuddyContributionPlaceholder(
                        message: TripActivitySharePresentation.buddyMediaPlaceholder,
                        accessibilityIdentifier: "TripDetail.Media.All.BuddyEmpty"
                    )
                }
            }
        } else {
            TripDetailAllMediaGrid(
                items: allMediaItems,
                ownPhotos: mediaItems,
                ownerProfilePhoto: ownerProfilePhoto,
                onSelectOwn: { mediaID in
                    activeSelectedMediaID.wrappedValue = mediaID
                    allMediaOwnSelection = LinkedMediaGridFullscreenSelection(id: mediaID)
                },
                onSelectBuddy: { friendUID, activityID in
                    guard let row = buddyActivityRows.first(where: {
                        $0.friendUID == friendUID && $0.dive.id == activityID
                    }) else { return }
                    onOpenBuddySharedActivity(row)
                }
            )
        }
    }

    private func setMediaScope(_ next: TripMediaFeedScope) {
        if let mediaScopeBinding {
            mediaScopeBinding.wrappedValue = next
        } else {
            storedMediaScope = next
        }
    }

    private var ownMediaGrid: some View {
        LinkedMediaGridSection(
            mediaItems: mediaItems,
            timeZoneOffsetByMediaID: timeZoneOffsetByMediaID,
            linkedMediaItems: linkedMediaItems,
            gallerySelectedMediaID: activeSelectedMediaID,
            featuredMediaPhotoID: featuredMediaPhotoID,
            onToggleFeaturedTaggedMedia: onToggleFeaturedTripMedia,
            sightings: sightings,
            marineLifeCatalog: marineLifeCatalog,
            ownerProfileID: ownerProfileID,
            fullscreenConfiguration: .trip,
            gridAccessibilityIdentifier: "TripDetail.Media.Grid",
            gridItemAccessibilityPrefix: "TripDetail.Media.Grid.Item",
            sectionAccessibilityIdentifier: "TripDetail.MediaSection",
            emptyMessage: DiveTripPresentation.tripMediaEmptyMessage,
            emptyAccessibilityIdentifier: "TripDetail.Media.Empty",
            initialFullscreenMediaID: initialSelectedMediaID,
            onOpenDive: onOpenDive
        )
    }
}
