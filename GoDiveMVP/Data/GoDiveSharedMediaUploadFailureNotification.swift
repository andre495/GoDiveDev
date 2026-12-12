import Foundation
import os
import UserNotifications

/// Local notification when friend-share media kept a thumbnail and never stored the full clip.
enum GoDiveSharedMediaUploadFailureNotificationPresentation: Sendable {
    nonisolated static let userInfoTypeKey = "type"
    nonisolated static let userInfoTypeValue = "sharedMediaUploadFailed"
    nonisolated static let userInfoActivityIDKey = "activityID"
    nonisolated static let openActivitySettingsNotification = Notification.Name(
        "goDiveSharedMediaUploadOpenActivitySettings"
    )
    nonisolated static let fallbackActivityLabel = "Activity"
    /// Lets the activity push finish before Activity Settings is presented.
    nonisolated static let activitySettingsPresentDelay: Duration = .milliseconds(400)

    nonisolated static func notificationTitle() -> String {
        "Media upload"
    }

    /// e.g. **"Your media on Tori's Reef, Dec 10, 2026 did not upload. Tap to view status"**
    nonisolated static func notificationBody(activityLabel: String) -> String {
        let label = normalizedActivityLabel(activityLabel)
        return "Your media on \(label) did not upload. Tap to view status"
    }

    /// Activity title shown in the notice: **"Site, Date"** (abbreviated dive-local date).
    nonisolated static func activityLabel(
        siteName: String?,
        startTime: Date,
        timeZoneOffsetSeconds: Int?
    ) -> String {
        let trimmedSite = siteName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let site = trimmedSite.isEmpty ? fallbackActivityLabel : trimmedSite
        let date = DiveActivityTimePresentation.formatDateOnly(
            startTime,
            timeZoneOffsetSeconds: timeZoneOffsetSeconds
        )
        return "\(site), \(date)"
    }

    nonisolated static func logbookRoute(
        activityID: UUID,
        kind: FriendSharedActivityKind
    ) -> LogbookRoute {
        switch kind {
        case .scubaDive:
            return .diveDetail(activityID)
        case .snorkel:
            return .snorkelDetail(activityID)
        }
    }

    nonisolated static func activityKind(isScubaDive: Bool, isSnorkel: Bool) -> FriendSharedActivityKind? {
        if isScubaDive { return .scubaDive }
        if isSnorkel { return .snorkel }
        return nil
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

/// One posted banner per activity until the upload succeeds or the user opens it.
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
        userDefaults: UserDefaults = .standard,
        includeInHomeBell: Bool = false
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
            userDefaults: userDefaults,
            includeInHomeBell: includeInHomeBell
        )
    }

    @MainActor
    static func notify(
        ownerUID: String,
        activityID: UUID,
        activityLabel: String,
        userDefaults: UserDefaults = .standard,
        includeInHomeBell: Bool = false
    ) async {
        if includeInHomeBell, !GoDiveUITestConfiguration.isActive {
            GoDiveSharedMediaUploadFailureBellStore.record(
                ownerUID: ownerUID,
                activityID: activityID,
                activityLabel: activityLabel,
                userDefaults: userDefaults
            )
        }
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
        clearImmediately(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        )
    }

    @MainActor
    static func clearImmediately(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard
    ) {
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
        GoDiveSharedMediaUploadFailureBellStore.clear(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        )
    }
}

/// Home bell rows for upload failures that happen after this store exists.
/// Launch recovery of shares that were already stuck does not write here.
struct GoDiveSharedMediaUploadFailureBellRecord: Codable, Equatable, Sendable {
    var activityID: UUID
    var activityLabel: String
    var failedAt: Date
}

enum GoDiveSharedMediaUploadFailureBellStore: Sendable {
    nonisolated static let didChangeNotification = Notification.Name(
        "goDiveSharedMediaUploadFailureBellDidChange"
    )
    nonisolated private static let keyPrefix = "goDiveSharedMediaUploadFailureBell.v1."

    nonisolated static func records(
        ownerUID: String,
        userDefaults: UserDefaults = .standard
    ) -> [GoDiveSharedMediaUploadFailureBellRecord] {
        guard let data = userDefaults.data(forKey: storageKey(ownerUID: ownerUID)) else { return [] }
        return (try? decoder.decode([GoDiveSharedMediaUploadFailureBellRecord].self, from: data)) ?? []
    }

    /// Inserts or replaces the row for this activity and stamps `failedAt` to now.
    nonisolated static func record(
        ownerUID: String,
        activityID: UUID,
        activityLabel: String,
        failedAt: Date = Date(),
        userDefaults: UserDefaults = .standard
    ) {
        let label = GoDiveSharedMediaUploadFailureNotificationPresentation.normalizedActivityLabel(
            activityLabel
        )
        var rows = records(ownerUID: ownerUID, userDefaults: userDefaults)
        rows.removeAll { $0.activityID == activityID }
        rows.append(
            GoDiveSharedMediaUploadFailureBellRecord(
                activityID: activityID,
                activityLabel: label,
                failedAt: failedAt
            )
        )
        save(rows, ownerUID: ownerUID, userDefaults: userDefaults)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    nonisolated static func clear(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard
    ) {
        var rows = records(ownerUID: ownerUID, userDefaults: userDefaults)
        let before = rows.count
        rows.removeAll { $0.activityID == activityID }
        guard rows.count != before else { return }
        save(rows, ownerUID: ownerUID, userDefaults: userDefaults)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    nonisolated private static func save(
        _ rows: [GoDiveSharedMediaUploadFailureBellRecord],
        ownerUID: String,
        userDefaults: UserDefaults
    ) {
        let key = storageKey(ownerUID: ownerUID)
        if rows.isEmpty {
            userDefaults.removeObject(forKey: key)
            return
        }
        guard let data = try? encoder.encode(rows) else { return }
        userDefaults.set(data, forKey: key)
    }

    nonisolated private static func storageKey(ownerUID: String) -> String {
        keyPrefix + ownerUID
    }

    nonisolated private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    nonisolated private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}

/// One-shot flag: present Activity Settings after the owned activity detail appears.
@MainActor
final class GoDiveActivitySettingsDeepLinkStore {
    static let shared = GoDiveActivitySettingsDeepLinkStore()

    private var pendingActivityID: UUID?

    private init() {}

    func setPending(activityID: UUID) {
        pendingActivityID = activityID
    }

    func isPending(activityID: UUID) -> Bool {
        pendingActivityID == activityID
    }

    /// Returns `true` once when `activityID` matches the pending settings deep link.
    func consume(activityID: UUID) -> Bool {
        guard pendingActivityID == activityID else { return false }
        pendingActivityID = nil
        return true
    }
}

/// Holds a tapped upload-failure notice until the signed-in shell can open that activity.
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
