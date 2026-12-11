import SwiftData
import SwiftUI

/// Catalog picker to add snorkel-level marine life tags on the map tab (blue overview-panel modal).
struct SnorkelActivityMarineLifeTagPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.diveDisplayUnitSystem) private var diveDisplayUnitSystem
    @Environment(AccountSession.self) private var accountSession

    @State private var catalog: [MarineLife] = []
    @State private var hasLoadedCatalog = false

    let snorkel: SnorkelActivity
    let onTagged: () -> Void

    @State private var catalogCache = DiveMarineLifeTagPickerPresentation.CatalogCache(
        snapshots: [],
        searchableTextByUUID: [:]
    )
    @State private var catalogByUUID: [String: MarineLife] = [:]
    @State private var persistedMarineLifeUUIDs: Set<String> = []
    @State private var pendingMarineLifeUUIDs: Set<String> = []
    @State private var pendingUntagMarineLifeUUIDs: Set<String> = []
    @State private var tagErrorMessage: String?
    @State private var speciesSearchQuery = ""
    @FocusState private var isSpeciesSearchFocused: Bool
    @State private var showsAddSpeciesSheet = false

    private var effectiveTaggedUUIDs: Set<String> {
        persistedMarineLifeUUIDs
            .subtracting(pendingUntagMarineLifeUUIDs)
            .union(pendingMarineLifeUUIDs)
    }

    var body: some View {
        ActivityMarineLifeTagCatalogBrowser(
            snapshots: catalogCache.snapshots,
            catalogByUUID: catalogByUUID,
            searchableTextByUUID: catalogCache.searchableTextByUUID,
            hasLoadedCatalog: hasLoadedCatalog,
            taggedUUIDs: effectiveTaggedUUIDs,
            unitSystem: diveDisplayUnitSystem,
            searchText: $speciesSearchQuery,
            isSearchFocused: $isSpeciesSearchFocused,
            rootAccessibilityIdentifier: MarineLifeTagCatalogBrowseSurface.snorkelActivity.rootAccessibilityIdentifier,
            accessibilityPrefix: MarineLifeTagCatalogBrowseSurface.snorkelActivity.accessibilityPrefix,
            searchFieldAccessibilityIdentifier: MarineLifeTagCatalogBrowseSurface.snorkelActivity.searchFieldAccessibilityIdentifier,
            searchCancelAccessibilityIdentifier: MarineLifeTagCatalogBrowseSurface.snorkelActivity.searchCancelAccessibilityIdentifier,
            onToggleSpecies: toggleTag(marineLifeUUID:),
            onCancel: discardPendingTagsAndDismiss,
            onDone: confirmPendingTagsAndDismiss,
            onAddSpecies: { showsAddSpeciesSheet = true }
        )
        .diveActivityOverviewPanelModalSheetPresentation()
        .sheet(isPresented: $showsAddSpeciesSheet) {
            FieldGuideMarineLifeAddSheet { speciesUUID in
                Task { @MainActor in
                    await incorporateNewlyAddedSpecies(uuid: speciesUUID)
                }
            }
        }
        .task(id: snorkel.id) {
            await loadCatalogIfNeeded()
            reloadTaggedMarineLifeUUIDs()
            syncCatalogCache()
        }
        .onChange(of: catalog.count) { _, _ in
            syncCatalogCache()
        }
        .alert("Could not save tag", isPresented: tagErrorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(tagErrorMessage ?? "Try again.")
        }
        .accessibilityIdentifier("SnorkelActivityMarineLifeTagPicker.Root")
    }

    private var tagErrorPresented: Binding<Bool> {
        Binding(
            get: { tagErrorMessage != nil },
            set: { if !$0 { tagErrorMessage = nil } }
        )
    }

    private func loadCatalogIfNeeded() async {
        guard catalog.isEmpty else {
            hasLoadedCatalog = true
            return
        }
        catalog = await MarineLifeCatalogLoader.loadSortedCatalog(modelContext: modelContext)
        hasLoadedCatalog = true
    }

    @MainActor
    private func incorporateNewlyAddedSpecies(uuid: String) async {
        catalog = await MarineLifeCatalogLoader.loadSortedCatalog(modelContext: modelContext)
        hasLoadedCatalog = true
        syncCatalogCache()
        pendingMarineLifeUUIDs.insert(uuid)
        if let name = catalogByUUID[uuid]?.commonName,
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            speciesSearchQuery = name
        }
    }

    private func syncCatalogCache() {
        catalogCache = DiveMarineLifeTagPickerPresentation.CatalogCache.make(from: catalog)
        catalogByUUID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.uuid, $0) })
    }

    private func reloadTaggedMarineLifeUUIDs() {
        let sightings: [SightingInstance] = (try? MarineLifeSightingRecorder.sightings(
            forSnorkelActivityID: snorkel.id,
            modelContext: modelContext
        )) ?? activityFallbackSightings()
        persistedMarineLifeUUIDs = DiveActivityMarineLifeOverviewPresentation.uniqueMarineLifeUUIDs(
            from: sightings
        )
        pendingMarineLifeUUIDs.removeAll()
        pendingUntagMarineLifeUUIDs.removeAll()
    }

    private func activityFallbackSightings() -> [SightingInstance] {
        snorkel.marineLifeSightings
    }

    private func toggleTag(marineLifeUUID: String) {
        let uuid = marineLifeUUID
        if effectiveTaggedUUIDs.contains(uuid) {
            if pendingMarineLifeUUIDs.contains(uuid) {
                pendingMarineLifeUUIDs.remove(uuid)
            } else {
                pendingUntagMarineLifeUUIDs.insert(uuid)
            }
        } else {
            if pendingUntagMarineLifeUUIDs.contains(uuid) {
                pendingUntagMarineLifeUUIDs.remove(uuid)
            } else {
                pendingMarineLifeUUIDs.insert(uuid)
            }
        }
    }

    private func discardPendingTagsAndDismiss() {
        pendingMarineLifeUUIDs.removeAll()
        pendingUntagMarineLifeUUIDs.removeAll()
        dismiss()
    }

    private func confirmPendingTagsAndDismiss() {
        if commitPendingTags() {
            dismiss()
        }
    }

    @discardableResult
    private func commitPendingTags() -> Bool {
        guard !pendingMarineLifeUUIDs.isEmpty || !pendingUntagMarineLifeUUIDs.isEmpty else {
            return true
        }

        let speciesToPersist = pendingMarineLifeUUIDs.compactMap { catalogByUUID[$0] }
        guard speciesToPersist.count == pendingMarineLifeUUIDs.count else {
            tagErrorMessage = "Could not find one or more species in the catalog."
            return false
        }

        guard let owner = accountSession.currentProfile else {
            tagErrorMessage = "Sign in to tag marine life."
            return false
        }

        do {
            if !speciesToPersist.isEmpty {
                try MarineLifeSightingRecorder.tagPendingSpeciesOnSnorkel(
                    speciesToPersist,
                    snorkel: snorkel,
                    owner: owner,
                    modelContext: modelContext
                )
            }
            for uuid in pendingUntagMarineLifeUUIDs {
                try MarineLifeSightingRecorder.untagSpeciesOnSnorkel(
                    marineLifeUUID: uuid,
                    snorkel: snorkel,
                    owner: owner,
                    modelContext: modelContext
                )
            }
            persistedMarineLifeUUIDs.formUnion(pendingMarineLifeUUIDs)
            persistedMarineLifeUUIDs.subtract(pendingUntagMarineLifeUUIDs)
            pendingMarineLifeUUIDs.removeAll()
            pendingUntagMarineLifeUUIDs.removeAll()
            onTagged()
            return true
        } catch {
            tagErrorMessage = error.localizedDescription
            return false
        }
    }
}
