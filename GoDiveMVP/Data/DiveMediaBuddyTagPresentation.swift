import CoreGraphics
import Foundation

/// Rows for buddies already tagged on a dive media item.
enum DiveMediaBuddyTagPresentation {

    struct TaggedBuddyRow: Identifiable, Equatable, Sendable {
        var id: UUID { buddyID }
        let buddyID: UUID
        let displayName: String
        let profilePhoto: Data?
        var photoURL: String? = nil
        var showsGoDiveUserPin: Bool = false
    }

    nonisolated static func taggedRows(
        mediaPhotoID: UUID,
        tags: [DiveMediaBuddyTag]
    ) -> [TaggedBuddyRow] {
        var seenBuddyIDs = Set<UUID>()

        return tags
            .filter { $0.mediaPhotoID == mediaPhotoID }
            .compactMap { tag -> TaggedBuddyRow? in
                guard let buddyID = tag.buddyID, !seenBuddyIDs.contains(buddyID) else { return nil }
                seenBuddyIDs.insert(buddyID)
                let buddy = tag.buddy
                let sources = buddy.map { DiveBuddyAvatarChipPresentation.sources(for: $0) }
                return TaggedBuddyRow(
                    buddyID: buddyID,
                    displayName: buddy?.displayName ?? "Buddy",
                    profilePhoto: sources?.localProfilePhoto,
                    photoURL: sources?.photoURL,
                    showsGoDiveUserPin: buddy.map(DiveBuddyFriendLinkPresentation.isLinkedFriend) ?? false
                )
            }
            .sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
    }

    nonisolated static func hasTaggedBuddiesOnMedia(
        mediaPhotoID: UUID,
        tags: [DiveMediaBuddyTag]
    ) -> Bool {
        tags.contains { $0.mediaPhotoID == mediaPhotoID }
    }

    nonisolated static let largeDetentUntaggedPrompt =
        "No buddies tagged on this photo yet. Tap + to tag who appears here."

    nonisolated static let mediumSectionTitle = "Buddies"
    nonisolated static let mediumUntaggedPrompt = "Tag buddies who appear in this photo."
    /// Avatar size for the **medium** Media buddy strip (under marine-life ovals).
    nonisolated static let mediumAvatarDiameter: CGFloat = 48
    nonisolated static let mediumChipRowSpacing: CGFloat = AppTheme.Spacing.md

    nonisolated static let sheetTitle = "Tag buddy"
    nonisolated static let doneButtonTitle = "Done"
    nonisolated static let cancelAccessibilityLabel = "Cancel"
    nonisolated static let addBuddyAccessibilityLabel = "Add buddy"
    nonisolated static let doneAccessibilityIdentifier = "DiveMediaBuddyTagPicker.Done"
    nonisolated static let cancelAccessibilityIdentifier = "DiveMediaBuddyTagPicker.Cancel"
    nonisolated static let addBuddyAccessibilityIdentifier = "DiveMediaBuddyTagPicker.AddBuddy"

    nonisolated static func taggedBuddyIDs(
        mediaPhotoID: UUID,
        tags: [DiveMediaBuddyTag]
    ) -> Set<UUID> {
        Set(
            tags.compactMap { tag in
                guard tag.mediaPhotoID == mediaPhotoID else { return nil }
                return tag.buddyID
            }
        )
    }

    nonisolated static func resolvedTaggedBuddies(
        mediaPhotoID: UUID,
        tags: [DiveMediaBuddyTag]
    ) -> [DiveBuddy] {
        var seenBuddyIDs = Set<UUID>()

        return tags
            .filter { $0.mediaPhotoID == mediaPhotoID }
            .compactMap { tag -> DiveBuddy? in
                guard let buddy = tag.buddy, let buddyID = tag.buddyID else { return nil }
                guard !seenBuddyIDs.contains(buddyID) else { return nil }
                seenBuddyIDs.insert(buddyID)
                return buddy
            }
            .sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
    }
}
