import SwiftData
import SwiftUI

/// Blue modal form to edit an existing dive site (catalog or user-owned).
struct DiveSiteEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    private enum BoundSite {
        case catalog(DiveSite)
        case user(UserDiveSite)
    }

    private let boundSite: BoundSite
    var onSaved: () -> Void = {}

    @State private var draft: DiveSiteFormDraft
    @State private var saveErrorMessage: String?
    @State private var showsCountryPicker = false
    @State private var submitToGoDive = false
    @State private var submissionAttachment: GoDiveCatalogSubmission.Attachment?
    @State private var isFinishingSave = false

    init(site: DiveSite, onSaved: @escaping () -> Void = {}) {
        self.boundSite = .catalog(site)
        self.onSaved = onSaved
        _draft = State(initialValue: DiveSiteFormDraft(from: site))
    }

    init(site: UserDiveSite, onSaved: @escaping () -> Void = {}) {
        self.boundSite = .user(site)
        self.onSaved = onSaved
        _draft = State(initialValue: DiveSiteFormDraft(from: site))
    }

    private var canSave: Bool {
        guard DiveSiteFormValidation.canSave(draft: draft) else { return false }
        guard submitToGoDive else { return true }
        return GoDiveCatalogSubmissionUpload.allowsSubmit(
            isReady: GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft)
        )
    }

    private var offersCatalogSubmission: Bool {
        switch boundSite {
        case .catalog(let site):
            GoDiveCatalogSubmission.offersSubmission(siteTags: site.siteTags)
        case .user(let site):
            GoDiveCatalogSubmission.offersSubmission(
                catalogDiveSiteID: site.catalogDiveSiteID,
                openDiveMapReferenceID: site.openDiveMapReferenceID
            )
        }
    }

    private var siteReference: String {
        switch boundSite {
        case .catalog(let site):
            site.id.uuidString
        case .user(let site):
            site.id.uuidString
        }
    }

    private var fallbackCoordinate: DiveCoordinate? {
        switch boundSite {
        case .catalog(let site):
            DiveMapCoordinateResolver.coordinate(from: site)
        case .user(let site):
            DiveMapCoordinateResolver.coordinate(from: site)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                DiveSiteFormContent(
                    draft: $draft,
                    fallbackCoordinate: fallbackCoordinate,
                    clearsListRowBackgrounds: true,
                    showsCountryPicker: $showsCountryPicker
                )
                if offersCatalogSubmission {
                    CatalogSubmissionSection(
                        kind: .diveSite,
                        isOn: $submitToGoDive,
                        isReady: GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft),
                        attachment: $submissionAttachment
                    )
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.plain)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: DiveSiteEditPresentation.cancelAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: saveChanges,
                        accessibilityIdentifier: DiveSiteEditPresentation.doneAccessibilityIdentifier,
                        isEnabled: canSave && !isFinishingSave
                    )
                }
            }
            .alert("Could not save", isPresented: saveErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveErrorMessage ?? "Try again.")
            }
        }
        .diveSiteAddSheetPresentation()
        .diveSiteCountryPickerSheet(isPresented: $showsCountryPicker, selectedCountry: $draft.country)
        .accessibilityIdentifier(DiveSiteEditPresentation.rootAccessibilityIdentifier)
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )
    }

    private func saveChanges() {
        guard !isFinishingSave, canSave else { return }
        let draftSnapshot = draft
        let wantsSubmission = submitToGoDive && offersCatalogSubmission
        let attachment = submissionAttachment
        let reference = siteReference
        isFinishingSave = true

        Task { @MainActor in
            do {
                switch boundSite {
                case .catalog(let site):
                    let previousLat = site.latCoords
                    let previousLon = site.longCoords
                    let parsed = DiveSiteFormValidation.parsedCoordinate(
                        latitudeText: draftSnapshot.latitudeText,
                        longitudeText: draftSnapshot.longitudeText
                    )
                    let coordsChanged = parsed?.latitude != previousLat || parsed?.longitude != previousLon
                    try DiveActivitySiteAssociation.applyCatalogSiteEdits(
                        to: site,
                        draft: draftSnapshot,
                        modelContext: modelContext,
                        persistImmediately: false
                    )
                    if coordsChanged, parsed != nil {
                        await DiveSiteTimeZoneResolution.ensureResolved(
                            for: site,
                            at: Date(),
                            resolver: MapKitGeocodingTimeZoneResolver.shared
                        )
                    }
                case .user(let site):
                    let previousLat = site.latCoords
                    let previousLon = site.longCoords
                    let parsed = DiveSiteFormValidation.parsedCoordinate(
                        latitudeText: draftSnapshot.latitudeText,
                        longitudeText: draftSnapshot.longitudeText
                    )
                    let coordsChanged = parsed?.latitude != previousLat || parsed?.longitude != previousLon
                    try DiveActivitySiteAssociation.applyUserSiteEdits(
                        to: site,
                        draft: draftSnapshot,
                        modelContext: modelContext,
                        persistImmediately: false
                    )
                    if coordsChanged, parsed != nil {
                        await DiveSiteTimeZoneResolution.ensureResolved(
                            for: site,
                            at: Date(),
                            resolver: MapKitGeocodingTimeZoneResolver.shared
                        )
                    }
                }
                try modelContext.save()
                onSaved()
                let submission = wantsSubmission
                    ? GoDiveCatalogSubmission.diveSiteMessage(
                        draft: draftSnapshot,
                        attachment: attachment,
                        reference: reference
                    )
                    : nil
                GoDiveCatalogSubmissionDelivery.deliverAfterSave(submission) {
                    dismiss()
                } onFailure: { message in
                    isFinishingSave = false
                    saveErrorMessage = message
                }
            } catch {
                isFinishingSave = false
                saveErrorMessage = error.localizedDescription
            }
        }
    }
}
