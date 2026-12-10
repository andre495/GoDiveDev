import SwiftUI

/// Swipable trip detail pages — planned (sites + buddies) or active (stats through buddies).
struct TripDetailContentPager: View {
    let trip: DiveTrip
    let hasStarted: Bool
    let statTiles: [DiveTripStatTile]
    let aggregate: DiveTripAggregate
    let linkedDiveRows: [DiveLogbookRowDisplayData]
    let marineLifeItems: [TripDetailMarineLifeCarouselItem]
    let marineLifeCatalog: [MarineLife]
    let unitSystem: DiveDisplayUnitSystem
    let ownerProfileID: UUID?
    let ownerProfile: UserProfile?
    let rosterBuddiesByID: [UUID: DiveBuddy]
    let mediaItems: [DiveMediaPhoto]
    let mediaTimeZoneOffsets: [UUID: Int?]
    let linkedMediaItems: [TripDetailLinkedMediaItem]
    let mediaSightings: [SightingInstance]
    let featuredTripMediaPhotoID: UUID?
    @Binding var gallerySelectedMediaID: UUID?
    let onToggleFeaturedTripMedia: (() -> Void)?
    let bottomScrollInset: CGFloat
    var initialContentPage: TripDetailContentPage?
    var initialSelectedMediaID: UUID?
    var onOpenDive: (UUID) -> Void
    var onOpenBuddySharedActivity: (LogbookBuddyFeedPresentation.Row) -> Void
    var onOpenSnorkel: (UUID) -> Void
    var buddyActivityRows: [LogbookBuddyFeedPresentation.Row]
    var isLoadingBuddyActivities: Bool
    var isSharedTrip: Bool
    var ownSnorkelRows: [TripActivitySharePresentation.OwnSnorkelRow]
    var ownerDisplayName: String
    var ownerProfilePhoto: Data?

    @State private var selectedPage: TripDetailContentPage
    @State private var activitiesScope = TripActivitiesFeedScope.defaultScope
    @State private var marineLifeScope = TripMarineLifeFeedScope.defaultScope
    @State private var mediaScope = TripMediaFeedScope.defaultScope

    private var pages: [TripDetailContentPage] {
        TripDetailContentPagerPresentation.pages(hasStarted: hasStarted)
    }

    init(
        trip: DiveTrip,
        hasStarted: Bool,
        statTiles: [DiveTripStatTile],
        aggregate: DiveTripAggregate,
        linkedDiveRows: [DiveLogbookRowDisplayData],
        marineLifeItems: [TripDetailMarineLifeCarouselItem],
        marineLifeCatalog: [MarineLife],
        unitSystem: DiveDisplayUnitSystem,
        ownerProfileID: UUID?,
        ownerProfile: UserProfile?,
        rosterBuddiesByID: [UUID: DiveBuddy],
        mediaItems: [DiveMediaPhoto],
        mediaTimeZoneOffsets: [UUID: Int?],
        linkedMediaItems: [TripDetailLinkedMediaItem],
        mediaSightings: [SightingInstance],
        featuredTripMediaPhotoID: UUID?,
        gallerySelectedMediaID: Binding<UUID?>,
        onToggleFeaturedTripMedia: (() -> Void)?,
        bottomScrollInset: CGFloat,
        initialContentPage: TripDetailContentPage? = nil,
        initialSelectedMediaID: UUID? = nil,
        buddyActivityRows: [LogbookBuddyFeedPresentation.Row] = [],
        isLoadingBuddyActivities: Bool = false,
        isSharedTrip: Bool = false,
        ownSnorkelRows: [TripActivitySharePresentation.OwnSnorkelRow] = [],
        ownerDisplayName: String = TripActivitySharePresentation.ownMediaSharerFallbackName,
        ownerProfilePhoto: Data? = nil,
        onOpenDive: @escaping (UUID) -> Void,
        onOpenBuddySharedActivity: @escaping (LogbookBuddyFeedPresentation.Row) -> Void = { _ in },
        onOpenSnorkel: @escaping (UUID) -> Void = { _ in }
    ) {
        self.trip = trip
        self.hasStarted = hasStarted
        self.statTiles = statTiles
        self.aggregate = aggregate
        self.linkedDiveRows = linkedDiveRows
        self.marineLifeItems = marineLifeItems
        self.marineLifeCatalog = marineLifeCatalog
        self.unitSystem = unitSystem
        self.ownerProfileID = ownerProfileID
        self.ownerProfile = ownerProfile
        self.rosterBuddiesByID = rosterBuddiesByID
        self.mediaItems = mediaItems
        self.mediaTimeZoneOffsets = mediaTimeZoneOffsets
        self.linkedMediaItems = linkedMediaItems
        self.mediaSightings = mediaSightings
        self.featuredTripMediaPhotoID = featuredTripMediaPhotoID
        _gallerySelectedMediaID = gallerySelectedMediaID
        self.onToggleFeaturedTripMedia = onToggleFeaturedTripMedia
        self.bottomScrollInset = bottomScrollInset
        self.initialContentPage = initialContentPage
        self.initialSelectedMediaID = initialSelectedMediaID
        self.buddyActivityRows = buddyActivityRows
        self.isLoadingBuddyActivities = isLoadingBuddyActivities
        self.isSharedTrip = isSharedTrip
        self.ownSnorkelRows = ownSnorkelRows
        self.ownerDisplayName = ownerDisplayName
        self.ownerProfilePhoto = ownerProfilePhoto
        self.onOpenDive = onOpenDive
        self.onOpenBuddySharedActivity = onOpenBuddySharedActivity
        self.onOpenSnorkel = onOpenSnorkel
        let initialPage = TripDetailContentPagerPresentation.resolvedInitialPage(
            hasStarted: hasStarted,
            requested: initialContentPage
        )
        _selectedPage = State(initialValue: initialPage)
    }

    var body: some View {
        BlueSheetDetailPager(
            pagerAccessibilityIdentifier: "TripDetail.ContentPager",
            pages: pages,
            selection: $selectedPage,
            bottomScrollInset: bottomScrollInset,
            usesLazyMount: false,
            pageLayout: TripDetailContentPagerPresentation.pagerPageLayout(for:),
            pageHeader: pageHeader(for:),
            pageContent: pageContent(for:)
        )
        .onChange(of: hasStarted) { _, started in
            let nextPages = TripDetailContentPagerPresentation.pages(hasStarted: started)
            if !nextPages.contains(selectedPage) {
                selectedPage = nextPages.first ?? .stats
            }
        }
    }

    @ViewBuilder
    private func pageHeader(for page: TripDetailContentPage) -> some View {
        BlueSheetDetailPinnedPageHeader(
            title: TripDetailContentPagerPresentation.pageSubtitle(for: page),
            accessibilityIdentifier:
                TripDetailContentPagerPresentation.pageSubtitleAccessibilityIdentifier(for: page)
        ) {
            if let total = pageTotal(for: page) {
                Text(verbatim: String(total))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.Colors.accent)
                    .lineLimit(1)
                    .accessibilityLabel(
                        TripDetailContentPagerPresentation.pageTotalAccessibilityLabel(
                            for: page,
                            count: total
                        )
                    )
                    .accessibilityIdentifier(
                        TripDetailContentPagerPresentation.pageTotalAccessibilityIdentifier(for: page)
                    )
            }
        }
    }

    private func pageTotal(for page: TripDetailContentPage) -> Int? {
        guard TripDetailContentPagerPresentation.showsPageTotal(for: page) else { return nil }
        switch page {
        case .tripActivities:
            return TripActivitySharePresentation.visibleActivityCount(
                scope: activitiesScope,
                isSharedTrip: isSharedTrip,
                ownDiveCount: linkedDiveRows.count,
                ownSnorkelCount: ownSnorkelRows.count,
                buddyActivityCount: buddyActivityRows.count
            )
        case .marineLife:
            return TripDetailMarineLifePresentation.uniqueSpeciesCount(
                own: marineLifeItems,
                scope: marineLifeScope,
                isSharedTrip: isSharedTrip,
                buddySightings: TripDetailMarineLifePresentation.buddySightings(from: buddyActivityRows)
            )
        case .media:
            return TripActivitySharePresentation.visibleMediaCount(
                scope: mediaScope,
                isSharedTrip: isSharedTrip,
                ownMediaCount: mediaItems.count,
                buddyRows: buddyActivityRows
            )
        case .plannedSites, .buddies, .stats:
            return nil
        }
    }

    @ViewBuilder
    private func pageContent(for page: TripDetailContentPage) -> some View {
        switch page {
        case .plannedSites:
            TripDetailPlannedSitesSection(
                trip: trip,
                ownerProfileID: ownerProfileID,
                onOpenDive: onOpenDive
            )
        case .buddies:
            // Owner trips keep the planned roster (You / Invited / Joined / Invite).
            // Invitee copies after start use tagged-dive buddies.
            if DiveTripShareLineagePresentation.canEditSharedDetails(trip) || !hasStarted {
                TripDetailPlannedBuddiesSection(
                    trip: trip,
                    ownerProfile: ownerProfile
                )
            } else {
                TripDetailBuddiesSection(
                    buddies: aggregate.buddies,
                    rosterBuddiesByID: rosterBuddiesByID,
                    ownerProfile: ownerProfile,
                    trip: trip
                )
            }
        case .stats:
            TripDetailTripStatsSection(
                tiles: statTiles,
                onOpenDive: onOpenDive
            )
        case .marineLife:
            TripDetailMarineLifeSection(
                items: marineLifeItems,
                marineLifeCatalog: marineLifeCatalog,
                unitSystem: unitSystem,
                ownerProfileID: ownerProfileID,
                isSharedTrip: isSharedTrip,
                buddyActivityRows: buddyActivityRows,
                isLoadingBuddyLife: isLoadingBuddyActivities,
                ownerDisplayName: ownerDisplayName,
                ownerProfilePhoto: ownerProfilePhoto,
                scopeBinding: $marineLifeScope,
                onOpenDive: onOpenDive
            )
        case .tripActivities:
            TripDetailSharedActivitiesPage(
                scope: $activitiesScope,
                linkedDiveRows: linkedDiveRows,
                ownSnorkelRows: ownSnorkelRows,
                buddyRows: buddyActivityRows,
                isLoadingBuddies: isLoadingBuddyActivities,
                isSharedTrip: isSharedTrip,
                ownerDisplayName: ownerDisplayName,
                ownerProfilePhoto: ownerProfilePhoto,
                onOpenDive: onOpenDive,
                onOpenSnorkel: onOpenSnorkel,
                onOpenBuddy: onOpenBuddySharedActivity
            )
        case .media:
            TripDetailMediaGallerySection(
                mediaItems: mediaItems,
                timeZoneOffsetByMediaID: mediaTimeZoneOffsets,
                linkedMediaItems: linkedMediaItems,
                sightings: mediaSightings,
                marineLifeCatalog: marineLifeCatalog,
                ownerProfileID: ownerProfileID,
                featuredMediaPhotoID: featuredTripMediaPhotoID,
                selectedMediaID: $gallerySelectedMediaID,
                initialSelectedMediaID: initialSelectedMediaID,
                onToggleFeaturedTripMedia: onToggleFeaturedTripMedia,
                onOpenDive: onOpenDive,
                isSharedTrip: isSharedTrip,
                buddyActivityRows: buddyActivityRows,
                isLoadingBuddyMedia: isLoadingBuddyActivities,
                ownerDisplayName: ownerDisplayName,
                ownerProfilePhoto: ownerProfilePhoto,
                onOpenBuddySharedActivity: onOpenBuddySharedActivity,
                mediaScopeBinding: $mediaScope
            )
        }
    }

}
