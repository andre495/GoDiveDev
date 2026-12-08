import SwiftData
import SwiftUI
import UIKit

/// Map-tab stats editor for the owner's snorkel — same Cancel/Done chrome as snorkel notes.
struct SnorkelActivityMapStatsEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Bindable var activity: SnorkelActivity
    let displayUnits: DiveDisplayUnitSystem

    @State private var draft: SnorkelActivityMapStatsEditing.Draft

    init(activity: SnorkelActivity, displayUnits: DiveDisplayUnitSystem) {
        self.activity = activity
        self.displayUnits = displayUnits
        _draft = State(
            initialValue: SnorkelActivityMapStatsEditing.loadDraft(
                from: activity,
                displayUnits: displayUnits
            )
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                statSection(
                    title: "Duration",
                    placeholder: "Minutes",
                    text: $draft.durationText,
                    keyboard: .numberPad,
                    identifier: "SnorkelMapStatsEditSheet.Duration"
                )
                statSection(
                    title: "Swim distance",
                    placeholder: displayUnits == .metric ? "Meters" : "Yards",
                    text: $draft.swimDistanceText,
                    keyboard: .decimalPad,
                    identifier: "SnorkelMapStatsEditSheet.SwimDistance"
                )
                statSection(
                    title: "Max depth",
                    placeholder: displayUnits == .metric ? "Meters" : "Feet",
                    text: $draft.maxDepthText,
                    keyboard: .decimalPad,
                    identifier: "SnorkelMapStatsEditSheet.MaxDepth"
                )
                statSection(
                    title: "Avg temp",
                    placeholder: displayUnits == .metric ? "°C" : "°F",
                    text: $draft.avgTemperatureText,
                    keyboard: .decimalPad,
                    identifier: "SnorkelMapStatsEditSheet.AvgTemperature"
                )
            }
            .scrollContentBackground(.hidden)
            .listStyle(.plain)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    AppGlassToolbarCancelButton(
                        action: { dismiss() },
                        accessibilityIdentifier: "SnorkelMapStatsEditSheet.Cancel"
                    )
                }
                ToolbarItem(placement: .confirmationAction) {
                    AppGlassProminentDoneButton(
                        action: saveAndDismiss,
                        accessibilityIdentifier: "SnorkelMapStatsEditSheet.Done"
                    )
                }
            }
        }
        .diveActivityOverviewPanelModalSheetPresentation()
        .accessibilityIdentifier("SnorkelMapStatsEditSheet.Root")
    }

    private func statSection(
        title: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType,
        identifier: String
    ) -> some View {
        Section {
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier(identifier)
        } header: {
            Text(title)
        }
    }

    private func saveAndDismiss() {
        SnorkelActivityMapStatsEditing.apply(
            draft,
            to: activity,
            displayUnits: displayUnits
        )
        try? modelContext.save()
        dismiss()
    }
}
