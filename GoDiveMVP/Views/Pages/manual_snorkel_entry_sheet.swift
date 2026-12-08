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
    @FocusState private var isSiteNameFocused: Bool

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
        guard ManualSnorkelSiteMatching.showsMapPreview(for: selectedCatalogSite) else { return nil }
        return selectedCatalogSite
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
                        isSiteNameFocused = false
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
                        .focused($isSiteNameFocused)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit { isSiteNameFocused = false }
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
                    Text("Optional. Leave blank for no site, or choose a catalog dive site.")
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
                        isSiteNameFocused = false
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
        isSiteNameFocused = false
    }

    private func confirm() {
        isSiteNameFocused = false
        onConfirm(
            ManualSnorkelEntryInput(
                startTime: ManualSnorkelEntryTiming.combining(day: calendarDay, time: startTime),
                siteSelection: ManualSnorkelSiteMatching.selection(
                    query: siteQuery,
                    selectedSiteID: selectedSiteID,
                    sites: catalogSites
                )
            )
        )
        dismiss()
    }

    private static let mapPreviewHeight: CGFloat = 180
}
