import Foundation
import SwiftData

/// One catalog **`DiveSite`** the manual snorkel sheet can match by name.
nonisolated struct ManualSnorkelCatalogSite: Equatable, Sendable, Identifiable {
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
nonisolated enum ManualSnorkelSiteMatching: Sendable {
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

    /// Shown when a typed name matches no catalog row and no catalog site is already chosen.
    nonisolated static let createSitePrompt = "Can't find a site? Create a new one."
    nonisolated static let saveSiteButtonTitle = "Save site"

    nonisolated static func showsCreateSitePrompt(
        query: String,
        suggestionCount: Int,
        selectedSiteMatchesQuery: Bool
    ) -> Bool {
        guard CatalogSubstringSearch.isFiltering(query: query) else { return false }
        guard !selectedSiteMatchesQuery else { return false }
        return suggestionCount == 0
    }

    /// Typed name plus the revealed place fields. Blank or unsanitized text stays **`.none`**.
    nonisolated static func newSiteSelection(
        query: String,
        draft: DiveSiteFormDraft
    ) -> ManualDiveEntrySiteSelection {
        guard let siteName = DiveSiteFormValidation.sanitizedSiteName(query) else { return .none }
        var draft = draft
        draft.siteName = siteName
        return .newSite(draft)
    }

    nonisolated static func canSaveNewSite(query: String) -> Bool {
        DiveSiteFormValidation.sanitizedSiteName(query) != nil
    }

    /// A site from **Save site** is used only while the name field still shows that site. Otherwise the catalog choice applies.
    nonisolated static func confirmedSelection(
        savedNewSite: DiveSiteFormDraft?,
        query: String,
        selectedSiteID: UUID?,
        sites: [ManualSnorkelCatalogSite]
    ) -> ManualDiveEntrySiteSelection {
        if let savedNewSite,
           case .newSite(let draft) = newSiteSelection(query: query, draft: savedNewSite),
           draft.siteName.compare(savedNewSite.siteName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            return .newSite(savedNewSite)
        }
        return selection(query: query, selectedSiteID: selectedSiteID, sites: sites)
    }
}

/// Keeps the clock time when the trip calendar replaces the calendar day.
nonisolated enum ManualSnorkelEntryTiming: Sendable {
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
/// **`DiveSiteCatalogLoader.loadSortedCatalog`** fetches ids off the main actor, then returns `[]` when the
/// caller is cancelled (`guard !Task.isCancelled else { return [] }`) or when **`model(for:)`** cannot
/// resolve those ids. This sheet's `.task` is cancelled while the modal presents, and its own
/// **`ModelContext`** cannot rebind catalog-store **`DiveSite`** rows
/// (**`AppSwiftDataStorePartition.catalogModelTypes`**). Field Guide and Logbook bind on the window
/// context, which can. Copy the fields in the context that fetched the rows, and do not turn
/// cancellation into an empty catalog.
nonisolated enum ManualSnorkelSiteCatalog: Sendable {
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
