import SwiftData
import SwiftUI

/// Sheet form to create a user-owned **`MarineLife`** catalog row.
struct FieldGuideMarineLifeAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var onSaved: (String) -> Void

    @State private var form = FieldGuideMarineLifeAddPresentation.FormValues()
    @State private var saveErrorMessage: String?
    @State private var submitToGoDive = false
    @State private var submissionAttachment: GoDiveCatalogSubmission.Attachment?
    @State private var isFinishingSave = false
    @State private var persistedSpeciesUUID: String?

    var body: some View {
        NavigationStack {
            Form {
                FieldGuideMarineLifeFormContent(form: $form)
                CatalogSubmissionSection(
                    kind: .marineLife,
                    isOn: $submitToGoDive,
                    isReady: GoDiveCatalogSubmission.canSubmitMarineLife(form: form),
                    attachment: $submissionAttachment
                )
            }
            .scrollContentBackground(.hidden)
            .listStyle(.plain)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: "FieldGuide.AddSpeciesSheet.Cancel"
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: saveSpecies,
                        accessibilityIdentifier: "FieldGuide.AddSpeciesSheet.Done",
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
        .fieldGuideMarineLifeAddSheetPresentation()
        .accessibilityIdentifier("FieldGuide.AddSpeciesSheet.Root")
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )
    }

    private var canConfirm: Bool {
        guard FieldGuideMarineLifeAddPresentation.canSave(form) else { return false }
        guard submitToGoDive else { return true }
        return GoDiveCatalogSubmissionUpload.allowsSubmit(
            isReady: GoDiveCatalogSubmission.canSubmitMarineLife(form: form)
        )
    }

    private func saveSpecies() {
        guard !isFinishingSave, canConfirm else { return }
        isFinishingSave = true

        let reference: String
        if let persistedSpeciesUUID {
            reference = persistedSpeciesUUID
        } else {
            let species = FieldGuideMarineLifeAddPresentation.makeMarineLife(from: form)
            modelContext.insert(species)
            do {
                try modelContext.save()
            } catch {
                isFinishingSave = false
                saveErrorMessage = error.localizedDescription
                return
            }
            persistedSpeciesUUID = species.uuid
            onSaved(species.uuid)
            reference = species.uuid
        }

        let submission = submitToGoDive
            ? GoDiveCatalogSubmission.marineLifeMessage(
                form: form,
                attachment: submissionAttachment,
                reference: reference
            )
            : nil
        GoDiveCatalogSubmissionDelivery.deliverAfterSave(submission) {
            dismiss()
        } onFailure: { message in
            isFinishingSave = false
            saveErrorMessage = message
        }
    }
}
