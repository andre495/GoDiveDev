import SwiftUI

/// Corner checkbox on someone else's shared media. Checked means the item is on your activity.
struct SharedMediaAdoptionCornerButton: View {
    var isOn: Bool
    var accessibilityIdentifier: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .appToolbarIconButtonLabel()
        }
        .appStandaloneIconButtonStyle()
        .foregroundStyle(isOn ? AppTheme.Colors.accent : .white)
        .accessibilityLabel(isOn ? "Added to your activity" : "Add to your activity")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
