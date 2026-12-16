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
    @State private var savedNewSiteDraft: DiveSiteFormDraft?
    @State private var newSiteDraft = DiveSiteFormDraft(
        siteName: "",
        country: "",
        region: "",
        bodyOfWater: "",
        latitudeText: "",
        longitudeText: ""
    )
    @State private var showsCountryPicker = false
    @State private var didStartSiteCatalogLoad = false
    @FocusState private var focusedField: ManualActivitySiteField?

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

                ManualActivitySiteEntrySection(
                    accessibilityPrefix: "ManualSnorkelEntry",
                    footerText: "Optional. Leave blank for no site, or choose a dive site. Save site stores a new one. Done saves the snorkel.",
                    catalogSites: catalogSites,
                    siteQuery: $siteQuery,
                    selectedSiteID: $selectedSiteID,
                    isCreatingNewSite: $isCreatingNewSite,
                    savedNewSiteDraft: $savedNewSiteDraft,
                    newSiteDraft: $newSiteDraft,
                    showsCountryPicker: $showsCountryPicker,
                    focusedField: $focusedField
                )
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
                if focusedField?.keepsKeyboardDoneAccessory == true {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") {
                            focusedField = nil
                        }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.tabSelected)
                    }
                }
            }
        }
        .diveSiteCountryPickerSheet(
            isPresented: $showsCountryPicker,
            selectedCountry: $newSiteDraft.country
        )
        .diveActivityOverviewPanelModalSheetPresentation()
        .onAppear {
            guard !didStartSiteCatalogLoad else { return }
            didStartSiteCatalogLoad = true
            let container = modelContext.container
            let ownerProfileID = AccountSession.shared.currentProfile?.id
            Task { @MainActor in
                catalogSites = await ManualSnorkelSiteCatalog.load(
                    container: container,
                    ownerProfileID: ownerProfileID
                )
            }
        }
        .accessibilityIdentifier("ManualSnorkelEntry.Sheet")
    }

    private func confirm() {
        focusedField = nil
        let siteSelection = ManualSnorkelSiteMatching.confirmedSelection(
            savedNewSite: savedNewSiteDraft,
            query: siteQuery,
            selectedSiteID: selectedSiteID,
            sites: catalogSites
        )
        onConfirm(
            ManualSnorkelEntryInput(
                startTime: ManualSnorkelEntryTiming.combining(day: calendarDay, time: startTime),
                siteSelection: siteSelection
            )
        )
        dismiss()
    }
}
