import Foundation
import os
import UserNotifications

/// Local notification when friend-share media kept a thumbnail and never stored the full clip.
enum GoDiveSharedMediaUploadFailureNotificationPresentation: Sendable {
    nonisolated static let userInfoTypeKey = "type"
    nonisolated static let userInfoTypeValue = "sharedMediaUploadFailed"
    nonisolated static let userInfoActivityIDKey = "activityID"
    nonisolated static let retryNotification = Notification.Name("goDiveSharedMediaUploadRetry")
    nonisolated static let fallbackActivityLabel = "Activity"

    nonisolated static func notificationTitle() -> String {
        "Media upload"
    }

    /// e.g. **"Your media on Activity 188 did not upload. Tap to retry"**
    nonisolated static func notificationBody(activityLabel: String) -> String {
        let label = normalizedActivityLabel(activityLabel)
        return "Your media on \(label) did not upload. Tap to retry"
    }

    nonisolated static func activityLabel(diveNumber: Int?, siteName: String?) -> String {
        if let diveNumber, diveNumber > 0 {
            return "Activity \(diveNumber)"
        }
        let site = siteName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !site.isEmpty {
            return "Activity \(site)"
        }
        return fallbackActivityLabel
    }

    nonisolated static func normalizedActivityLabel(_ activityLabel: String) -> String {
        let trimmed = activityLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallbackActivityLabel : trimmed
    }

    nonisolated static func notificationIdentifier(activityID: UUID) -> String {
        "shared-media-upload-failed-\(activityID.uuidString)"
    }

    nonisolated static func activityID(fromUserInfo userInfo: [AnyHashable: Any]) -> UUID? {
        guard (userInfo[userInfoTypeKey] as? String) == userInfoTypeValue else { return nil }
        guard let raw = userInfo[userInfoActivityIDKey] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return UUID(uuidString: trimmed)
    }
}

/// One posted banner per activity until the upload succeeds or the user taps retry.
enum GoDiveSharedMediaUploadFailureNoticeStore: Sendable {
    nonisolated private static let keyPrefix = "goDiveSharedMediaUploadFailureNotified.v1."

    nonisolated static func hasNotified(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        notifiedIDs(ownerUID: ownerUID, userDefaults: userDefaults).contains(activityID.uuidString)
    }

    nonisolated static func markNotified(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard
    ) {
        var ids = notifiedIDs(ownerUID: ownerUID, userDefaults: userDefaults)
        ids.insert(activityID.uuidString)
        userDefaults.set(Array(ids), forKey: storageKey(ownerUID: ownerUID))
    }

    nonisolated static func clear(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard
    ) {
        var ids = notifiedIDs(ownerUID: ownerUID, userDefaults: userDefaults)
        ids.remove(activityID.uuidString)
        if ids.isEmpty {
            userDefaults.removeObject(forKey: storageKey(ownerUID: ownerUID))
        } else {
            userDefaults.set(Array(ids), forKey: storageKey(ownerUID: ownerUID))
        }
    }

    nonisolated private static func notifiedIDs(
        ownerUID: String,
        userDefaults: UserDefaults
    ) -> Set<String> {
        Set(userDefaults.stringArray(forKey: storageKey(ownerUID: ownerUID)) ?? [])
    }

    nonisolated private static func storageKey(ownerUID: String) -> String {
        keyPrefix + ownerUID
    }
}

enum GoDiveSharedMediaUploadFailureNotifier: Sendable {
    private static let log = Logger(
        subsystem: "PrimoSoftware.GoDiveMVP",
        category: "FriendShareMediaUpload"
    )

    /// Posts once per stuck activity. Later launches skip while the notice is still recorded.
    @MainActor
    static func notifyIfNeeded(
        ownerUID: String,
        activityID: UUID,
        activityLabel: String,
        userDefaults: UserDefaults = .standard
    ) async {
        guard !GoDiveSharedMediaUploadFailureNoticeStore.hasNotified(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        ) else { return }
        await notify(
            ownerUID: ownerUID,
            activityID: activityID,
            activityLabel: activityLabel,
            userDefaults: userDefaults
        )
    }

    @MainActor
    static func notify(
        ownerUID: String,
        activityID: UUID,
        activityLabel: String,
        userDefaults: UserDefaults = .standard
    ) async {
        guard !GoDiveUITestConfiguration.isActive else { return }
        let granted = await GoDiveLocalNotificationAuthorization.ensureAuthorized()
        guard granted else {
            log.notice("Shared media upload notice skipped — notification authorization not granted")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = GoDiveSharedMediaUploadFailureNotificationPresentation.notificationTitle()
        content.body = GoDiveSharedMediaUploadFailureNotificationPresentation.notificationBody(
            activityLabel: activityLabel
        )
        content.sound = .default
        content.userInfo = [
            GoDiveSharedMediaUploadFailureNotificationPresentation.userInfoTypeKey:
                GoDiveSharedMediaUploadFailureNotificationPresentation.userInfoTypeValue,
            GoDiveSharedMediaUploadFailureNotificationPresentation.userInfoActivityIDKey:
                activityID.uuidString,
        ]
        let request = UNNotificationRequest(
            identifier: GoDiveSharedMediaUploadFailureNotificationPresentation.notificationIdentifier(
                activityID: activityID
            ),
            content: content,
            trigger: nil
        )
        let center = UNUserNotificationCenter.current()
        let identifier = request.identifier
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        do {
            try await center.add(request)
            GoDiveSharedMediaUploadFailureNoticeStore.markNotified(
                ownerUID: ownerUID,
                activityID: activityID,
                userDefaults: userDefaults
            )
        } catch {
            log.error("Shared media upload notice failed: \(String(describing: error), privacy: .private)")
        }
    }

    @MainActor
    static func clear(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard
    ) async {
        GoDiveSharedMediaUploadFailureNoticeStore.clear(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        )
        guard !GoDiveUITestConfiguration.isActive else { return }
        let identifier = GoDiveSharedMediaUploadFailureNotificationPresentation.notificationIdentifier(
            activityID: activityID
        )
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}

/// Holds a tapped upload-failure notice until the signed-in shell can retry that activity.
@MainActor
final class GoDiveSharedMediaUploadRetryStore {
    static let shared = GoDiveSharedMediaUploadRetryStore()

    private(set) var pendingActivityID: UUID?

    private init() {}

    func setPending(activityID: UUID) {
        pendingActivityID = activityID
    }

    func consumePendingActivityID() -> UUID? {
        let id = pendingActivityID
        pendingActivityID = nil
        return id
    }
}
