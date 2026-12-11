import Foundation

/// Photo sources for a person avatar.
/// At most one of **`localProfilePhoto`** / **`photoURL`** is the image to show.
struct DiveBuddyAvatarChipSources: Equatable, Sendable {
    var localProfilePhoto: Data?
    var photoURL: String?
}

/// Avatar priority, highest first:
/// 1. GoDive profile image when one exists (network URL, cached; the signed-in diver's own JPEG)
/// 2. Photo the signed-in diver uploaded for someone who has no GoDive profile image
/// 3. Contact photo when a Contacts match has one
/// 4. Neither — callers show initials
enum DiveBuddyAvatarChipPresentation: Sendable {
    nonisolated static func sources(
        profilePhoto: Data?,
        linkedPhotoURL: String? = nil,
        firebaseUID: String? = nil,
        lookup: BuddyFeedAvatarLookup = .empty,
        userUploadedProfilePhoto: Data? = nil,
        contactsIdentifier: String? = nil
    ) -> DiveBuddyAvatarChipSources {
        let uid = trimmedNonEmpty(firebaseUID)
        let graphURL = uid.flatMap { trimmedNonEmpty(lookup.friendPhotoURLByUID[$0]) }
        let linkedURL = trimmedNonEmpty(linkedPhotoURL)
        let isSignedInUser = uid != nil && uid == trimmedNonEmpty(lookup.currentFirebaseUID)
        let selfRemoteURL = isSignedInUser ? trimmedNonEmpty(lookup.currentRemotePhotoURL) : nil
        let goDivePhotoURL = graphURL ?? linkedURL ?? selfRemoteURL
        let isGoDiveUser = isSignedInUser || uid != nil || goDivePhotoURL != nil

        let hasContact = trimmedNonEmpty(contactsIdentifier) != nil
        let contactPhoto = hasContact ? nonEmptyData(profilePhoto) : nil
        let userUploaded = nonEmptyData(userUploadedProfilePhoto)
            ?? (hasContact ? nil : nonEmptyData(profilePhoto))

        if isGoDiveUser {
            if isSignedInUser, let selfPhoto = nonEmptyData(lookup.currentLocalProfilePhoto) {
                return DiveBuddyAvatarChipSources(localProfilePhoto: selfPhoto, photoURL: nil)
            }
            if let goDivePhotoURL {
                return DiveBuddyAvatarChipSources(localProfilePhoto: nil, photoURL: goDivePhotoURL)
            }
        }

        if let userUploaded {
            return DiveBuddyAvatarChipSources(localProfilePhoto: userUploaded, photoURL: nil)
        }
        if let contactPhoto {
            return DiveBuddyAvatarChipSources(localProfilePhoto: contactPhoto, photoURL: nil)
        }
        return DiveBuddyAvatarChipSources(localProfilePhoto: nil, photoURL: nil)
    }

    nonisolated static func sources(
        for buddy: DiveBuddy,
        lookup: BuddyFeedAvatarLookup = .empty
    ) -> DiveBuddyAvatarChipSources {
        sources(
            profilePhoto: buddy.profilePhoto,
            linkedPhotoURL: buddy.linkedPhotoURL,
            firebaseUID: DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: buddy),
            lookup: lookup,
            userUploadedProfilePhoto: buddy.userUploadedProfilePhoto,
            contactsIdentifier: buddy.contactsIdentifier
        )
    }

    nonisolated private static func nonEmptyData(_ value: Data?) -> Data? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    nonisolated private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else { return nil }
        return trimmed
    }
}
