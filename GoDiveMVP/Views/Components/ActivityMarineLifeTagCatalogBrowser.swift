import SwiftData
import SwiftUI

/// **Tag marine life** browser shared by activity and photo sheets: Field Guide category hub,
/// subcategory drill-down, species mosaic, and a bottom search field whose matches use Search’s compact list.
/// The selection badge toggles a tag. The rest of the card pushes the species page on this sheet.
struct ActivityMarineLifeTagCatalogBrowser: View {
    @Environment(AccountSession.self) private var accountSession

    let snapshots: [MarineLifeCatalogSnapshot]
    let catalogByUUID: [String: MarineLife]
    let searchableTextByUUID: [String: String]
    let hasLoadedCatalog: Bool
    let taggedUUIDs: Set<String>
    let unitSystem: DiveDisplayUnitSystem
    @Binding var searchText: String
    var isSearchFocused: FocusState<Bool>.Binding
    let rootAccessibilityIdentifier: String
    let accessibilityPrefix: String
    let searchFieldAccessibilityIdentifier: String
    let searchCancelAccessibilityIdentifier: String
    let onToggleSpecies: (String) -> Void
    let onCancel: () -> Void
    let onDone: () -> Void
    let onAddSpecies: () -> Void

    @State private var path: [ActivityMarineLifeTagBrowseRoute] = []
    @State private var categorySummaries: [FieldGuideCatalogIndex.CategorySummary] = []
    @State private var subcategorySpeciesIndex: FieldGuideCatalogIndex.SubcategorySpeciesIndex = [:]
    @State private var didBuildBrowseIndex = false
    @State private var searchRows: [ActivityMarineLifeTagCatalogBrowsePresentation.SearchRow] = []
    /// Query the current **`searchRows`** were built for. Avoids a “No Results” flash during debounce.
    @State private var displayedSearchQuery = ""

    private var isFiltering: Bool {
        FieldGuideMarineLifeSearch.isFiltering(query: searchText)
    }

    private var showsTagPickerChrome: Bool {
        ActivityMarineLifeTagCatalogBrowsePresentation.showsTagPickerChrome(path: path)
    }

    private var browseIndexToken: String {
        snapshots.map(\.uuid).joined(separator: "|")
    }

    private var searchRefreshToken: String {
        "\(searchText)|\(unitSystem.rawValue)|\(browseIndexToken)"
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack(path: $path) {
                browsePage(title: ActivityMarineLifeTagCatalogBrowsePresentation.hubTitle, showsBack: false) {
                    hubContent
                }
                .navigationDestination(for: ActivityMarineLifeTagBrowseRoute.self) { route in
                    switch route {
                    case .category(let summary):
                        browsePage(
                            title: FieldGuideTaxonomy.category(id: summary.categoryID)?.title
                                ?? ActivityMarineLifeTagCatalogBrowsePresentation.hubTitle,
                            showsBack: true
                        ) {
                            categoryContent(summary)
                        }
                    case .subcategory(let payload):
                        browsePage(title: payload.title, showsBack: true) {
                            speciesContent(payload)
                        }
                    case .speciesDetail(let marineLifeUUID):
                        ActivityMarineLifeTagSpeciesDetailDestination(
                            marineLifeUUID: marineLifeUUID,
                            catalogSpecies: catalogByUUID[marineLifeUUID],
                            onOpenDive: { path.append(.activityDetail($0)) }
                        )
                    case .activityDetail(let activityID):
                        OwnerDiveActivityDestinationView(activityID: activityID) {
                            path.removeAll {
                                if case .activityDetail(let routeID) = $0 { return routeID == activityID }
                                return false
                            }
                        }
                    case .diveSite(let siteID):
                        ExploreDiveSiteDetailHost(
                            siteID: siteID,
                            ownerProfileID: accountSession.currentProfile?.id,
                            onOpenDive: { path.append(.activityDetail($0)) }
                        )
                    }
                }
            }
            .environment(\.openCatalogMarineLifeDetail) { marineLifeUUID in
                openSpeciesDetail(marineLifeUUID)
            }
            .environment(\.openCatalogDiveSiteDetail) { siteID in
                isSearchFocused.wrappedValue = false
                path.append(.diveSite(siteID))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsTagPickerChrome {
                TaggingSheetBottomSearchChrome(
                    searchText: $searchText,
                    isSearchFocused: isSearchFocused,
                    placeholder: ActivityMarineLifeTagCatalogBrowsePresentation.searchPlaceholder,
                    searchFieldAccessibilityIdentifier: searchFieldAccessibilityIdentifier,
                    cancelAccessibilityIdentifier: searchCancelAccessibilityIdentifier
                )
            }
        }
        .accessibilityIdentifier(rootAccessibilityIdentifier)
        .task(id: browseIndexToken) {
            await rebuildBrowseIndex()
        }
        .task(id: searchRefreshToken) {
            await refreshSearchRows()
        }
    }

    @ViewBuilder
    private func browsePage<Content: View>(
        title: String,
        showsBack: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Group {
            if isFiltering {
                searchResults
            } else {
                content()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(isFiltering ? ActivityMarineLifeTagCatalogBrowsePresentation.searchNavigationTitle : title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .activityMarineLifeTagPickerToolbar(
            showsBack: showsBack && !isFiltering,
            accessibilityPrefix: accessibilityPrefix,
            onBack: { if !path.isEmpty { path.removeLast() } },
            onCancel: onCancel,
            onDone: onDone,
            onAddSpecies: onAddSpecies
        )
    }

    @ViewBuilder
    private var hubContent: some View {
        if !hasLoadedCatalog, snapshots.isEmpty {
            GoDiveRotateLoadingIndicator()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if snapshots.isEmpty {
            ContentUnavailableView(
                "No species in catalog",
                systemImage: "fish",
                description: Text("Tap + to add a species, or wait for the Field Guide catalog to load.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !didBuildBrowseIndex {
            GoDiveRotateLoadingIndicator()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            categoryHubList
        }
    }

    private var categoryHubList: some View {
        List {
            Color.clear
                .frame(height: AppTheme.Spacing.sm)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityHidden(true)

            ForEach(categorySummaries) { summary in
                if let definition = FieldGuideTaxonomy.category(id: summary.categoryID) {
                    Button {
                        path.append(.category(summary))
                    } label: {
                        FieldGuideCategoryHubTile(
                            definition: definition,
                            speciesCount: summary.speciesCount
                        )
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(
                        EdgeInsets(
                            top: 0,
                            leading: AppTheme.Spacing.lg,
                            bottom: 0,
                            trailing: AppTheme.Spacing.lg
                        )
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("\(accessibilityPrefix).Category.\(summary.categoryID)")
                }
            }
        }
        .listStyle(.plain)
        .listRowSpacing(FieldGuideHubTileLayout.listRowSpacing)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("\(accessibilityPrefix).CategoryHub")
    }

    @ViewBuilder
    private func categoryContent(_ summary: FieldGuideCatalogIndex.CategorySummary) -> some View {
        if let definition = FieldGuideTaxonomy.category(id: summary.categoryID) {
            let showsAllSpeciesFallback = FieldGuideSubcategorySearchPresentation.showsAllSpeciesFallback(
                subcategories: definition.subcategories,
                speciesCount: summary.speciesCount,
                query: ""
            )
            List {
                FieldGuideCategoryDetailCopy(
                    definition: definition,
                    categoryID: summary.categoryID,
                    speciesCount: summary.speciesCount
                )
                .listRowInsets(AppScrollUnderHeaderListLayout.horizontalRowInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                FieldGuideSubcategoryListSection(
                    subcategories: FieldGuideCatalogIndex.sortedSubcategories(definition.subcategories),
                    counts: summary.subcategoryCounts,
                    categoryID: summary.categoryID,
                    speciesCount: summary.speciesCount,
                    subcategorySpeciesIndex: subcategorySpeciesIndex,
                    showsAllSpeciesFallback: showsAllSpeciesFallback,
                    onSelect: { subcategoryID in
                        let payload = FieldGuideCatalogIndex.browsePayload(
                            categoryID: summary.categoryID,
                            subcategoryID: subcategoryID,
                            speciesIndex: subcategorySpeciesIndex
                        )
                        path.append(.subcategory(payload))
                    }
                )
            }
            .listStyle(.plain)
            .listRowSpacing(FieldGuideCatalogBrowseListPresentation.listRowSpacing)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("\(accessibilityPrefix).Category.\(summary.categoryID).List")
        }
    }

    private func speciesContent(_ payload: FieldGuideCatalogIndex.SubcategoryBrowsePayload) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: AppTheme.Spacing.md),
            GridItem(.flexible(), spacing: AppTheme.Spacing.md),
        ]
        let accent = FieldGuideCategoryAccent.gradientTop(payload.categoryID)
        let hint = FieldGuideTaxonomy.subcategory(
            categoryID: payload.categoryID,
            subcategoryID: payload.subcategoryID
        )?.hint ?? (payload.subcategoryID.isEmpty ? "Browse every species in this category" : "")
        return List {
            FieldGuideSubcategoryDetailCopy(
                title: payload.title,
                hint: hint,
                speciesCount: payload.species.count,
                categoryID: payload.categoryID
            )
            .listRowInsets(AppScrollUnderHeaderListLayout.horizontalRowInsets)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            if payload.species.isEmpty {
                Text(ActivityMarineLifeTagCatalogBrowsePresentation.noSpeciesInGroupMessage)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(AppScrollUnderHeaderListLayout.horizontalRowInsets)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                LazyVGrid(columns: columns, spacing: AppTheme.Spacing.md) {
                    ForEach(payload.species, id: \.uuid) { entry in
                        let isTagged = taggedUUIDs.contains(entry.uuid)
                        ZStack(alignment: .topTrailing) {
                            Button {
                                openSpeciesDetail(entry.uuid)
                            } label: {
                                FieldGuideSpeciesMosaicCard(
                                    entry: entry,
                                    unitSystem: unitSystem,
                                    accent: accent
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(isTagged ? accent : Color.clear, lineWidth: 2)
                                }
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, alignment: .top)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(entry.commonName)
                            .accessibilityHint(
                                ActivityMarineLifeTagCatalogBrowsePresentation.openSpeciesAccessibilityHint
                            )
                            .accessibilityIdentifier("\(accessibilityPrefix).Species.\(entry.uuid)")

                            ActivityMarineLifeTagSpeciesSelectionControl(
                                isSelected: isTagged,
                                commonName: entry.commonName,
                                unselectedForeground: .white,
                                showsMaterialBadge: true,
                                accessibilityIdentifier: ActivityMarineLifeTagCatalogBrowsePresentation
                                    .selectionAccessibilityIdentifier(
                                        prefix: accessibilityPrefix,
                                        rowKind: "Species",
                                        marineLifeUUID: entry.uuid
                                    ),
                                action: { onToggleSpecies(entry.uuid) }
                            )
                            .padding(8)
                        }
                    }
                }
                .listRowInsets(AppScrollUnderHeaderListLayout.horizontalRowInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("\(accessibilityPrefix).SpeciesList")
    }

    private var searchResultsMatchQuery: Bool {
        displayedSearchQuery == searchText
    }

    @ViewBuilder
    private var searchResults: some View {
        if searchRows.isEmpty, !searchResultsMatchQuery {
            GoDiveRotateLoadingIndicator()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("\(accessibilityPrefix).SearchLoading")
        } else if searchRows.isEmpty {
            ContentUnavailableView {
                Label(
                    ActivityMarineLifeTagCatalogBrowsePresentation.emptySearchTitle,
                    systemImage: "magnifyingglass"
                )
                .foregroundStyle(AppTheme.Colors.textPrimary)
            } description: {
                Text(ActivityMarineLifeTagCatalogBrowsePresentation.emptySearchMessage(query: searchText))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("\(accessibilityPrefix).SearchEmpty")
        } else {
            List {
                ForEach(searchRows) { row in
                    let isTagged = taggedUUIDs.contains(row.marineLifeUUID)
                    let separatorForeground = AppTheme.Colors.textPrimary.opacity(
                        GlobalSearchResultListRowLayout.separatorOpacity
                    )
                    VStack(spacing: 0) {
                        GlobalSearchResultListRowHairline(foreground: separatorForeground)
                        HStack(alignment: .center, spacing: 0) {
                            Button {
                                openSpeciesDetail(row.marineLifeUUID)
                            } label: {
                                GlobalSearchResultListRow(
                                    title: row.title,
                                    subtitle: row.subtitle,
                                    matchReasons: row.matchReasons,
                                    titleForeground: AppTheme.Colors.textPrimary,
                                    subtitleForeground: AppTheme.Colors.secondaryText,
                                    separatorForeground: separatorForeground,
                                    matchReasonForeground: AppTheme.Colors.secondaryText,
                                    showsTopHairline: false
                                ) {
                                    GlobalSearchResultSpeciesArtwork(snapshot: row.snapshot)
                                }
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityHint(
                                ActivityMarineLifeTagCatalogBrowsePresentation.openSpeciesAccessibilityHint
                            )
                            .accessibilityIdentifier(
                                "\(accessibilityPrefix).SearchResult.\(row.marineLifeUUID)"
                            )

                            ActivityMarineLifeTagSpeciesSelectionControl(
                                isSelected: isTagged,
                                commonName: row.title,
                                unselectedForeground: AppTheme.Colors.secondaryText,
                                showsMaterialBadge: false,
                                accessibilityIdentifier: ActivityMarineLifeTagCatalogBrowsePresentation
                                    .selectionAccessibilityIdentifier(
                                        prefix: accessibilityPrefix,
                                        rowKind: "SearchResult",
                                        marineLifeUUID: row.marineLifeUUID
                                    ),
                                action: { onToggleSpecies(row.marineLifeUUID) }
                            )
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listSectionSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(
                        EdgeInsets(
                            top: 0,
                            leading: AppTheme.Spacing.lg,
                            bottom: 0,
                            trailing: AppTheme.Spacing.lg
                        )
                    )
                }
            }
            .listStyle(.plain)
            .listSectionSpacing(0)
            .listRowSpacing(0)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("\(accessibilityPrefix).SearchResults")
        }
    }

    private func openSpeciesDetail(_ marineLifeUUID: String) {
        isSearchFocused.wrappedValue = false
        path = ActivityMarineLifeTagCatalogBrowsePresentation.pathOpeningSpecies(
            path,
            marineLifeUUID: marineLifeUUID
        )
    }

    @MainActor
    private func rebuildBrowseIndex() async {
        let snapshots = snapshots
        guard !snapshots.isEmpty else {
            categorySummaries = FieldGuideCatalogIndex.summaries(for: [])
            subcategorySpeciesIndex = [:]
            didBuildBrowseIndex = hasLoadedCatalog
            return
        }
        let built = await Task.detached {
            FieldGuideCatalogCacheBuild.make(snapshots: snapshots)
        }.value
        guard !Task.isCancelled else { return }
        categorySummaries = built.categorySummaries
        subcategorySpeciesIndex = built.subcategorySpeciesIndex
        didBuildBrowseIndex = true
    }

    @MainActor
    private func refreshSearchRows() async {
        let query = searchText
        guard FieldGuideMarineLifeSearch.isFiltering(query: query) else {
            searchRows = []
            displayedSearchQuery = ""
            return
        }
        let snapshots = snapshots
        let searchableTextByUUID = searchableTextByUUID
        let unitSystem = unitSystem
        try? await Task.sleep(nanoseconds: DiveMarineLifeTagPickerPresentation.searchDebounceNanoseconds)
        guard !Task.isCancelled else { return }
        let rows = await Task.detached {
            ActivityMarineLifeTagCatalogBrowsePresentation.searchRows(
                snapshots: snapshots,
                searchableTextByUUID: searchableTextByUUID,
                query: query,
                unitSystem: unitSystem
            )
        }.value
        guard !Task.isCancelled else { return }
        searchRows = rows
        displayedSearchQuery = query
    }
}

private extension View {
    func activityMarineLifeTagPickerToolbar(
        showsBack: Bool,
        accessibilityPrefix: String,
        onBack: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onDone: @escaping () -> Void,
        onAddSpecies: @escaping () -> Void
    ) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if showsBack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(AppTheme.Colors.headerChromeIconForeground)
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("\(accessibilityPrefix).Back")
                } else {
                    AppGlassToolbarCancelButton(
                        action: onCancel,
                        accessibilityIdentifier: DiveMarineLifeTagPickerPresentation.cancelAccessibilityIdentifier
                    )
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                AppSheetToolbarPlusButton(
                    action: onAddSpecies,
                    accessibilityIdentifier: DiveMarineLifeTagPickerPresentation.addSpeciesAccessibilityIdentifier,
                    accessibilityLabel: DiveMarineLifeTagPickerPresentation.addSpeciesAccessibilityLabel
                )
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)

            ToolbarItem(placement: .confirmationAction) {
                AppGlassProminentDoneButton(
                    action: onDone,
                    accessibilityIdentifier: DiveMarineLifeTagPickerPresentation.doneAccessibilityIdentifier,
                    title: DiveMarineLifeTagPickerPresentation.doneButtonTitle
                )
            }
        }
    }
}

/// Trailing badge on a marine-life tag card. Only this control changes the pending selection.
private struct ActivityMarineLifeTagSpeciesSelectionControl: View {
    let isSelected: Bool
    let commonName: String
    let unselectedForeground: Color
    let showsMaterialBadge: Bool
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(
                systemName: TaggingSheetSelectionPresentation.selectionSystemName(isSelected: isSelected)
            )
            .font(.title3)
            .foregroundStyle(isSelected ? AppTheme.Colors.tabSelected : unselectedForeground)
            .padding(showsMaterialBadge ? 6 : 0)
            .background {
                if showsMaterialBadge {
                    Circle().fill(.ultraThinMaterial)
                }
            }
            .frame(
                width: ActivityMarineLifeTagCatalogBrowsePresentation.selectionControlTapDimension,
                height: ActivityMarineLifeTagCatalogBrowsePresentation.selectionControlTapDimension,
                alignment: showsMaterialBadge ? .topTrailing : .trailing
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            ActivityMarineLifeTagCatalogBrowsePresentation.selectionAccessibilityLabel(
                commonName: commonName,
                isSelected: isSelected
            )
        )
        .accessibilityValue(isSelected ? "Tagged" : "Not tagged")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Species page pushed from the tag sheet. Pending tags stay on the sheet underneath.
private struct ActivityMarineLifeTagSpeciesDetailDestination: View {
    let marineLifeUUID: String
    let catalogSpecies: MarineLife?
    let onOpenDive: (UUID) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(AccountSession.self) private var accountSession
    @State private var resolvedCatalogSpecies: MarineLife?
    @State private var userSpecies: UserMarineLife?
    @State private var didResolveUserSpecies = false

    var body: some View {
        let species = catalogSpecies ?? resolvedCatalogSpecies
        Group {
            if let species {
                FieldGuideMarineLifeDetailView(
                    species: species,
                    ownerProfileID: accountSession.currentProfile?.id,
                    onOpenDive: onOpenDive
                )
            } else if let userSpecies {
                FieldGuideMarineLifeDetailView(
                    species: userSpecies,
                    ownerProfileID: accountSession.currentProfile?.id,
                    onOpenDive: onOpenDive
                )
            } else if didResolveUserSpecies {
                ActivityMarineLifeTagPushedFallbackPage(
                    message: ActivityMarineLifeTagCatalogBrowsePresentation.missingSpeciesMessage
                )
            } else {
                ActivityMarineLifeTagPushedFallbackPage(message: nil)
            }
        }
        .task(id: marineLifeUUID) {
            guard catalogSpecies == nil else { return }
            resolvedCatalogSpecies = try? AppSwiftDataLogicalUniqueness.existingMarineLife(
                uuid: marineLifeUUID,
                modelContext: modelContext
            )
            if resolvedCatalogSpecies == nil {
                userSpecies = try? AppSwiftDataLogicalUniqueness.existingUserMarineLife(
                    uuid: marineLifeUUID,
                    modelContext: modelContext
                )
            }
            didResolveUserSpecies = true
        }
    }
}

/// Back affordance while a pushed tag-sheet page is loading or the species row is gone.
private struct ActivityMarineLifeTagPushedFallbackPage: View {
    let message: String?

    var body: some View {
        AppHeaderlessPage {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    SecondaryDestinationBackButton()
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, AppTheme.Spacing.md)
                .padding(.top, AppTheme.Spacing.sm)

                if let message {
                    Text(message)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .padding()
                } else {
                    GoDiveRotateLoadingIndicator()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Spacer(minLength: 0)
            }
        }
    }
}
