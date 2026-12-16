import SwiftData
import SwiftUI

/// Creates a catalog **`DiveSite`** from **Explore** without linking a dive.
struct ExploreCatalogDiveSiteAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var onSaved: (UUID) -> Void

    @State private var draft = DiveSiteFormDraft(
        siteName: "",
        country: "",
        region: "",
        bodyOfWater: "",
        latitudeText: "",
        longitudeText: ""
    )
    @State private var saveErrorMessage: String?
    @State private var showsCountryPicker = false
    @State private var submitToGoDive = false
    @State private var submissionAttachment: GoDiveCatalogSubmission.Attachment?
    @State private var isFinishingSave = false

    var body: some View {
        NavigationStack {
            Form {
                DiveSiteFormContent(
                    draft: $draft,
                    fallbackCoordinate: nil,
                    clearsListRowBackgrounds: true,
                    showsCountryPicker: $showsCountryPicker
                )
                CatalogSubmissionSection(
                    kind: .diveSite,
                    isOn: $submitToGoDive,
                    isReady: GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft),
                    attachment: $submissionAttachment
                )
            }
            .scrollContentBackground(.hidden)
            .listStyle(.plain)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: ExploreDiveSiteAddPresentation.cancelAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: saveSite,
                        accessibilityIdentifier: ExploreDiveSiteAddPresentation.doneAccessibilityIdentifier,
                        isEnabled: canConfirm && !isFinishingSave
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
        .accessibilityIdentifier("Explore.AddDiveSiteSheet.Root")
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )
    }

    private var canConfirm: Bool {
        guard DiveSiteFormValidation.canSave(draft: draft) else { return false }
        guard submitToGoDive else { return true }
        return GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft)
    }

    private func saveSite() {
        guard !isFinishingSave, canConfirm else { return }
        guard let siteName = DiveSiteFormValidation.sanitizedSiteName(draft.siteName) else { return }

        let parsed = DiveSiteFormValidation.parsedCoordinate(
            latitudeText: draft.latitudeText,
            longitudeText: draft.longitudeText
        )
        let draftSnapshot = draft
        let wantsSubmission = submitToGoDive
        let attachment = submissionAttachment
        isFinishingSave = true

        Task { @MainActor in
            do {
                let site = try DiveActivitySiteAssociation.createCatalogSite(
                    siteName: siteName,
                    country: DiveSiteFormValidation.sanitizedPlaceField(draftSnapshot.country),
                    region: DiveSiteFormValidation.sanitizedPlaceField(draftSnapshot.region),
                    bodyOfWater: DiveSiteFormValidation.sanitizedPlaceField(draftSnapshot.bodyOfWater),
                    latCoords: parsed?.latitude,
                    longCoords: parsed?.longitude,
                    waterType: draftSnapshot.waterType,
                    modelContext: modelContext
                )
                if parsed != nil {
                    await DiveSiteTimeZoneResolution.ensureResolved(
                        for: site,
                        at: Date(),
                        resolver: MapKitGeocodingTimeZoneResolver.shared
                    )
                    try modelContext.save()
                }
                onSaved(site.id)
                let submission = wantsSubmission
                    ? GoDiveCatalogSubmission.diveSiteMessage(
                        draft: draftSnapshot,
                        attachment: attachment,
                        reference: site.id.uuidString
                    )
                    : nil
                GoDiveMailComposePresentation.presentAfterSave(submission) {
                    dismiss()
                }
            } catch {
                isFinishingSave = false
                saveErrorMessage = error.localizedDescription
            }
        }
    }
}
