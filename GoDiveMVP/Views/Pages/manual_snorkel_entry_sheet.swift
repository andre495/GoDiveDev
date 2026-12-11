import SwiftData
import SwiftUI

/// Confirms date and optional catalog dive site before **`SnorkelActivityManualCreation`** inserts a manual snorkel.
struct ManualSnorkelEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var onConfirm: (ManualSnorkelEntryInput) -> Void

    @State private var catalogSites: [ManualSnorkelCatalogSite] = []
    @State private var startTime = Date()
    @State private var calendarDay = Calendar.current.startOfDay(for: Date())
    @State private var isDatePickerExpanded = false
    @State private var siteQuery = ""
    @State private var selectedSiteID: UUID?
    @State private var isCreatingNewSite = false
    @State private var newSiteDraft = DiveSiteFormDraft(
        siteName: "",
        country: "",
        region: "",
        bodyOfWater: "",
        latitudeText: "",
        longitudeText: ""
    )
    @State private var showsCountryPicker = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case siteName
        case region
        case bodyOfWater
        case latitude
        case longitude
    }

    private var selectedCatalogSite: ManualSnorkelCatalogSite? {
        guard let selectedSiteID else { return nil }
        return catalogSites.first { $0.id == selectedSiteID }
    }

    private var siteSuggestions: [ManualSnorkelCatalogSite] {
        if let selectedCatalogSite,
           ManualSnorkelSiteMatching.queryMatchesSelectedSite(siteQuery, site: selectedCatalogSite) {
            return []
        }
        return ManualSnorkelSiteMatching.matching(query: siteQuery, sites: catalogSites)
    }

    private var mapPreviewSite: ManualSnorkelCatalogSite? {
        guard !showsNewSiteFields else { return nil }
        guard ManualSnorkelSiteMatching.showsMapPreview(for: selectedCatalogSite) else { return nil }
        return selectedCatalogSite
    }

    private var selectedSiteMatchesQuery: Bool {
        guard let selectedCatalogSite else { return false }
        return ManualSnorkelSiteMatching.queryMatchesSelectedSite(siteQuery, site: selectedCatalogSite)
    }

    private var showsCreateSitePrompt: Bool {
        ManualSnorkelSiteMatching.showsCreateSitePrompt(
            query: siteQuery,
            suggestionCount: siteSuggestions.count,
            selectedSiteMatchesQuery: selectedSiteMatchesQuery
        )
    }

    private var showsNewSiteFields: Bool {
        isCreatingNewSite && showsCreateSitePrompt
    }

    private var selectedCountryOption: DiveSiteSelectableCountry? {
        let name = DiveSiteCountryPresentation.canonicalDisplayName(for: newSiteDraft.country)
        guard !name.isEmpty else { return nil }
        let code = DiveSiteCountryPresentation.isoRegionCode(forCountryName: name) ?? ""
        return DiveSiteSelectableCountry(
            name: name,
            isoRegionCode: code,
            flagEmoji: DiveSiteCountryPresentation.flagEmoji(forCountryName: name)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TripPlannerDateFieldRow(
                        title: "Date",
                        valueText: DiveTripDateRangePickerPresentation.formattedFieldDate(calendarDay),
                        isPlaceholder: false,
                        accessibilityIdentifier: "ManualSnorkelEntry.Date"
                    ) {
                        focusedField = nil
                        isDatePickerExpanded.toggle()
                    }

                    if isDatePickerExpanded {
                        TripSingleDateCalendarView(
                            selectedDate: $calendarDay,
                            visibleMonthAnchor: calendarDay,
                            onDateSelected: { day in
                                startTime = ManualSnorkelEntryTiming.combining(day: day, time: startTime)
                                isDatePickerExpanded = false
                            }
                        )
                        .tripPlannerSingleCalendarChrome()
                    }

                    DatePicker(
                        "Start time",
                        selection: $startTime,
                        displayedComponents: .hourAndMinute
                    )
                    .datePickerStyle(.compact)
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField("Site name", text: $siteQuery)
                        .focused($focusedField, equals: .siteName)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit { focusedField = nil }
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("ManualSnorkelEntry.SiteName")

                    ForEach(siteSuggestions) { site in
                        Button {
                            choose(site)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.siteName)
                                    .foregroundStyle(AppTheme.Colors.textPrimary)
                                if !site.placeLine.isEmpty {
                                    Text(site.placeLine)
                                        .font(.footnote)
                                        .foregroundStyle(AppTheme.Colors.secondaryText)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("ManualSnorkelEntry.SiteSuggestion.\(site.id.uuidString)")
                    }

                    if showsCreateSitePrompt {
                        Button {
                            isCreatingNewSite = true
                            focusedField = nil
                        } label: {
                            Text(ManualSnorkelSiteMatching.createSitePrompt)
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.Colors.tabSelected)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("ManualSnorkelEntry.CreateSite")
                    }

                    if showsNewSiteFields {
                        Button {
                            focusedField = nil
                            showsCountryPicker = true
                        } label: {
                            HStack(spacing: AppTheme.Spacing.sm) {
                                Text("Country")
                                    .foregroundStyle(AppTheme.Colors.textPrimary)
                                Spacer(minLength: AppTheme.Spacing.sm)
                                if let country = selectedCountryOption {
                                    if let flag = country.flagEmoji, !flag.isEmpty {
                                        Text(flag)
                                            .accessibilityHidden(true)
                                    }
                                    Text(country.name)
                                        .foregroundStyle(AppTheme.Colors.secondaryText)
                                        .lineLimit(1)
                                } else {
                                    Text(DiveSiteFormPresentation.countryPlaceholder)
                                        .foregroundStyle(AppTheme.Colors.secondaryText)
                                }
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.Colors.tabUnselected)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("ManualSnorkelEntry.NewSite.Country")

                        TextField("Region", text: $newSiteDraft.region)
                            .focused($focusedField, equals: .region)
                            .textInputAutocapitalization(.words)
                            .listRowBackground(Color.clear)
                            .accessibilityIdentifier("ManualSnorkelEntry.NewSite.Region")

                        TextField("Body of water", text: $newSiteDraft.bodyOfWater)
                            .focused($focusedField, equals: .bodyOfWater)
                            .textInputAutocapitalization(.words)
                            .listRowBackground(Color.clear)
                            .accessibilityIdentifier("ManualSnorkelEntry.NewSite.BodyOfWater")

                        Picker("Water type", selection: $newSiteDraft.waterType) {
                            ForEach(DiveWaterType.allCases) { type in
                                Text(type.displayTitle).tag(type)
                            }
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("ManualSnorkelEntry.NewSite.WaterType")

                        DiveSiteCoordinatePickerMapView(
                            latitudeText: $newSiteDraft.latitudeText,
                            longitudeText: $newSiteDraft.longitudeText
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("ManualSnorkelEntry.NewSite.Map")

                        TextField("Latitude", text: $newSiteDraft.latitudeText)
                            .focused($focusedField, equals: .latitude)
                            .keyboardType(.decimalPad)
                            .listRowBackground(Color.clear)
                            .accessibilityIdentifier("ManualSnorkelEntry.NewSite.Latitude")

                        TextField("Longitude", text: $newSiteDraft.longitudeText)
                            .focused($focusedField, equals: .longitude)
                            .keyboardType(.decimalPad)
                            .listRowBackground(Color.clear)
                            .accessibilityIdentifier("ManualSnorkelEntry.NewSite.Longitude")
                    }

                    if let mapPreviewSite {
                        DiveLocationMapView(
                            coordinate: mapPreviewSite.coordinate,
                            layoutHeight: Self.mapPreviewHeight,
                            sheetHeightFraction: DiveActivityOverviewPanelMetrics.referenceLargeHeightFraction,
                            isUserInteractionEnabled: false
                        )
                        .frame(height: Self.mapPreviewHeight)
                        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Sheet.cornerRadius, style: .continuous))
                        .listRowBackground(Color.clear)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Map preview")
                        .accessibilityIdentifier("ManualSnorkelEntry.SiteMapPreview")
                    }
                } header: {
                    Text("Site")
                } footer: {
                    Text("Optional. Leave blank for no site, choose a catalog dive site, or create a new one.")
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.plain)
            .navigationTitle("New Snorkel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: SnorkelActivityManualCreation.cancelAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: confirm,
                        accessibilityIdentifier: SnorkelActivityManualCreation.doneAccessibilityIdentifier
                    )
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        focusedField = nil
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.tabSelected)
                }
            }
            .onChange(of: siteQuery) { _, newValue in
                guard let selectedCatalogSite else { return }
                if !ManualSnorkelSiteMatching.queryMatchesSelectedSite(newValue, site: selectedCatalogSite) {
                    selectedSiteID = nil
                }
            }
        }
        .diveSiteCountryPickerSheet(
            isPresented: $showsCountryPicker,
            selectedCountry: $newSiteDraft.country
        )
        .diveActivityOverviewPanelModalSheetPresentation()
        .task {
            let container = modelContext.container
            let loaded = await ManualSnorkelSiteCatalog.load(container: container)
            catalogSites = loaded
        }
        .accessibilityIdentifier("ManualSnorkelEntry.Sheet")
    }

    private func choose(_ site: ManualSnorkelCatalogSite) {
        selectedSiteID = site.id
        siteQuery = site.siteName
        isCreatingNewSite = false
        focusedField = nil
    }

    private func confirm() {
        focusedField = nil
        let siteSelection: ManualDiveEntrySiteSelection
        if showsNewSiteFields {
            siteSelection = ManualSnorkelSiteMatching.newSiteSelection(
                query: siteQuery,
                draft: newSiteDraft
            )
        } else {
            siteSelection = ManualSnorkelSiteMatching.selection(
                query: siteQuery,
                selectedSiteID: selectedSiteID,
                sites: catalogSites
            )
        }
        onConfirm(
            ManualSnorkelEntryInput(
                startTime: ManualSnorkelEntryTiming.combining(day: calendarDay, time: startTime),
                siteSelection: siteSelection
            )
        )
        dismiss()
    }

    private static let mapPreviewHeight: CGFloat = 180
}
