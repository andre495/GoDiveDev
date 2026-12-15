import SwiftData
import SwiftUI

struct SettingsGarminSection: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppUserSettings.garminConnectedKey) private var isConnected = false
    @State private var session = GarminConnectSession()
    @State private var isWorking = false
    @State private var alertMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            SettingsSectionHeader(
                title: SettingsPresentation.Garmin.sectionTitle,
                infoMessage: SettingsPresentation.Garmin.infoMessage
            )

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
                    await GarminInboxImportSync.importStagedFiles(modelContext: modelContext)
                case .cancelled:
                    break
                case .failed:
                    alertMessage = SettingsPresentation.Garmin.failureMessage
                }
            }
        }
    }
}
