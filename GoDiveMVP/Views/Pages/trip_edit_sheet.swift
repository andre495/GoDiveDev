import SwiftData
import SwiftUI

/// Sheet form to edit an existing **`DiveTrip`**.
struct TripEditSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AccountSession.self) private var accountSession

    @Query(
        sort: [
            SortDescriptor(\DiveTrip.startDate, order: .reverse),
            SortDescriptor(\DiveTrip.createdAt, order: .reverse),
        ]
    )
    private var allTrips: [DiveTrip]

    @Query private var ownedBuddies: [DiveBuddy]

    @Bindable var trip: DiveTrip

    var onSaved: () -> Void = {}
    var onDeleted: () -> Void = {}

    @State private var form: DiveTripFormValues
    @State private var selectedBuddyIDs: Set<UUID>
    @State private var showsBuddyPicker = false
    @State private var showsCountryPicker = false
    @State private var saveErrorMessage: String?
    @State private var deleteErrorMessage: String?
    @State private var showsDeleteConfirmation = false
    @State private var shareOfferQueue = DiveTripShareOfferQueue()
    @State private var buddyIDsAtOpen: Set<UUID> = []
    @FocusState private var isTitleFocused: Bool

    init(trip: DiveTrip, onSaved: @escaping () -> Void = {}, onDeleted: @escaping () -> Void = {}) {
        self.trip = trip
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        _form = State(initialValue: DiveTripFormValues(from: trip))
        _selectedBuddyIDs = State(initialValue: DiveTripPlannedBuddyDraftPresentation.plannedBuddyIDs(on: trip))
        let filterOwnerID = trip.ownerProfileID ?? Self.noOwnerQueryToken
        _ownedBuddies = Query(
            filter: #Predicate<DiveBuddy> { $0.ownerProfileID == filterOwnerID },
            sort: [SortDescriptor(\DiveBuddy.displayName, order: .forward)]
        )
    }

    private static let noOwnerQueryToken = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    private var ownerTrips: [DiveTrip] {
        guard let ownerID = accountSession.currentProfile?.id ?? trip.ownerProfileID else { return [] }
        return allTrips.filter { $0.ownerProfileID == ownerID }
    }

    private var canSaveTrip: Bool {
        form.canSave(existingOwnerTrips: ownerTrips, excludingTripID: trip.id)
    }

    private var rosterByID: [UUID: DiveBuddy] {
        DiveTripPlannedBuddyDraftPresentation.rosterByID(
            ownedBuddies: ownedBuddies,
            selectedBuddyIDs: selectedBuddyIDs,
            modelContext: modelContext
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if canEditSharedDetails {
                TripPlannerFormContent(
                    form: $form,
                    selectedBuddyIDs: $selectedBuddyIDs,
                    ownedBuddies: ownedBuddies,
                    existingOwnerTrips: ownerTrips,
                    editingTripID: trip.id,
                    isTitleFocused: $isTitleFocused,
                    addCountriesAccessibilityIdentifier: TripPlannerPresentation.editTripCountriesAccessibilityIdentifier,
                    addBuddiesAccessibilityIdentifier: TripPlannerPresentation.editTripBuddiesAccessibilityIdentifier,
                    onAddCountries: {
                        isTitleFocused = false
                        showsCountryPicker = true
                    },
                    onAddBuddies: {
                        isTitleFocused = false
                        showsBuddyPicker = true
                    }
                )
                }

                if showsActivityShareControl {
                    Section {
                        SettingsToggleRow(
                            title: TripActivitySharePresentation.shareActivitiesTitle,
                            infoMessage: TripActivitySharePresentation.shareActivitiesInfo,
                            isOn: shareActivitiesBinding
                        )
                        .accessibilityIdentifier("TripSettings.ShareActivities")
                    } footer: {
                        Text(TripActivitySharePresentation.settingsFooter)
                    }
                }

                if canEditSharedDetails {
                Section {
                    Button("Delete trip", role: .destructive) {
                        showsDeleteConfirmation = true
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("TripEditSheet.Delete")
                }
                }
            }
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .listStyle(.plain)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: TripPlannerPresentation.editTripCancelAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: { canEditSharedDetails ? saveChanges() : dismiss() },
                        accessibilityIdentifier: TripPlannerPresentation.editTripDoneAccessibilityIdentifier,
                        isEnabled: canEditSharedDetails ? canSaveTrip : true
                    )
                }
            }
            .alert("Could not save", isPresented: saveErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveErrorMessage ?? "Try again.")
            }
            .alert("Could not delete trip", isPresented: deleteErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteErrorMessage ?? "Try again.")
            }
            .confirmationDialog(
                TripPlannerPresentation.deleteTripConfirmationTitle,
                isPresented: $showsDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete trip", role: .destructive) {
                    deleteTrip()
                }
            } message: {
                Text(TripPlannerPresentation.deleteTripConfirmationMessage(displayTitle: trip.displayTitle))
            }
            .alert(
                shareOfferQueue.current.map {
                    DiveTripShareOfferPresentation.confirmationTitle(displayName: $0.displayName)
                } ?? "",
                isPresented: DiveTripShareOfferAlertModifier.alertBinding(queue: shareOfferQueue)
            ) {
                Button(DiveTripShareOfferPresentation.shareButtonTitle) {
                    shareOfferQueue.share(modelContext: modelContext) {
                        finishAfterSave()
                    }
                }
                Button(DiveTripShareOfferPresentation.declineButtonTitle, role: .cancel) {
                    shareOfferQueue.decline {
                        finishAfterSave()
                    }
                }
            } message: {
                Text(DiveTripShareOfferPresentation.confirmationMessage)
            }
        }
        .diveActivityOverviewPanelModalSheetPresentation()
        .onAppear {
            buddyIDsAtOpen = DiveTripPlannedBuddyDraftPresentation.plannedBuddyIDs(on: trip)
        }
        .sheet(isPresented: $showsCountryPicker) {
            TripCountryPickerSheet(selectedCountries: $form.selectedCountries)
        }
        .sheet(isPresented: $showsBuddyPicker) {
            TripPlannedBuddyPickerSheet(
                selectedBuddyIDs: $selectedBuddyIDs,
                ownerProfileID: accountSession.currentProfile?.id ?? trip.ownerProfileID
            )
        }
        .accessibilityIdentifier("TripEditSheet.Root")
    }

    private var canEditSharedDetails: Bool {
        DiveTripShareLineagePresentation.canEditSharedDetails(trip)
    }

    private var showsActivityShareControl: Bool {
        TripActivitySharePresentation.showsActivityShareControl(
            isSharedTrip: TripActivitySharePresentation.isSharedTrip(
                isAcceptedInvitee: DiveTripShareLineagePresentation.isAcceptedInvite(trip),
                sharedWithFriendCount: trip.sharedWithFriendUIDs.count,
                goDiveBuddyCount: TripActivitySharePresentation.goDiveBuddyCount(
                    linkedUIDs: selectedBuddyIDs.map { rosterByID[$0] }.map {
                        $0.flatMap { DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: $0) }
                    }
                )
            )
        )
    }

    private var sheetTitle: String {
        canEditSharedDetails
            ? TripPlannerPresentation.editTripSheetTitle
            : TripActivitySharePresentation.settingsTitle
    }

    private var shareActivitiesBinding: Binding<Bool> {
        Binding(
            get: {
                TripActivitySharePresentation.effectiveSharesActivities(
                    sharesActivities: trip.sharesActivitiesWithTripBuddies,
                    preferenceConfigured: trip.hasTripActivitySharePreference
                )
            },
            set: { newValue in
                trip.sharesActivitiesWithTripBuddies = newValue
                trip.hasTripActivitySharePreference = true
                trip.updatedAt = .now
                try? modelContext.save()
            }
        )
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )
    }

    private var deleteErrorBinding: Binding<Bool> {
        Binding(
            get: { deleteErrorMessage != nil },
            set: { if !$0 { deleteErrorMessage = nil } }
        )
    }

    private func saveChanges() {
        isTitleFocused = false
        guard canSaveTrip else { return }
        guard canEditSharedDetails else {
            saveErrorMessage = DiveTripShareInvitePresentation.inviteeCannotEditMessage
            return
        }

        if let conflict = form.overlappingTrip(among: ownerTrips, excludingTripID: trip.id) {
            saveErrorMessage = DiveTripPresentation.overlappingTripMessage(displayTitle: conflict.displayTitle)
            return
        }

        let previousBuddyIDs = buddyIDsAtOpen
        form.apply(to: trip)

        DiveTripPlannedBuddyDraftPresentation.apply(
            draftBuddyIDs: selectedBuddyIDs,
            to: trip,
            rosterByID: rosterByID,
            modelContext: modelContext
        )

        do {
            if let ownerID = accountSession.currentProfile?.id ?? trip.ownerProfileID {
                let activities = try DiveActivityOwnership.activities(
                    forOwnerProfileID: ownerID,
                    modelContext: modelContext
                )
                _ = DiveTripActivityLinking.applyAutoLink(
                    to: trip,
                    activities: activities,
                    modelContext: modelContext
                )
            }
            try modelContext.save()
            DiveTripLogbookSync.notifyGroupingDidChange()
            let savedTrip = trip
            let removedFriendUIDs: [String] = previousBuddyIDs.subtracting(selectedBuddyIDs).compactMap { buddyID in
                guard let buddy = rosterByID[buddyID] else { return nil }
                return DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: buddy)
            }
            Task { @MainActor in
                await DiveTripReminderScheduler.reschedule(for: savedTrip)
                if !removedFriendUIDs.isEmpty {
                    await GoDiveTripShareSync.revokeShares(for: savedTrip, friendUIDs: removedFriendUIDs)
                    try? modelContext.save()
                }
                await GoDiveTripShareSync.republishIfShared(savedTrip, modelContext: modelContext)
            }
            let candidates = DiveTripShareOfferPresentation.candidates(
                previousBuddyIDs: previousBuddyIDs,
                newBuddyIDs: selectedBuddyIDs,
                rosterByID: rosterByID,
                trip: trip
            )
            if candidates.isEmpty {
                finishAfterSave()
            } else {
                shareOfferQueue.enqueue(candidates: candidates, for: trip)
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func finishAfterSave() {
        onSaved()
        dismiss()
    }

    private func deleteTrip() {
        let tripToDelete = trip
        Task { @MainActor in
            if DiveTripShareLineagePresentation.isSharedInviteeCopy(tripToDelete) {
                try? await GoDiveTripShareSync.declineInvite(
                    for: tripToDelete,
                    modelContext: modelContext
                )
            } else {
                await GoDiveTripShareSync.revokeShares(
                    for: tripToDelete,
                    deleteSharedTripDocument: true
                )
                do {
                    try DiveTripDeletion.deletePermanently(tripToDelete, modelContext: modelContext)
                } catch {
                    deleteErrorMessage = error.localizedDescription
                    return
                }
            }
            onDeleted()
            dismiss()
        }
    }
}
