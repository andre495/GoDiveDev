import SwiftData
import SwiftUI

struct SettingsGarminSection: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppUserSettings.garminConnectedKey) private var isConnected = false
    @State private var session = GarminConnectSession()
    @State private var isWorking = false
    @State private var alertMessage: String?
    @State private var showsHistoryChoice = false
    @State private var showsHistoryPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            SettingsSectionHeader(
                title: SettingsPresentation.Garmin.sectionTitle,
                infoMessage: SettingsPresentation.Garmin.infoMessage
            )

            Text(SettingsPresentation.Garmin.snorkelOnlyMessage)
                .font(.footnote)
                .foregroundStyle(AppTheme.Colors.tabUnselected)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: primaryAction) {
                HStack(spacing: AppTheme.Spacing.sm) {
                    Text(buttonTitle)
                        .font(.body.weight(.regular))
                        .foregroundStyle(isConnected ? AppTheme.Colors.textPrimary : AppTheme.Colors.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if isWorking {
                        ProgressView()
                    } else if isConnected {
                        Text(SettingsPresentation.Garmin.connectedStatus)
                            .font(.body)
                            .foregroundStyle(AppTheme.Colors.tabUnselected)
                    }
                }
                .padding(.vertical, AppTheme.Spacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
            .accessibilityIdentifier(SettingsPresentation.Garmin.accessibilityIdentifier)

            if isConnected {
                Button(action: { showsHistoryChoice = true }) {
                    Text(SettingsPresentation.Garmin.historyRowTitle)
                        .font(.body.weight(.regular))
                        .foregroundStyle(AppTheme.Colors.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, AppTheme.Spacing.sm)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
                .accessibilityIdentifier("Settings.GarminHistory")
            }
        }
        .confirmationDialog(
            SettingsPresentation.Garmin.historyPromptTitle,
            isPresented: $showsHistoryChoice,
            titleVisibility: .visible
        ) {
            Button(SettingsPresentation.Garmin.historyAllTitle) { startHistoryImport(.all) }
            Button(SettingsPresentation.Garmin.historyChooseTitle) { startHistoryImport(.choose) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(SettingsPresentation.Garmin.historyPromptMessage)
        }
        .sheet(isPresented: $showsHistoryPicker) {
            GarminHistoryPickerSheet(session: session) {
                await GarminInboxImportSync.importStagedFiles(modelContext: modelContext)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .appSheetPresentationChrome()
        }
        .alert(SettingsPresentation.Garmin.sectionTitle, isPresented: showsAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? SettingsPresentation.Garmin.failureMessage)
        }
    }

    private var buttonTitle: String {
        isConnected
            ? SettingsPresentation.Garmin.disconnectTitle
            : SettingsPresentation.Garmin.connectTitle
    }

    private var showsAlert: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { isPresented in
                if !isPresented { alertMessage = nil }
            }
        )
    }

    private func primaryAction() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            if isConnected {
                let didDisconnect = await session.disconnect()
                isWorking = false
                if didDisconnect {
                    isConnected = false
                } else {
                    alertMessage = SettingsPresentation.Garmin.disconnectFailureMessage
                }
            } else {
                let result = await session.connect()
                isWorking = false
                switch result {
                case .connected:
                    isConnected = true
                    await session.pingNewActivities()
                    await GarminInboxImportSync.importStagedFiles(modelContext: modelContext)
                case .cancelled:
                    break
                case .failed:
                    alertMessage = SettingsPresentation.Garmin.failureMessage
                }
            }
        }
    }

    private func startHistoryImport(_ choice: GarminHistoryImportChoice) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            let result = await session.chooseHistoryImport(choice)
            isWorking = false
            switch result {
            case .started where choice == .choose:
                showsHistoryPicker = true
            case .started, .skipped:
                break
            case .failed:
                alertMessage = SettingsPresentation.Garmin.historyFailureMessage
            }
        }
    }
}
