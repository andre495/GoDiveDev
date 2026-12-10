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
        catalogByUUID: [String: MarineLifeCatalogSnapshot]
    ) -> [TripDetailMarineLifeCarouselItem] {
        struct Bucket {
            var uuid: String
            var commonName: String
            var count: Int
            var snapshot: MarineLifeCatalogSnapshot?
            var categoryID: String
            var hasCatalog: Bool
        }

        var buckets: [String: Bucket] = [:]
        for item in own {
            buckets[item.marineLifeUUID] = Bucket(
                uuid: item.marineLifeUUID,
                commonName: item.catalogSnapshot.commonName,
                count: item.sightingCount,
                snapshot: item.catalogSnapshot,
                categoryID: item.categoryID,
                hasCatalog: item.hasCatalogEntry
            )
        }

        for sighting in buddySightings {
            let name = sighting.commonName.trimmingCharacters(in: .whitespacesAndNewlines)
            let uuid = sighting.catalogUUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = uuid.isEmpty ? "name:\(name.lowercased())" : uuid
            guard key != "name:" else { continue }
            if var existing = buckets[key] {
                existing.count += 1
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
                    hasCatalog: true
                )
            } else {
                let display = name.isEmpty ? "Marine life" : name
                buckets[key] = Bucket(
                    uuid: key,
                    commonName: display,
                    count: 1,
                    snapshot: nil,
                    categoryID: "fishes",
                    hasCatalog: false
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
                    hasCatalogEntry: bucket.hasCatalog
                )
            }
            .sorted {
                if $0.sightingCount != $1.sightingCount { return $0.sightingCount > $1.sightingCount }
                return $0.catalogSnapshot.commonName.localizedCaseInsensitiveCompare($1.catalogSnapshot.commonName)
                    == .orderedAscending
            }
    }

    struct BuddyMarineLifeSighting: Sendable, Equatable {
        var catalogUUID: String?
        var commonName: String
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
