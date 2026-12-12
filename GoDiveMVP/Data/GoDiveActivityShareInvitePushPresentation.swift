import Foundation

/// FCM payload + navigation for a “did not record” activity share.
/// Server counterpart: `notifyActivityShareInvite` in `catalog-cdn/functions/index.js`.
enum GoDiveActivityShareInvitePushPresentation: Sendable {
    nonisolated static let notificationType = "activity_share_invite"
    nonisolated static let pushTitle = "Shared with you"

    struct Target: Equatable, Sendable, Hashable {
        var inviteID: String
        var sharerUID: String
        var sourceActivityID: String
    }

    nonisolated static func target(fromUserInfo userInfo: [AnyHashable: Any]) -> Target? {
        let type = (userInfo["type"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard type == notificationType else { return nil }
        guard let inviteID = trimmed(userInfo["inviteId"] as? String),
              let sharerUID = trimmed(userInfo["sharerUid"] as? String),
              let sourceActivityID = trimmed(userInfo["sourceActivityId"] as? String)
        else { return nil }
        return Target(
            inviteID: inviteID,
            sharerUID: sharerUID,
            sourceActivityID: sourceActivityID
        )
    }

    /// Lock-screen body. Display name and activity kind only — no site, notes, or GPS.
    nonisolated static func notificationBody(
        displayName: String,
        kind: FriendSharedActivityKind
    ) -> String {
        ActivityShareInviteMapping.notificationMessage(displayName: displayName, kind: kind)
    }

    nonisolated static let openNotification = Notification.Name(
        "GoDiveOpenActivityShareInviteNotification"
    )

    nonisolated private static func trimmed(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

@MainActor
final class GoDiveActivityShareInvitePushNavigationStore {
    static let shared = GoDiveActivityShareInvitePushNavigationStore()

    private(set) var pending: GoDiveActivityShareInvitePushPresentation.Target?

    func setPending(_ target: GoDiveActivityShareInvitePushPresentation.Target) {
        pending = target
    }

    func consumePending() -> GoDiveActivityShareInvitePushPresentation.Target? {
        let value = pending
        pending = nil
        return value
    }

    func clear() {
        pending = nil
    }
}

/// Which pending “did not record” invite belongs on this friend’s activity page.
enum ActivityShareInviteBannerPresentation: Sendable {
    nonisolated static func pendingInvite(
        among invites: [ActivityShareInviteMapping.InviteSnapshot],
        friendUID: String?,
        activityID: String
    ) -> ActivityShareInviteMapping.InviteSnapshot? {
        let friend = trimmed(friendUID)
        let activity = trimmed(activityID)
        guard let friend, let activity else { return nil }
        return invites.first { invite in
            invite.status == .pending
                && invite.sharerUID == friend
                && activityIDsMatch(invite.payload.sourceActivityID, activity)
        }
    }

    nonisolated static func activityIDsMatch(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        guard let left = UUID(uuidString: lhs), let right = UUID(uuidString: rhs) else {
            return false
        }
        return left == right
    }

    nonisolated private static func trimmed(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Where Accept lands after the local copy exists.
enum ActivityShareInviteAcceptedNavigation: Sendable {
    nonisolated static func logbookRoute(
        activityID: UUID,
        kind: FriendSharedActivityKind
    ) -> LogbookRoute {
        kind == .snorkel ? .snorkelDetail(activityID) : .diveDetail(activityID)
    }

    /// Replaces the friend’s activity when it is the top of the stack, then opens the local copy.
    nonisolated static func logbookPath(
        current: [LogbookRoute],
        activityID: UUID,
        kind: FriendSharedActivityKind
    ) -> [LogbookRoute] {
        replacingLastBuddyActivity(
            in: current,
            with: logbookRoute(activityID: activityID, kind: kind),
            isBuddyActivity: { route in
                if case .buddySharedDive = route { return true }
                return false
            }
        )
    }

    nonisolated static func homeRoute(
        activityID: UUID,
        kind: FriendSharedActivityKind
    ) -> HomeRoute {
        .ownedSharedActivity(activityID: activityID, activityKind: kind)
    }

    nonisolated static func homePath(
        current: [HomeRoute],
        activityID: UUID,
        kind: FriendSharedActivityKind
    ) -> [HomeRoute] {
        replacingLastBuddyActivity(
            in: current,
            with: homeRoute(activityID: activityID, kind: kind),
            isBuddyActivity: { route in
                if case .buddySharedActivity = route { return true }
                return false
            }
        )
    }

    nonisolated static func tripTarget(
        activityID: UUID,
        kind: FriendSharedActivityKind
    ) -> TripDetailNavigationTarget {
        kind == .snorkel ? .linkedSnorkel(activityID) : .linkedDive(activityID)
    }

    nonisolated private static func replacingLastBuddyActivity<Route>(
        in current: [Route],
        with route: Route,
        isBuddyActivity: (Route) -> Bool
    ) -> [Route] {
        var updated = current
        if let last = updated.last, isBuddyActivity(last) {
            updated.removeLast()
        }
        updated.append(route)
        return updated
    }
}

/// Used when the activity page has no local navigation callback (for example Buddies list).
@MainActor
final class ActivityShareInviteAcceptedNavigationStore {
    static let shared = ActivityShareInviteAcceptedNavigationStore()

    struct Target: Equatable, Sendable {
        var activityID: UUID
        var kind: FriendSharedActivityKind
    }

    private(set) var pending: Target?

    nonisolated static let openNotification = Notification.Name(
        "GoDiveOpenAcceptedActivityShareNotification"
    )

    func setPending(_ target: Target) {
        pending = target
    }

    func consumePending() -> Target? {
        let value = pending
        pending = nil
        return value
    }
}
