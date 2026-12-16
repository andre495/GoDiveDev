import SwiftData
import SwiftUI

/// Blue modal form to edit a **user-created** Field Guide species.
struct FieldGuideMarineLifeEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    private enum BoundSpecies {
        case catalog(MarineLife)
        case user(UserMarineLife)
    }

    private let boundSpecies: BoundSpecies
    var onSaved: () -> Void = {}

    @State private var form: FieldGuideMarineLifeAddPresentation.FormValues
    @State private var saveErrorMessage: String?
    @State private var submitToGoDive = false
    @State private var submissionAttachment: GoDiveCatalogSubmission.Attachment?
    @State private var isFinishingSave = false

    init(species: MarineLife, onSaved: @escaping () -> Void = {}) {
        self.boundSpecies = .catalog(species)
        self.onSaved = onSaved
        _form = State(initialValue: FieldGuideMarineLifeAddPresentation.FormValues(from: species))
    }

    init(species: UserMarineLife, onSaved: @escaping () -> Void = {}) {
        self.boundSpecies = .user(species)
        self.onSaved = onSaved
        _form = State(initialValue: FieldGuideMarineLifeAddPresentation.FormValues(from: species))
    }

    init(species: FieldGuideSpeciesBinding, onSaved: @escaping () -> Void = {}) {
        switch species {
        case .catalog(let catalog):
            self.boundSpecies = .catalog(catalog)
            _form = State(initialValue: FieldGuideMarineLifeAddPresentation.FormValues(from: catalog))
        case .user(let user):
            self.boundSpecies = .user(user)
            _form = State(initialValue: FieldGuideMarineLifeAddPresentation.FormValues(from: user))
        }
        self.onSaved = onSaved
    }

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
                        accessibilityIdentifier: FieldGuideMarineLifeEditPresentation.cancelAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: saveChanges,
                        accessibilityIdentifier: FieldGuideMarineLifeEditPresentation.doneAccessibilityIdentifier,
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
        .accessibilityIdentifier(FieldGuideMarineLifeEditPresentation.rootAccessibilityIdentifier)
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

    private var speciesReference: String {
        switch boundSpecies {
        case .catalog(let species):
            species.uuid
        case .user(let species):
            species.uuid
        }
    }

    private func saveChanges() {
        guard !isFinishingSave, canConfirm else { return }
        isFinishingSave = true
        do {
            switch boundSpecies {
            case .catalog(let species):
                try FieldGuideMarineLifeAddPresentation.applyEdits(
                    to: species,
                    form: form,
                    modelContext: modelContext
                )
            case .user(let species):
                try FieldGuideMarineLifeAddPresentation.applyEdits(
                    to: species,
                    form: form,
                    modelContext: modelContext
                )
            }
            onSaved()
            let submission = submitToGoDive
                ? GoDiveCatalogSubmission.marineLifeMessage(
                    form: form,
                    attachment: submissionAttachment,
                    reference: speciesReference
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
