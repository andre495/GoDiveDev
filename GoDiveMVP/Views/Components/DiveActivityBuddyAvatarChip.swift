import SwiftUI

/// Avatar with first-name caption for a dive buddy on overview / details.
/// Shows the winning image from **`DiveBuddyAvatarChipPresentation`** (GoDive profile, upload, or contact).
struct DiveActivityBuddyAvatarChip: View {
    let displayName: String
    let profilePhoto: Data?
    var photoURL: String? = nil
    var avatarDiameter: CGFloat = 56
    var showsGoDiveUserPin: Bool = false
    /// “invited” or “shared” for a buddy tagged with the did-not-record share.
    var statusCaption: String? = nil

    private var firstName: String {
        DiveBuddyPresentation.firstName(from: displayName)
    }

    private var accessibilityLabelText: String {
        var parts = [displayName]
        if showsGoDiveUserPin {
            parts.append(GoDiveUserAvatarPinPresentation.accessibilityLabel)
        }
        if let statusCaption, !statusCaption.isEmpty {
            parts.append(statusCaption)
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: AppTheme.Spacing.sm) {
            FriendSharedMapOwnerAvatarView(
                displayName: displayName,
                photoURL: photoURL,
                diameter: avatarDiameter,
                showsGoDiveUserPin: showsGoDiveUserPin,
                localProfilePhoto: profilePhoto
            )
            Text(firstName)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let statusCaption, !statusCaption.isEmpty {
                Text(verbatim: statusCaption)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(width: max(avatarDiameter, 52))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabelText)
    }
}
