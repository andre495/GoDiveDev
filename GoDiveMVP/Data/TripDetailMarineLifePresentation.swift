import Foundation

struct TripDetailMarineLifeCarouselItem: Equatable, Identifiable, Sendable {
    var id: String { marineLifeUUID }
    let marineLifeUUID: String
    let catalogSnapshot: MarineLifeCatalogSnapshot
    /// **`FieldGuideCategoryAccent`** lookup key.
    let categoryID: String
    let sightingCount: Int
    let sightingCountLabel: String
    let hasCatalogEntry: Bool
    /// People who tagged this species. Empty on Me; filled for All.
    var sharers: [TripActivitySharePresentation.TripAllSharerBadge] = []
}

/// Me (species you tagged) or All (yours plus buddies on a shared trip).
enum TripMarineLifeFeedScope: String, CaseIterable, Identifiable, Sendable {
    case me
    case all

    /// Trip Me / All pages open on Me.
    nonisolated static let defaultScope: Self = .me

    var id: String { rawValue }

    var segmentTitle: String {
        switch self {
        case .me: "Me"
        case .all: "All"
        }
    }

    var systemImage: String {
        switch self {
        case .me: "book.closed.fill"
        case .all: "person.2.fill"
        }
    }

    var accessibilityLabel: String { segmentTitle }
}

enum TripDetailMarineLifePresentation: Sendable {

    nonisolated static func carouselItems(
        from summaries: [DiveTripMarineLifeSummary],
        catalogByUUID: [String: MarineLifeCatalogSnapshot]
    ) -> [TripDetailMarineLifeCarouselItem] {
        summaries.map { summary in
            if let snapshot = catalogByUUID[summary.marineLifeUUID] {
                return TripDetailMarineLifeCarouselItem(
                    marineLifeUUID: summary.marineLifeUUID,
                    catalogSnapshot: snapshot,
                    categoryID: FieldGuideTaxonomy.resolvedCategoryID(for: snapshot),
                    sightingCount: summary.sightingCount,
                    sightingCountLabel: sightingCountLabel(count: summary.sightingCount),
                    hasCatalogEntry: true
                )
            }

            let fallbackSnapshot = MarineLifeCatalogSnapshot(
                uuid: summary.marineLifeUUID,
                commonName: summary.commonName,
                scientificName: "",
                category: "",
                subcategory: "",
                featureImageURL: "",
                minSizeMeters: 0,
                maxSizeMeters: 0,
                avgDepthMeters: 0
            )
            return TripDetailMarineLifeCarouselItem(
                marineLifeUUID: summary.marineLifeUUID,
                catalogSnapshot: fallbackSnapshot,
                categoryID: "fishes",
                sightingCount: summary.sightingCount,
                sightingCountLabel: sightingCountLabel(count: summary.sightingCount),
                hasCatalogEntry: false
            )
        }
    }

    @MainActor
    static func carouselItems(
        from summaries: [DiveTripMarineLifeSummary],
        catalog: [MarineLife],
        unitSystem: DiveDisplayUnitSystem
    ) -> [TripDetailMarineLifeCarouselItem] {
        let catalogByUUID = Dictionary(uniqueKeysWithValues: catalog.map {
            ($0.uuid, $0.fieldGuideCatalogSnapshot)
        })
        return carouselItems(from: summaries, catalogByUUID: catalogByUUID)
    }

    /// Own trip species plus one count per buddy sighting. Matching catalog ids add together.
    nonisolated static func combinedCarouselItems(
        own: [TripDetailMarineLifeCarouselItem],
        buddySightings: [BuddyMarineLifeSighting],
        catalogByUUID: [String: MarineLifeCatalogSnapshot],
        ownSharer: TripActivitySharePresentation.TripAllSharerBadge? = nil
    ) -> [TripDetailMarineLifeCarouselItem] {
        struct Bucket {
            var uuid: String
            var commonName: String
            var count: Int
            var snapshot: MarineLifeCatalogSnapshot?
            var categoryID: String
            var hasCatalog: Bool
            var sharers: [TripActivitySharePresentation.TripAllSharerBadge]
        }

        func sharers(adding badge: TripActivitySharePresentation.TripAllSharerBadge?, to current: [TripActivitySharePresentation.TripAllSharerBadge]) -> [TripActivitySharePresentation.TripAllSharerBadge] {
            guard let badge else { return current }
            let id = badge.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !current.contains(where: { $0.id == id }) else { return current }
            return current + [badge]
        }

        var buckets: [String: Bucket] = [:]
        for item in own {
            buckets[item.marineLifeUUID] = Bucket(
                uuid: item.marineLifeUUID,
                commonName: item.catalogSnapshot.commonName,
                count: item.sightingCount,
                snapshot: item.catalogSnapshot,
                categoryID: item.categoryID,
                hasCatalog: item.hasCatalogEntry,
                sharers: sharers(adding: ownSharer, to: item.sharers)
            )
        }

        for sighting in buddySightings {
            let name = sighting.commonName.trimmingCharacters(in: .whitespacesAndNewlines)
            let uuid = sighting.catalogUUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = uuid.isEmpty ? "name:\(name.lowercased())" : uuid
            guard key != "name:" else { continue }
            let badge = TripActivitySharePresentation.TripAllSharerBadge(
                id: sighting.sharerID,
                displayName: sighting.sharerDisplayName,
                photoURL: sighting.sharerPhotoURL,
                isViewer: false
            )
            if var existing = buckets[key] {
                existing.count += 1
                existing.sharers = sharers(adding: badge, to: existing.sharers)
                buckets[key] = existing
                continue
            }
            if !uuid.isEmpty, let catalog = catalogByUUID[uuid] {
                buckets[key] = Bucket(
                    uuid: uuid,
                    commonName: catalog.commonName,
                    count: 1,
                    snapshot: catalog,
                    categoryID: FieldGuideTaxonomy.resolvedCategoryID(for: catalog),
                    hasCatalog: true,
                    sharers: sharers(adding: badge, to: [])
                )
            } else {
                let display = name.isEmpty ? "Marine life" : name
                buckets[key] = Bucket(
                    uuid: key,
                    commonName: display,
                    count: 1,
                    snapshot: nil,
                    categoryID: "fishes",
                    hasCatalog: false,
                    sharers: sharers(adding: badge, to: [])
                )
            }
        }

        return buckets.values
            .map { bucket in
                let snapshot = bucket.snapshot ?? MarineLifeCatalogSnapshot(
                    uuid: bucket.uuid,
                    commonName: bucket.commonName,
                    scientificName: "",
                    category: "",
                    subcategory: "",
                    featureImageURL: "",
                    minSizeMeters: 0,
                    maxSizeMeters: 0,
                    avgDepthMeters: 0
                )
                return TripDetailMarineLifeCarouselItem(
                    marineLifeUUID: bucket.uuid,
                    catalogSnapshot: snapshot,
                    categoryID: bucket.categoryID,
                    sightingCount: bucket.count,
                    sightingCountLabel: sightingCountLabel(count: bucket.count),
                    hasCatalogEntry: bucket.hasCatalog,
                    sharers: bucket.sharers
                )
            }
            .sorted {
                if $0.sightingCount != $1.sightingCount { return $0.sightingCount > $1.sightingCount }
                return $0.catalogSnapshot.commonName.localizedCaseInsensitiveCompare($1.catalogSnapshot.commonName)
                    == .orderedAscending
            }
    }

    nonisolated static func buddySightings(
        from rows: [LogbookBuddyFeedPresentation.Row]
    ) -> [BuddyMarineLifeSighting] {
        rows.flatMap { row in
            row.dive.sightings.map {
                BuddyMarineLifeSighting(
                    catalogUUID: $0.catalogUUID,
                    commonName: $0.commonName,
                    sharerID: row.friendUID,
                    sharerDisplayName: row.friendDisplayName,
                    sharerPhotoURL: row.friendPhotoURL
                )
            }
        }
    }

    /// Unique species beside the Marine Life title. Me is species you tagged; All merges buddy species.
    nonisolated static func uniqueSpeciesCount(
        own: [TripDetailMarineLifeCarouselItem],
        scope: TripMarineLifeFeedScope,
        isSharedTrip: Bool,
        buddySightings: [BuddyMarineLifeSighting]
    ) -> Int {
        guard isSharedTrip, scope == .all else { return own.count }
        var keys = Set(own.map(\.marineLifeUUID))
        for sighting in buddySightings {
            let name = sighting.commonName.trimmingCharacters(in: .whitespacesAndNewlines)
            let uuid = sighting.catalogUUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = uuid.isEmpty ? "name:\(name.lowercased())" : uuid
            guard key != "name:" else { continue }
            keys.insert(key)
        }
        return keys.count
    }

    struct BuddyMarineLifeSighting: Sendable, Equatable {
        var catalogUUID: String?
        var commonName: String
        var sharerID: String = ""
        var sharerDisplayName: String = ""
        var sharerPhotoURL: String? = nil
    }

    nonisolated static func sightingCountLabel(count: Int) -> String {
        switch count {
        case 0:
            return "No sightings"
        case 1:
            return "1 sighting"
        default:
            return "\(count) sightings"
        }
    }
}
