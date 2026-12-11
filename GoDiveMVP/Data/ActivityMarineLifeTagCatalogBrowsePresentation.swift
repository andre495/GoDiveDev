import CoreGraphics
import Foundation

/// Field Guide hierarchy + Search-style result rows for every marine-life tag sheet.
enum ActivityMarineLifeTagCatalogBrowsePresentation: Sendable {

    nonisolated static let hubTitle = "Marine Life"
    nonisolated static let searchNavigationTitle = "Search"
    nonisolated static let searchPlaceholder = FieldGuideSpeciesSearchEnvironment.searchPlaceholder
    nonisolated static let emptySearchTitle = "No Results"
    nonisolated static let noSpeciesInGroupMessage = "No species cataloged in this group yet."
    nonisolated static let missingSpeciesMessage = "This species is no longer in the catalog."
    nonisolated static let openSpeciesAccessibilityHint = "Shows species details"
    nonisolated static let selectionControlAccessibilityIdentifierSuffix = "Selection"
    /// Minimum tap target for the trailing selected badge. The rest of the card opens the species page.
    nonisolated static let selectionControlTapDimension: CGFloat = 44

    struct SearchRow: Identifiable, Equatable, Sendable {
        var id: String { marineLifeUUID }
        let marineLifeUUID: String
        let title: String
        let subtitle: String?
        let snapshot: MarineLifeCatalogSnapshot
        let matchReasons: [GlobalSearchPresentation.MatchReason]
    }

    nonisolated static func emptySearchMessage(query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Nothing matched this category yet."
        }
        return "No matches for \"\(trimmed)\"."
    }

    /// Search list rows. Blank queries return nothing so browse stays on the category hub.
    nonisolated static func searchRows(
        snapshots: [MarineLifeCatalogSnapshot],
        searchableTextByUUID: [String: String],
        query: String,
        unitSystem: DiveDisplayUnitSystem
    ) -> [SearchRow] {
        guard FieldGuideMarineLifeSearch.isFiltering(query: query) else { return [] }

        let matches = FieldGuideMarineLifeSearch.filteringIndexed(
            snapshots,
            searchableTextByUUID: searchableTextByUUID,
            query: query
        )
        return matches
            .sorted {
                FieldGuideCatalogIndex.compareDisplayTitlesAscending($0.commonName, $1.commonName)
            }
            .map { snapshot in
                let detail = FieldGuidePresentation.marineLifeRowDisplayData(
                    for: snapshot,
                    unitSystem: unitSystem,
                    isSighted: false
                )
                let subtitle = detail.detailLine.trimmingCharacters(in: .whitespacesAndNewlines)
                return SearchRow(
                    marineLifeUUID: snapshot.uuid,
                    title: detail.displayName,
                    subtitle: subtitle.isEmpty ? nil : subtitle,
                    snapshot: snapshot,
                    matchReasons: GlobalSearchMatchReasoning.reasons(
                        query: query,
                        fields: matchFields(for: snapshot)
                    )
                )
            }
    }

    /// Labeled fields for Search-style “why it matched” lines. Common name is the row title, so it is omitted.
    nonisolated static func matchFields(
        for snapshot: MarineLifeCatalogSnapshot
    ) -> [GlobalSearchPresentation.SearchField] {
        var fields: [GlobalSearchPresentation.SearchField] = []

        func add(_ label: String, _ value: String, snippet: Bool = false) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "—" else { return }
            fields.append(
                GlobalSearchPresentation.SearchField(
                    label: label,
                    value: trimmed,
                    display: nil,
                    isSnippet: snippet
                )
            )
        }

        add("Scientific name", snapshot.scientificName)
        add("Group", FieldGuideTaxonomy.categoryTitle(for: snapshot))
        let subgroup = FieldGuideTaxonomy.subcategoryTitle(for: snapshot)
        let group = FieldGuideTaxonomy.categoryTitle(for: snapshot)
        if subgroup.caseInsensitiveCompare(group) != .orderedSame {
            add("Subgroup", subgroup)
        }
        add("Family", snapshot.familyName)
        add("Distinctive features", snapshot.distinctiveFeatures, snippet: true)
        add("Habitat", snapshot.habitatBehavior, snippet: true)
        add("Diver reaction", snapshot.diverReaction, snippet: true)
        add("Abundance", snapshot.abundance, snippet: true)
        return fields
    }

    /// Browse and search keep the bottom search field. A pushed species, dive, or site page hides it
    /// so Back returns to the picker with the in-progress selection set still on the sheet.
    nonisolated static func showsTagPickerChrome(path: [ActivityMarineLifeTagBrowseRoute]) -> Bool {
        guard let last = path.last else { return true }
        switch last {
        case .category, .subcategory:
            return true
        case .speciesDetail, .activityDetail, .diveSite:
            return false
        }
    }

    nonisolated static func pathOpeningSpecies(
        _ path: [ActivityMarineLifeTagBrowseRoute],
        marineLifeUUID: String
    ) -> [ActivityMarineLifeTagBrowseRoute] {
        path + [.speciesDetail(marineLifeUUID)]
    }

    nonisolated static func selectionAccessibilityIdentifier(
        prefix: String,
        rowKind: String,
        marineLifeUUID: String
    ) -> String {
        "\(prefix).\(rowKind).\(marineLifeUUID).\(selectionControlAccessibilityIdentifierSuffix)"
    }

    nonisolated static func selectionAccessibilityLabel(commonName: String, isSelected: Bool) -> String {
        let trimmed = commonName.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "species" : trimmed
        return isSelected ? "Deselect \(title)" : "Select \(title)"
    }
}

/// Drill-down route inside a marine-life tag sheet.
enum ActivityMarineLifeTagBrowseRoute: Hashable, Sendable {
    case category(FieldGuideCatalogIndex.CategorySummary)
    case subcategory(FieldGuideCatalogIndex.SubcategoryBrowsePayload)
    /// Pushed on the tag sheet’s stack so Back returns to the picker without dropping pending tags.
    case speciesDetail(String)
    case activityDetail(UUID)
    case diveSite(UUID)
}

/// Every marine-life tag sheet uses the same Field Guide browser. Photo sheets and map sheets
/// differ only in where the sighting is saved.
enum MarineLifeTagCatalogBrowseSurface: String, CaseIterable, Sendable {
    case diveActivity = "DiveActivityMarineLifeTagPicker"
    case snorkelActivity = "SnorkelActivityMarineLifeTagPicker"
    case diveMedia = "DiveMarineLifeTagPicker"
    case snorkelMedia = "SnorkelMarineLifeTagPicker"

    var accessibilityPrefix: String { rawValue }
    var rootAccessibilityIdentifier: String { "\(rawValue).Root" }
    var searchFieldAccessibilityIdentifier: String { "\(rawValue).SearchField" }
    var searchCancelAccessibilityIdentifier: String { "\(rawValue).SearchCancel" }
}
