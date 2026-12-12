import Foundation
import SwiftData

/// One catalog site the activity site field can match by name.
///
/// Rows come from the OpenDiveMap reference catalog (~3,000 sites) and from **`DiveSite`** rows already in the catalog store. A reference-only row has **`openDiveMapReferenceID`** and no **`persistedSiteID`** until the user links it.
nonisolated struct ManualSnorkelCatalogSite: Equatable, Sendable, Identifiable {
    var id: UUID
    var siteName: String
    var country: String
    var region: String
    var latitude: Double?
    var longitude: Double?
    /// SwiftData **`DiveSite.id`** when this row already exists in the catalog store.
    var persistedSiteID: UUID? = nil
    /// OpenDiveMap reference id when this row is from **`dive_sites.json`** or a tagged catalog site.
    var openDiveMapReferenceID: String? = nil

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
            longitude: diveSite.longCoords,
            persistedSiteID: diveSite.id,
            openDiveMapReferenceID: DiveSiteCatalogMatcher.referenceID(from: diveSite.siteTags)
        )
    }

    /// Reference-catalog row. **`id`** is stable for the suggestion list; linking uses **`openDiveMapReferenceID`**.
    nonisolated init?(reference: DiveSiteReferenceSnapshot) {
        let referenceID = reference.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !referenceID.isEmpty else { return nil }
        guard let siteName = DiveSiteCatalogMatcher.sanitizedReferenceDisplayName(reference.name) else { return nil }
        self.init(
            id: ExploreSiteScopePresentation.stableMapPinID(forReferenceID: referenceID),
            siteName: siteName,
            country: DiveSiteCountryPresentation.canonicalDisplayName(for: reference.country),
            region: reference.seaName,
            latitude: reference.latitude,
            longitude: reference.longitude,
            persistedSiteID: nil,
            openDiveMapReferenceID: referenceID
        )
    }
}

/// Name lookup for manual dive and snorkel site entry. Empty text is no site; a typed name links a site only when that catalog row was chosen.
nonisolated enum ManualSnorkelSiteMatching: Sendable {
    nonisolated static let suggestionLimit = 20

    nonisolated static func matching(
        query: String,
        sites: [ManualSnorkelCatalogSite],
        limit: Int = suggestionLimit
    ) -> [ManualSnorkelCatalogSite] {
        guard let needle = CatalogSubstringSearch.normalizedQuery(query) else { return [] }
        let matched = sites.compactMap { site -> (ManualSnorkelCatalogSite, MatchRank)? in
            guard let rank = matchRank(site, needle: needle) else { return nil }
            return (site, rank)
        }
        let ranked = matched.sorted { lhs, rhs in
            if lhs.1.rawValue != rhs.1.rawValue { return lhs.1.rawValue < rhs.1.rawValue }
            let nameOrder = lhs.0.siteName.localizedCaseInsensitiveCompare(rhs.0.siteName)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.0.id.uuidString < rhs.0.id.uuidString
        }
        guard limit > 0 else { return [] }
        if ranked.count > limit {
            return ranked.prefix(limit).map(\.0)
        }
        return ranked.map(\.0)
    }

    /// Name prefix, then name substring, then country or sea. Nil when the query matches none of those.
    private nonisolated enum MatchRank: Int {
        case namePrefix = 0
        case nameContains = 1
        case placeContains = 2
    }

    private nonisolated static func matchRank(
        _ site: ManualSnorkelCatalogSite,
        needle: String
    ) -> MatchRank? {
        if hasPrefix(site.siteName, needle: needle) { return .namePrefix }
        if contains(site.siteName, needle: needle) { return .nameContains }
        if contains(site.country, needle: needle) || contains(site.region, needle: needle) {
            return .placeContains
        }
        return nil
    }

    private nonisolated static func hasPrefix(_ haystack: String, needle: String) -> Bool {
        haystack.range(
            of: needle,
            options: [.caseInsensitive, .diacriticInsensitive, .anchored]
        ) != nil
    }

    private nonisolated static func contains(_ haystack: String, needle: String) -> Bool {
        guard !haystack.isEmpty else { return false }
        return haystack.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Blank field → **`.none`**. A chosen row links **`.existingSite`** or **`.referenceSite`** only while the field still shows that site's name.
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
        if let persistedSiteID = site.persistedSiteID {
            return .existingSite(id: persistedSiteID)
        }
        if let referenceID = site.openDiveMapReferenceID,
           !referenceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .referenceSite(id: referenceID)
        }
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

/// Loads the activity site picker catalog: OpenDiveMap reference rows plus **`DiveSite`** rows already in the store.
///
/// The ~3,000 catalog sites live in **`dive_sites.json`**, not as SwiftData rows, until one is linked. Copy stored fields inside the context that fetched them. Pass **`reference`** in tests so the bundled file is not required.
nonisolated enum ManualSnorkelSiteCatalog: Sendable {
    nonisolated static func load(
        container: ModelContainer,
        reference: [DiveSiteReferenceSnapshot]? = nil
    ) async -> [ManualSnorkelCatalogSite] {
        await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            let storedRows = (try? context.fetch(
                FetchDescriptor<DiveSite>(sortBy: [SortDescriptor(\.siteName)])
            )) ?? []
            let stored = storedRows.compactMap(ManualSnorkelCatalogSite.init(diveSite:))
            let snapshots = reference ?? DiveSiteReferenceCatalog.bundledReference()
            let referenceRows = snapshots.compactMap(ManualSnorkelCatalogSite.init(reference:))
            return merging(stored: stored, reference: referenceRows)
        }.value
    }

    /// Reference rows first. A stored site with the same OpenDiveMap id replaces that reference row so choosing it links the existing catalog id.
    nonisolated static func merging(
        stored: [ManualSnorkelCatalogSite],
        reference: [ManualSnorkelCatalogSite]
    ) -> [ManualSnorkelCatalogSite] {
        var referenceIndexByID: [String: Int] = [:]
        var rows: [ManualSnorkelCatalogSite] = []
        rows.reserveCapacity(reference.count + stored.count)
        for site in reference {
            guard let referenceID = site.openDiveMapReferenceID,
                  !referenceID.isEmpty
            else { continue }
            if let index = referenceIndexByID[referenceID] {
                rows[index] = site
            } else {
                referenceIndexByID[referenceID] = rows.count
                rows.append(site)
            }
        }
        for site in stored {
            if let referenceID = site.openDiveMapReferenceID,
               let index = referenceIndexByID[referenceID] {
                var replacement = site
                if replacement.region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    replacement.region = rows[index].region
                }
                if replacement.country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    replacement.country = rows[index].country
                }
                if replacement.latitude == nil { replacement.latitude = rows[index].latitude }
                if replacement.longitude == nil { replacement.longitude = rows[index].longitude }
                rows[index] = replacement
            } else {
                rows.append(site)
            }
        }
        return rows
    }
}
