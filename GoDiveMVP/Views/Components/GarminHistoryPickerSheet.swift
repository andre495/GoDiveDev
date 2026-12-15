import SwiftUI

struct GarminHistoryPickerSheet: View {
    var session: GarminConnectSession
    var onImported: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var activities: [GarminHistoryActivity] = []
    @State private var selected: Set<String> = []
    @State private var isLoading = true
    @State private var isImporting = false
    @State private var showsFailure = false

    var body: some View {
        NavigationStack {
            Group {
                if activities.isEmpty {
                    VStack(spacing: AppTheme.Spacing.md) {
                        if isLoading {
                            ProgressView()
                        }
                        Text(SettingsPresentation.Garmin.historyEmptyMessage)
                            .font(.body)
                            .foregroundStyle(AppTheme.Colors.tabUnselected)
                            .multilineTextAlignment(.center)
                        Button(SettingsPresentation.Garmin.historyCheckAgainTitle) {
                            Task { await reload() }
                        }
                        .font(.body.weight(.semibold))
                    }
                    .padding(AppTheme.Spacing.lg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(activities) { activity in
                        Button {
                            toggle(activity.summaryId)
                        } label: {
                            HStack(spacing: AppTheme.Spacing.sm) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(GarminHistoryPresentation.rowTitle(
                                        activityName: activity.activityName,
                                        activityType: activity.activityType
                                    ))
                                    .font(.body)
                                    .foregroundStyle(AppTheme.Colors.textPrimary)
                                    Text(GarminHistoryPresentation.rowSubtitle(
                                        startTimeInSeconds: activity.startTimeInSeconds,
                                        deviceName: activity.deviceName,
                                        timeZone: .current
                                    ))
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.Colors.tabUnselected)
                                }
                                Spacer(minLength: AppTheme.Spacing.sm)
                                if selected.contains(activity.summaryId) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AppTheme.Colors.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle(SettingsPresentation.Garmin.historyChooseTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(SettingsPresentation.Garmin.historyImportButton) {
                        Task { await importSelected() }
                    }
                    .disabled(selected.isEmpty || isImporting)
                }
            }
        }
        .task { await reload() }
        .alert(SettingsPresentation.Garmin.sectionTitle, isPresented: $showsFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(SettingsPresentation.Garmin.historyImportFailureMessage)
        }
    }

    private func toggle(_ summaryId: String) {
        if selected.contains(summaryId) {
            selected.remove(summaryId)
        } else {
            selected.insert(summaryId)
        }
    }

    private func reload() async {
        isLoading = true
        if let listed = await session.listHistoryActivities() {
            activities = listed
            selected = selected.filter { id in listed.contains { $0.summaryId == id } }
        }
        isLoading = false
    }

    private func importSelected() async {
        guard !isImporting, !selected.isEmpty else { return }
        isImporting = true
        let ids = activities.map(\.summaryId).filter { selected.contains($0) }
        let didImport = await session.importHistoryActivities(summaryIds: ids)
        isImporting = false
        guard didImport else {
            showsFailure = true
            return
        }
        await onImported()
        dismiss()
    }
}
