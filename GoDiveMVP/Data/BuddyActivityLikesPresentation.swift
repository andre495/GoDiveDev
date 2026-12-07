import Foundation

/// Copy and ordering for the likes preview on the activity comments sheet.
enum BuddyActivityLikesPresentation: Sendable {
    /// Custom URL tapped on the “and N others” run. The sheet handles it locally.
    nonisolated static let expandLikesLink = URL(string: "godive-likes://expand")!

    nonisolated static let showLikesAccessibilityHint = "Shows who liked this activity"
    nonisolated static let expandLikesAccessibilityHint = "Shows everyone who liked"
    nonisolated static let collapseLikesAccessibilityHint = "Hides the list of likes"

    /// Name used in the summary when the highlighted liker is the signed-in user.
    nonisolated static let currentUserHighlightedName = "You"

    struct Preview: Equatable, Sendable {
        /// Most recent liker, or “You” when that liker is the signed-in user.
        var highlightedName: String
        /// “and 3 others” / “and 1 other”. Absent when there is a single like.
        var othersPhrase: String?
        /// “liked your dive” / “liked this snorkel”.
        var trailingPhrase: String
        var fullText: String

        var expandsToFullList: Bool { othersPhrase != nil }
    }

    /// Newest like first. Undated likes sort after dated ones; ties break by name, then id.
    nonisolated static func sortedForDisplay(
        _ likes: [GoDiveSharedActivityLikeSync.Like]
    ) -> [GoDiveSharedActivityLikeSync.Like] {
        likes.sorted { lhs, rhs in
            switch (lhs.createdAt, rhs.createdAt) {
            case let (left?, right?) where left != right:
                return left > right
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                let nameOrder = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
                if nameOrder != .orderedSame {
                    return nameOrder == .orderedAscending
                }
                return lhs.id < rhs.id
            }
        }
    }

    /// `nil` when nobody has liked the activity.
    nonisolated static func preview(
        likes: [GoDiveSharedActivityLikeSync.Like],
        activityKind: FriendSharedActivityKind,
        viewerIsOwner: Bool,
        currentUserUID: String?
    ) -> Preview? {
        let ordered = sortedForDisplay(likes)
        guard let first = ordered.first else { return nil }
        let highlightedName = highlightedName(for: first, currentUserUID: currentUserUID)
        let othersPhrase = othersPhrase(othersCount: ordered.count - 1)
        let trailingPhrase = likedActivityPhrase(
            activityKind: activityKind,
            viewerIsOwner: viewerIsOwner
        )
        let fullText: String
        if let othersPhrase {
            fullText = "\(highlightedName) \(othersPhrase) \(trailingPhrase)"
        } else {
            fullText = "\(highlightedName) \(trailingPhrase)"
        }
        return Preview(
            highlightedName: highlightedName,
            othersPhrase: othersPhrase,
            trailingPhrase: trailingPhrase,
            fullText: fullText
        )
    }

    nonisolated static func othersPhrase(othersCount: Int) -> String? {
        switch othersCount {
        case ..<1:
            return nil
        case 1:
            return "and 1 other"
        default:
            return "and \(othersCount) others"
        }
    }

    nonisolated static func likedActivityPhrase(
        activityKind: FriendSharedActivityKind,
        viewerIsOwner: Bool
    ) -> String {
        let kind = activityKind == .snorkel ? "snorkel" : "dive"
        let possessive = viewerIsOwner ? "your" : "this"
        return "liked \(possessive) \(kind)"
    }

    nonisolated static func highlightedName(
        for like: GoDiveSharedActivityLikeSync.Like,
        currentUserUID: String?
    ) -> String {
        let uid = currentUserUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !uid.isEmpty, uid == like.id {
            return currentUserHighlightedName
        }
        return like.displayName
    }
}

/// Which part of the like control opens the comments sheet.
enum BuddyActivityLikeControlPresentation: Sendable {
    /// Owner tallies cannot toggle a like, so the glyph opens the sheet.
    nonisolated static func glyphOpensLikesSheet(
        canToggleLike: Bool,
        canOpenLikes: Bool
    ) -> Bool {
        !canToggleLike && canOpenLikes
    }

    /// Friends keep the glyph as like/unlike; the visible tally opens the sheet.
    nonisolated static func countOpensLikesSheet(
        canToggleLike: Bool,
        canOpenLikes: Bool,
        showsCount: Bool
    ) -> Bool {
        canToggleLike && canOpenLikes && showsCount
    }
}
