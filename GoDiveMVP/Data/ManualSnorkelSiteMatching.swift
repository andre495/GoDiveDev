import Foundation
import SwiftData

/// One catalog **`DiveSite`** the manual snorkel sheet can match by name.
struct ManualSnorkelCatalogSite: Equatable, Sendable, Identifiable {
    var id: UUID
    var siteName: String
    var country: String
    var region: String
    var latitude: Double?
    var longitude: Double?

    nonisolated var coordinate: DiveCoordinate? {
        guard let latitude, let longitude else { return nil }
        let candidate = DiveCoordinate(latitude: latitude, longitude: longitude)
        return DiveMapCoordinateResolver.isUsable(candidate) ? candidate : nil
    }

    nonisolated var placeLine: String {
        ExploreDiveSiteListDisplay.cityCountryLine(country: country, region: region)
    }
}

extension ManualSnorkelCatalogSite {
    /// Copies fields while the **`DiveSite`** is still alive on the context that fetched it.
    nonisolated init?(diveSite: DiveSite) {
        let storedName = diveSite.siteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = storedName.isEmpty
            ? (DiveSiteCatalogMatcher.resolvedCatalogSiteName(for: diveSite) ?? "")
            : storedName
        let siteName = resolvedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !siteName.isEmpty else { return nil }
        self.init(
            id: diveSite.id,
            siteName: siteName,
            country: diveSite.country,
            region: diveSite.region,
            latitude: diveSite.latCoords,
            longitude: diveSite.longCoords
        )
    }
}

/// Name lookup for manual snorkel site entry. Empty text is no site; a typed name links a site only when that catalog row was chosen.
enum ManualSnorkelSiteMatching: Sendable {
    nonisolated static let suggestionLimit = 20

    nonisolated static func matching(
        query: String,
        sites: [ManualSnorkelCatalogSite],
        limit: Int = suggestionLimit
    ) -> [ManualSnorkelCatalogSite] {
        guard CatalogSubstringSearch.isFiltering(query: query) else { return [] }
        let matched = sites.filter { CatalogSubstringSearch.matches(in: $0.siteName, query: query) }
        guard limit > 0, matched.count > limit else { return matched }
        return Array(matched.prefix(limit))
    }

    /// Blank field → **`.none`**. A chosen catalog id links **`.existingSite`** only while the field still shows that site's name.
    nonisolated static func selection(
        query: String,
        selectedSiteID: UUID?,
        sites: [ManualSnorkelCatalogSite]
    ) -> ManualDiveEntrySiteSelection {
        guard CatalogSubstringSearch.isFiltering(query: query),
              let selectedSiteID,
              let site = sites.first(where: { $0.id == selectedSiteID }),
              queryMatchesSelectedSite(query, site: site)
        else { return .none }
        return .existingSite(id: site.id)
    }

    nonisolated static func queryMatchesSelectedSite(
        _ query: String,
        site: ManualSnorkelCatalogSite
    ) -> Bool {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return false }
        return typed.compare(site.siteName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    nonisolated static func showsMapPreview(for site: ManualSnorkelCatalogSite?) -> Bool {
        site?.coordinate != nil
    }
}

/// Keeps the clock time when the trip calendar replaces the calendar day.
enum ManualSnorkelEntryTiming: Sendable {
    nonisolated static func combining(
        day: Date,
        time: Date,
        calendar: Calendar = .current
    ) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        parts.hour = clock.hour
        parts.minute = clock.minute
        return calendar.date(from: parts) ?? time
    }
}

/// Loads catalog **`DiveSite`** rows for the snorkel sheet.
///
/// **`DiveSiteCatalogLoader.loadSortedCatalog`** returns `[]` when its caller is cancelled after the fetch
/// (`guard !Task.isCancelled else { return [] }`). The sheet's `.task` is cancelled while the modal presents,
/// so that helper stored an empty list even when the catalog store had rows. Field Guide keeps the previous
/// bind when a load is cancelled and retries. This read copies **`DiveSite`** fields on the background context
/// and does not turn cancellation into an empty catalog.
enum ManualSnorkelSiteCatalog: Sendable {
    nonisolated static func load(container: ModelContainer) async -> [ManualSnorkelCatalogSite] {
        await Task.detached(priority: .utility) {
            let context = ModelContext(container)
            let rows = (try? context.fetch(
                FetchDescriptor<DiveSite>(sortBy: [SortDescriptor(\.siteName)])
            )) ?? []
            return rows.compactMap(ManualSnorkelCatalogSite.init(diveSite:))
        }.value
    }
}
