import SwiftUI

/// Tagged marine life on a trip — Field Guide mosaic grid (image, name, scientific name, size/depth).
struct TripDetailMarineLifeSection: View {
    let items: [TripDetailMarineLifeCarouselItem]
    let marineLifeCatalog: [MarineLife]
    let unitSystem: DiveDisplayUnitSystem
    let ownerProfileID: UUID?
    var isSharedTrip: Bool = false
    var buddyActivityRows: [LogbookBuddyFeedPresentation.Row] = []
    var isLoadingBuddyLife: Bool = false
    var ownerDisplayName: String = TripActivitySharePresentation.ownMediaSharerFallbackName
    var ownerProfilePhoto: Data? = nil
    var onOpenDive: (UUID) -> Void

    @State private var scope = TripMarineLifeFeedScope.defaultScope

    private let columns = [
        GridItem(.flexible(), spacing: AppTheme.Spacing.md),
        GridItem(.flexible(), spacing: AppTheme.Spacing.md),
    ]

    private var displayedItems: [TripDetailMarineLifeCarouselItem] {
        guard isSharedTrip, scope == .all else { return items }
        let catalogByUUID = Dictionary(
            uniqueKeysWithValues: marineLifeCatalog.map { ($0.uuid, $0.fieldGuideCatalogSnapshot) }
        )
        let sightings = buddyActivityRows.flatMap { row in
            row.dive.sightings.map {
                TripDetailMarineLifePresentation.BuddyMarineLifeSighting(
                    catalogUUID: $0.catalogUUID,
                    commonName: $0.commonName,
                    sharerID: row.friendUID,
                    sharerDisplayName: row.friendDisplayName,
                    sharerPhotoURL: row.friendPhotoURL
                )
            }
        }
        return TripDetailMarineLifePresentation.combinedCarouselItems(
            own: items,
            buddySightings: sightings,
            catalogByUUID: catalogByUUID,
            ownSharer: viewerBadge
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            if isSharedTrip {
                TripDetailSegmentToggle(
                    accessibilityLabel: "Trip marine life",
                    accessibilityIdentifier: "TripDetail.MarineLife.Scope",
                    segments: TripMarineLifeFeedScope.allCases.map { scope in
                        .init(
                            id: scope.rawValue,
                            title: scope.segmentTitle,
                            systemImage: scope.systemImage,
                            accessibilityIdentifier: "TripDetail.MarineLife.Scope.\(scope.rawValue)"
                        )
                    },
                    selectedID: scope.rawValue,
                    onSelect: { id in
                        if let next = TripMarineLifeFeedScope(rawValue: id) {
                            scope = next
                        }
                    }
                )
            }
            lifeGrid
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("TripDetail.MarineLifeSection")
    }

    @ViewBuilder
    private var lifeGrid: some View {
        let shown = displayedItems
        if isSharedTrip, scope == .all, isLoadingBuddyLife, shown.isEmpty {
            HStack(spacing: AppTheme.Spacing.sm) {
                GoDiveRotateLoadingIndicator()
                Text(TripDetailBuddyActivitiesPresentation.loadingMessage)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .accessibilityIdentifier("TripDetail.MarineLife.All.Loading")
        } else if isSharedTrip, scope == .all, buddyActivityRows.allSatisfy({ $0.dive.sightings.isEmpty }) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                if !items.isEmpty {
                    speciesGrid(items)
                }
                if !isLoadingBuddyLife {
                    TripBuddyContributionPlaceholder(
                        message: TripActivitySharePresentation.buddyMarineLifePlaceholder,
                        accessibilityIdentifier: "TripDetail.MarineLife.All.BuddyEmpty"
                    )
                }
            }
        } else if shown.isEmpty {
            Text(DiveTripPresentation.tripMarineLifeEmptyMessage)
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("TripDetail.MarineLife.Empty")
        } else {
            speciesGrid(shown)
        }
    }

    private func speciesGrid(_ shown: [TripDetailMarineLifeCarouselItem]) -> some View {
        LazyVGrid(columns: columns, spacing: AppTheme.Spacing.md) {
            ForEach(shown) { item in
                mosaicCard(for: item)
            }
        }
        .accessibilityIdentifier("TripDetail.MarineLife.Grid")
    }

    private var viewerBadge: TripActivitySharePresentation.TripAllSharerBadge {
        let trimmed = ownerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return TripActivitySharePresentation.TripAllSharerBadge(
            id: "viewer",
            displayName: trimmed.isEmpty ? TripActivitySharePresentation.ownMediaSharerFallbackName : trimmed,
            photoURL: nil,
            isViewer: true
        )
    }

    private func sharerBadges(
        for item: TripDetailMarineLifeCarouselItem
    ) -> [TripActivitySharePresentation.TripAllSharerBadge] {
        guard isSharedTrip, scope == .all else { return [] }
        return item.sharers.isEmpty ? [viewerBadge] : item.sharers
    }

    @ViewBuilder
    private func mosaicCard(for item: TripDetailMarineLifeCarouselItem) -> some View {
        let card = FieldGuideSpeciesMosaicCard(
            entry: item.catalogSnapshot,
            unitSystem: unitSystem,
            accent: FieldGuideCategoryAccent.gradientTop(item.categoryID),
            supplementaryLine: item.sightingCountLabel
        )
        .equatable()
        .overlay(alignment: .topLeading) {
            let badges = sharerBadges(for: item)
            if !badges.isEmpty {
                TripAllSharerAvatars(
                    badges: badges,
                    viewerProfilePhoto: ownerProfilePhoto
                )
                .padding(6)
            }
        }

        if item.hasCatalogEntry,
           let species = marineLifeCatalog.first(where: { $0.uuid == item.marineLifeUUID }) {
            NavigationLink {
                FieldGuideMarineLifeDetailView(
                    species: species,
                    ownerProfileID: ownerProfileID,
                    onOpenDive: onOpenDive
                )
                .hidesBottomTabBarWhenPushed()
            } label: {
                card
            }
            .buttonStyle(.plain)
            .navigationLinkIndicatorVisibility(.hidden)
            .accessibilityIdentifier("TripDetail.MarineLife.\(item.marineLifeUUID)")
        } else {
            card
                .accessibilityIdentifier("TripDetail.MarineLife.\(item.marineLifeUUID)")
        }
    }
}
