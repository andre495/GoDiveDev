import SwiftData
import SwiftUI

/// Choose or create the site for an existing dive or snorkel. Same fields as manual entry.
struct ActivitySiteEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var onConfirm: (ActivitySiteEditChange) -> Void

    @State private var catalogSites: [ManualSnorkelCatalogSite] = []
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

    init(
        initialSiteName: String,
        initialSiteID: UUID?,
        onConfirm: @escaping (ActivitySiteEditChange) -> Void
    ) {
        self.onConfirm = onConfirm
        _siteQuery = State(initialValue: initialSiteName)
        _selectedSiteID = State(initialValue: initialSiteID)
    }

    var body: some View {
        NavigationStack {
            Form {
                ManualActivitySiteEntrySection(
                    accessibilityPrefix: ActivitySiteEdit.siteSectionAccessibilityPrefix,
                    footerText: ActivitySiteEdit.footerText,
                    sectionTitle: "Name",
                    nameFieldPrompt: "Name",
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
            .navigationTitle("Activity name")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: ActivitySiteEdit.cancelAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: confirm,
                        accessibilityIdentifier: ActivitySiteEdit.doneAccessibilityIdentifier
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
        .accessibilityIdentifier(ActivitySiteEdit.sheetAccessibilityIdentifier)
    }

    private func confirm() {
        focusedField = nil
        let confirmed = ManualSnorkelSiteMatching.confirmedSelection(
            savedNewSite: savedNewSiteDraft,
            query: siteQuery,
            selectedSiteID: selectedSiteID,
            sites: catalogSites
        )
        onConfirm(ActivitySiteEdit.change(confirmed: confirmed, query: siteQuery))
        dismiss()
    }
}
