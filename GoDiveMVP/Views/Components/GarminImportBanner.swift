import SwiftUI

struct GarminImportBanner: View {
    var phase: GarminImportBannerPhase
    var onOpen: () -> Void
    var onDismiss: () -> Void

    private var canOpen: Bool {
        if case .ready = phase { return true }
        return false
    }

    var body: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            Button(action: onOpen) {
                HStack(spacing: AppTheme.Spacing.sm) {
                    if canOpen {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.Colors.accent)
                            .accessibilityHidden(true)
                    } else {
                        GoDiveRotateLoadingIndicator(
                            size: .compact,
                            tint: AppTheme.Colors.secondaryText,
                            accessibilityLabel: "Importing"
                        )
                    }
                    Text(GarminImportBannerPresentation.message(for: phase))
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.primaryText)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canOpen)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, AppTheme.Spacing.md)
        .padding(.vertical, AppTheme.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(AppTheme.Colors.surfaceElevated)
                .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
        )
        .padding(.horizontal, AppTheme.Spacing.md)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityIdentifier("GarminImport.Banner")
    }
}
