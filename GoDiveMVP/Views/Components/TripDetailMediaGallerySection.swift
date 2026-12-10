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
    var ownerDisplayName: String = TripActivitySharePresentation.ownMediaSharerFallbackName
    var ownerProfilePhoto: Data? = nil
    var onOpenBuddySharedActivity: (LogbookBuddyFeedPresentation.Row) -> Void = { _ in }

    @State private var internalSelectedMediaID: UUID?
    @State private var mediaScope = TripMediaFeedScope.defaultScope
    @State private var allMediaOwnSelection: LinkedMediaGridFullscreenSelection?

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
                            mediaScope = next
                        }
                    }
                )
            }
            if isSharedTrip, mediaScope == .allMedia {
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
