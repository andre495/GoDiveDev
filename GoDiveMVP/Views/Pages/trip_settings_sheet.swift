import SwiftData
import SwiftUI

/// Per-trip settings. Activity sharing is stored on this user’s copy of the trip.
struct TripSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Bindable var trip: DiveTrip

    var body: some View {
        NavigationStack {
            Form {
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
            .navigationTitle(TripActivitySharePresentation.settingsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("TripSettings.Done")
                }
            }
        }
        .appSheetPresentationChrome()
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("TripSettings.Root")
    }

    private var shareActivitiesBinding: Binding<Bool> {
        Binding(
            get: { trip.sharesActivitiesWithTripBuddies },
            set: { newValue in
                trip.sharesActivitiesWithTripBuddies = newValue
                trip.updatedAt = .now
                try? modelContext.save()
            }
        )
    }
}
