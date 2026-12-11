import SwiftUI

/// Label under the activity tab menu. Grey until the item is on your activity, then blue.
struct SharedMediaAdoptionButton: View {
    var isOn: Bool
    var accessibilityIdentifier: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(isOn ? "Added to your activity" : "Add to your activity")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? Color.white : AppTheme.Colors.secondaryText)
                .padding(.horizontal, AppTheme.Spacing.md)
                .padding(.vertical, AppTheme.Spacing.sm)
                .background(
                    isOn ? AppTheme.Colors.accent : AppTheme.Colors.surfaceMuted,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Added to your activity" : "Add to your activity")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
