import SwiftData
import SwiftUI

/// Confirms date and optional catalog dive site before **`DiveActivityManualCreation`** inserts a manual dive.
struct ManualDiveEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var onConfirm: (ManualDiveEntryInput) -> Void

    @State private var catalogSites: [ManualSnorkelCatalogSite] = []
    @State private var startTime = Date()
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
                    DatePicker(
                        "Date",
                        selection: $startTime,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("ManualDiveEntry.Date")
                }

                ManualActivitySiteEntrySection(
                    accessibilityPrefix: "ManualDiveEntry",
                    footerText: "Optional. Leave blank for no site, or choose a dive site. Save site stores a new one. Done saves the dive.",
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: DiveActivityManualCreation.cancelAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: confirm,
                        accessibilityIdentifier: DiveActivityManualCreation.doneAccessibilityIdentifier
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
        .accessibilityIdentifier("ManualDiveEntry.Sheet")
    }

    private func confirm() {
        focusedField = nil
        onConfirm(
            ManualDiveEntryInput(
                startTime: startTime,
                siteSelection: ManualSnorkelSiteMatching.confirmedSelection(
                    savedNewSite: savedNewSiteDraft,
                    query: siteQuery,
                    selectedSiteID: selectedSiteID,
                    sites: catalogSites
                )
            )
        )
        dismiss()
    }
}
