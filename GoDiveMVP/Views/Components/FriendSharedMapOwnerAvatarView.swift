import SwiftUI

/// Small person avatar (GoDive Storage URL, local JPEG, or initials) with an optional GoDive pin.
/// Remote loads use **`GoDiveRemoteAvatarImageCache`**; local uses **`ProfileAvatarImageCache`**.
struct FriendSharedMapOwnerAvatarView: View {
    let displayName: String
    let photoURL: String?
    let diameter: CGFloat
    /// Friend-shared owners are always GoDive users.
    var showsGoDiveUserPin: Bool = true
    /// Local JPEG when it wins over a GoDive profile image (signed-in diver, upload, or contact).
    var localProfilePhoto: Data? = nil

    var body: some View {
        ProfileAvatarView(
            profilePhoto: localProfilePhoto,
            photoURL: photoURL,
            diameter: diameter,
            iconFont: .caption.weight(.semibold),
            placeholderInitials: DiveBuddyPresentation.initials(from: displayName)
        )
        .goDiveUserAvatarPin(shows: showsGoDiveUserPin, avatarDiameter: diameter)
        .accessibilityHidden(true)
    }
}

/// Buddy avatar using **`DiveBuddyAvatarChipPresentation`** (GoDive image, then upload, then contact).
struct ResolvedBuddyAvatarView: View {
    let buddy: DiveBuddy
    var diameter: CGFloat
    var iconFont: Font = .title3
    var placeholderBackground: ProfileAvatarView.PlaceholderBackground = .surfaceElevated
    var lookup: BuddyFeedAvatarLookup = .empty

    var body: some View {
        let sources = DiveBuddyAvatarChipPresentation.sources(for: buddy, lookup: lookup)
        ProfileAvatarView(
            profilePhoto: sources.localProfilePhoto,
            photoURL: sources.photoURL,
            diameter: diameter,
            iconFont: iconFont,
            placeholderInitials: DiveBuddyPresentation.initials(from: buddy.displayName),
            placeholderBackground: placeholderBackground
        )
    }
}
