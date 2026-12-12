import Foundation
import os
import UserNotifications
#if canImport(FirebaseAuth)
import FirebaseAuth
#endif
#if canImport(FirebaseFirestore)
import FirebaseFirestore
#endif
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Registers FCM; stores tokens at `users/{uid}/private/fcm_{deviceId}` for server push.
enum GoDiveFirebaseCloudMessaging: Sendable {
    nonisolated private static let log = Logger(
        subsystem: "PrimoSoftware.GoDiveMVP",
        category: "FirebaseCloudMessaging"
    )

    nonisolated static let pushDeviceDocumentIDPrefix = "fcm_"
    nonisolated static let pushDeviceDocumentFieldToken = "fcmToken"
    nonisolated static let pushDeviceDocumentFieldUpdatedAt = "updatedAt"
    nonisolated static let pushDeviceDocumentFieldPlatform = "platform"

    /// UserDefaults key for persisting the FCM token across launches.
    nonisolated private static let pendingTokenDefaultsKey = "godive.fcm.pendingToken"

    /// Posts when user taps a friend-invite-accepted notification — open Friends list.
    nonisolated static let openFriendsListNotification = Notification.Name(
        "GoDive.openFriendsListFromPush"
    )

    /// Posts when user taps a buddy-activity-shared notification — open Buddy Feed → activity.
    nonisolated static let openBuddySharedActivityNotification = Notification.Name(
        "GoDive.openBuddySharedActivityFromPush"
    )

    /// Posts when user taps a buddy-liked-your-activity notification — open owned dive/snorkel.
    nonisolated static let openOwnedActivityFromLikeNotification = Notification.Name(
        "GoDive.openOwnedActivityFromLikePush"
    )

    /// Posts when user taps a “mentioned you in a comment” notification.
    nonisolated static let openActivityFromMentionNotification = Notification.Name(
        "GoDive.openActivityFromMentionPush"
    )

    @MainActor
    static func configureAtLaunch(application: UIApplication) {
        #if canImport(FirebaseMessaging)
        GoDiveFirebaseBootstrap.configureIfNeeded()
        UNUserNotificationCenter.current().delegate = GoDivePushNotificationCenterDelegate.shared
        // Only wire Messaging delegate if Firebase configured — avoids crash when plist is missing.
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        #if DEBUG
        // In emulator mode, disable FCM auto-init and token work to prevent real project connections.
        if GoDiveFirebaseBootstrap.isEmulatorEnabled {
            Messaging.messaging().isAutoInitEnabled = false
            log.notice("FCM disabled (emulator mode)")
            return
        }
        #endif
        Messaging.messaging().delegate = GoDiveFirebaseMessagingDelegate.shared
        // Defer APNs registration until after the launch overlay so it does not contend with store open.
        #endif
    }

    /// Registers for remote notifications after the first interactive frame (or when push auth is granted).
    @MainActor
    static func registerForRemoteNotificationsIfNeeded() {
        #if canImport(FirebaseMessaging)
        #if DEBUG
        // In emulator mode, skip APNs registration to prevent real project connections.
        if GoDiveFirebaseBootstrap.isEmulatorEnabled { return }
        #endif
        // Resolve `UIApplication.shared` inside `@MainActor` (not as a default arg — defaults are caller-isolated).
        UIApplication.shared.registerForRemoteNotifications()
        #endif
    }

    @MainActor
    static func setAPNSToken(_ deviceToken: Data) {
        #if canImport(FirebaseMessaging)
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        #if DEBUG
        // In emulator mode, skip APNs token forwarding to prevent real project connections.
        if GoDiveFirebaseBootstrap.isEmulatorEnabled { return }
        #endif
        Messaging.messaging().apnsToken = deviceToken
        #endif
    }

    @MainActor
    static func registerForFriendInvitePushesIfNeeded() async {
        #if canImport(FirebaseMessaging) && canImport(FirebaseAuth) && canImport(FirebaseFirestore)
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        #if DEBUG
        // In emulator mode, skip FCM registration to prevent real project connections.
        if GoDiveFirebaseBootstrap.isEmulatorEnabled { return }
        #endif
        guard Auth.auth().currentUser != nil else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            let granted = await requestAuthorization(center: center)
            guard granted else { return }
        case .authorized, .provisional, .ephemeral:
            break
        case .denied:
            return
        @unknown default:
            return
        }

        registerForRemoteNotificationsIfNeeded()
        await uploadCurrentFCMTokenIfAvailable()
        #endif
    }

    /// Persists any pending FCM token that arrived before sign-in.
    /// Token arrives via `MessagingDelegate` callback; this method is called after
    /// sign-in to persist a token that was cached while signed out.
    @MainActor
    static func uploadCurrentFCMTokenIfAvailable() async {
        #if canImport(FirebaseMessaging) && canImport(FirebaseAuth) && canImport(FirebaseFirestore)
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        #if DEBUG
        // In emulator mode, skip FCM token upload to prevent real project connections.
        if GoDiveFirebaseBootstrap.isEmulatorEnabled { return }
        #endif

        // Persist any token that arrived before sign-in (from delegate or previous launch).
        if let cached = loadPendingToken(), !cached.isEmpty {
            await persistFCMToken(cached)
        }
        #endif
    }

    /// Called by the delegate when a token arrives. Persists immediately if signed in,
    /// otherwise caches to UserDefaults for later persistence after sign-in.
    @MainActor
    static func handleDelegateToken(_ token: String) async {
        #if canImport(FirebaseAuth) && canImport(FirebaseFirestore)
        #if DEBUG
        // In emulator mode, skip FCM token persistence to prevent real project connections.
        if GoDiveFirebaseBootstrap.isEmulatorEnabled { return }
        #endif
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        savePendingToken(trimmed)

        guard Auth.auth().currentUser?.uid != nil else {
            log.notice("FCM token cached (user not signed in)")
            return
        }
        await persistFCMToken(trimmed)
        #endif
    }

    /// Loads the pending FCM token from UserDefaults.
    @MainActor
    private static func loadPendingToken(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: pendingTokenDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Saves the pending FCM token to UserDefaults for persistence across launches.
    @MainActor
    private static func savePendingToken(_ token: String, defaults: UserDefaults = .standard) {
        defaults.set(token, forKey: pendingTokenDefaultsKey)
    }

    /// Clears the pending FCM token from UserDefaults (called after successful persist or sign-out).
    @MainActor
    private static func clearPendingToken(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: pendingTokenDefaultsKey)
    }

    @MainActor
    static func persistFCMToken(_ token: String) async {
        #if canImport(FirebaseAuth) && canImport(FirebaseFirestore)
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty else { return }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let deviceID = installationDeviceID(), !deviceID.isEmpty else { return }

        let ref = Firestore.firestore()
            .collection("users")
            .document(uid)
            .collection("private")
            .document(pushDeviceDocumentID(installationID: deviceID))

        do {
            try await ref.setData(
                [
                    pushDeviceDocumentFieldToken: trimmed,
                    pushDeviceDocumentFieldUpdatedAt: FieldValue.serverTimestamp(),
                    pushDeviceDocumentFieldPlatform: "ios",
                ],
                merge: true
            )
            clearPendingToken()
            log.notice("FCM token stored for push")
        } catch {
            log.error("FCM token store failed: \(String(describing: error), privacy: .private)")
        }
        #endif
    }

    @MainActor
    static func removeStoredTokenOnSignOut() async {
        #if canImport(FirebaseAuth) && canImport(FirebaseFirestore)
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty else { return }
        guard let deviceID = installationDeviceID() else { return }
        let ref = Firestore.firestore()
            .collection("users")
            .document(uid)
            .collection("private")
            .document(pushDeviceDocumentID(installationID: deviceID))
        try? await ref.delete()
        #endif
    }

    nonisolated static func pushDeviceDocumentID(installationID: String) -> String {
        let trimmed = installationID.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(pushDeviceDocumentIDPrefix)\(trimmed)"
    }

    nonisolated static func isPushDeviceDocumentID(_ documentID: String) -> Bool {
        documentID.hasPrefix(pushDeviceDocumentIDPrefix)
    }

    @MainActor
    private static func requestAuthorization(center: UNUserNotificationCenter) async -> Bool {
        await withCheckedContinuation { continuation in
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    @MainActor
    private static func installationDeviceID() -> String? {
        #if canImport(UIKit)
        UIDevice.current.identifierForVendor?.uuidString
        #else
        nil
        #endif
    }

    @MainActor
    static func handleNotificationResponse(userInfo: [AnyHashable: Any]) {
        if let activityID = GoDiveSharedMediaUploadFailureNotificationPresentation.activityID(
            fromUserInfo: userInfo
        ) {
            GoDiveSharedMediaUploadRetryStore.shared.setPending(activityID: activityID)
            NotificationCenter.default.post(
                name: GoDiveSharedMediaUploadFailureNotificationPresentation.openActivitySettingsNotification,
                object: nil
            )
            return
        }
        if let equipmentID = EquipmentServiceReminderSchedule.equipmentID(fromUserInfo: userInfo) {
            EquipmentServiceReminderNavigationStore.shared.setPending(equipmentID: equipmentID)
            NotificationCenter.default.post(
                name: EquipmentServiceReminderSchedule.openEquipmentDetailNotification,
                object: nil
            )
            return
        }
        if let tripID = DiveTripReminderSchedule.tripID(fromUserInfo: userInfo) {
            DiveTripReminderNavigationStore.shared.setPending(tripID: tripID)
            NotificationCenter.default.post(
                name: DiveTripReminderSchedule.openTripDetailNotification,
                object: nil
            )
            return
        }
        if let target = GoDiveBuddyActivityPushPresentation.target(fromUserInfo: userInfo) {
            GoDiveBuddyActivityPushNavigationStore.shared.setPending(target)
            NotificationCenter.default.post(name: openBuddySharedActivityNotification, object: nil)
            return
        }
        if let likedTarget = GoDiveBuddyActivityLikedPushPresentation.target(fromUserInfo: userInfo) {
            // Likes must not inherit a stale comment deep-link (sheet would open incorrectly).
            GoDiveOwnedActivityCommentsDeepLinkStore.shared.clear()
            GoDiveBuddyActivityLikedPushNavigationStore.shared.setPending(likedTarget)
            NotificationCenter.default.post(name: openOwnedActivityFromLikeNotification, object: nil)
            return
        }
        if let commentedTarget = GoDiveBuddyActivityCommentedPushPresentation.target(fromUserInfo: userInfo) {
            if GoDiveOwnedActivityCommentsDeepLinkPresentation.opensCommentsFromCommentPush {
                GoDiveOwnedActivityCommentsDeepLinkStore.shared.setPending(
                    activityID: commentedTarget.activityID
                )
            } else {
                GoDiveOwnedActivityCommentsDeepLinkStore.shared.clear()
            }
            GoDiveBuddyActivityLikedPushNavigationStore.shared.setPending(
                GoDiveBuddyActivityCommentedPushPresentation.likedPushCompatibleTarget(for: commentedTarget)
            )
            NotificationCenter.default.post(name: openOwnedActivityFromLikeNotification, object: nil)
            return
        }
        if let mentionedTarget = GoDiveBuddyActivityMentionedPushPresentation.target(fromUserInfo: userInfo) {
            GoDiveBuddyActivityMentionedPushNavigationStore.shared.setPending(mentionedTarget)
            NotificationCenter.default.post(name: openActivityFromMentionNotification, object: nil)
            return
        }
        if let activityShareTarget = GoDiveActivityShareInvitePushPresentation.target(
            fromUserInfo: userInfo
        ) {
            GoDiveActivityShareInvitePushNavigationStore.shared.setPending(activityShareTarget)
            NotificationCenter.default.post(
                name: GoDiveActivityShareInvitePushPresentation.openNotification,
                object: nil
            )
            return
        }
        if let tripShareTarget = GoDiveTripSharePushPresentation.target(fromUserInfo: userInfo) {
            GoDiveTripSharePushNavigationStore.shared.setPending(tripShareTarget)
            NotificationCenter.default.post(
                name: GoDiveTripSharePushPresentation.openTripShareInviteNotification,
                object: nil
            )
            return
        }
        if let acceptedTarget = GoDiveTripShareInviteAcceptedPushPresentation.target(
            fromUserInfo: userInfo
        ) {
            GoDiveTripShareInviteAcceptedPushNavigationStore.shared.setPending(acceptedTarget)
            NotificationCenter.default.post(
                name: GoDiveTripShareInviteAcceptedPushPresentation.openTripShareAcceptedNotification,
                object: nil
            )
            return
        }
        guard let type = userInfo["type"] as? String,
              type == GoDiveFriendInvitePushPresentation.notificationType
        else { return }
        NotificationCenter.default.post(name: openFriendsListNotification, object: nil)
    }
}

#if canImport(FirebaseMessaging)
@MainActor
final class GoDiveFirebaseMessagingDelegate: NSObject, MessagingDelegate {
    static let shared = GoDiveFirebaseMessagingDelegate()

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken, !fcmToken.isEmpty else { return }
        Task { @MainActor in
            await GoDiveFirebaseCloudMessaging.handleDelegateToken(fcmToken)
        }
    }
}
#endif

#if canImport(UIKit)
@MainActor
final class GoDivePushNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = GoDivePushNotificationCenterDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        GoDiveFirebaseCloudMessaging.handleNotificationResponse(
            userInfo: response.notification.request.content.userInfo
        )
    }
}
#endif
