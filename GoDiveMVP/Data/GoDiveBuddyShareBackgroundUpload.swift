import BackgroundTasks
import FirebaseAuth
import Foundation
import os
import SwiftData

#if canImport(UIKit)
import UIKit
#endif

/// Keeps buddy-share Firebase uploads alive in the background and resumes after app kill.
///
/// - **`BGContinuedProcessingTask`** — a share or Retry the person just started keeps running after they leave, with system progress.
/// - **`UIApplication` background task** — covers the short gap until that task starts, and silent resumes.
/// - **`BGProcessingTask`** — opportunistic wake to drain pending projection upserts + content tiers.
/// - **Launch / foreground resume** — replays disk-backed pending work from **`GoDiveBuddySharePendingWorkStore`**
///   and incomplete rows in **`GoDiveSharedMediaPublishState`**.
enum GoDiveBuddyShareBackgroundUpload: Sendable {
    nonisolated static let processingTaskIdentifier = "PrimoSoftware.GoDiveMVP.buddy-share-upload"
    nonisolated static let processingEarliestInterval: TimeInterval = 5 * 60
    nonisolated static let processingWorkNanoseconds: UInt64 = 120_000_000_000

    private nonisolated static let log = Logger(
        subsystem: "PrimoSoftware.GoDiveMVP",
        category: "BuddyShareBackgroundUpload"
    )

    @MainActor
    private static var backgroundTaskToken: DiveFileImportBackgroundTask.Token?
    @MainActor
    private static var backgroundExecutionDepth = 0

    /// Register BG handler — call from app delegate before finish launching.
    @MainActor
    static func registerTasksIfNeeded() {
        guard !GoDiveUITestConfiguration.isActive else { return }
        GoDiveBuddyShareContinuedUpload.registerHandler()
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: processingTaskIdentifier,
            using: nil
        ) { task in
            guard let processing = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleProcessing(processing)
        }
    }

  nonisolated static func scheduleProcessingIfNeeded(now: Date = Date()) {
        guard !GoDiveUITestConfiguration.isActive else { return }
        let request = BGProcessingTaskRequest(identifier: processingTaskIdentifier)
        request.earliestBeginDate = now.addingTimeInterval(processingEarliestInterval)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            log.error("Buddy share BGProcessing submit failed: \(String(describing: error), privacy: .public)")
        }
    }

    @MainActor
    static func beginBackgroundExecution() {
        backgroundExecutionDepth += 1
        guard backgroundTaskToken == nil else { return }
        let token = DiveFileImportBackgroundTask.Token()
        token.begin()
        backgroundTaskToken = token
        scheduleProcessingIfNeeded()
    }

    @MainActor
    static func endBackgroundExecutionIfIdle(
        queueHasPendingUpload: Bool,
        publishStateHasPendingContent: Bool,
        diskHasPendingUpsert: Bool
    ) {
        backgroundExecutionDepth = max(0, backgroundExecutionDepth - 1)
        guard backgroundExecutionDepth == 0 else { return }
        guard !queueHasPendingUpload,
              !publishStateHasPendingContent,
              !diskHasPendingUpsert
        else {
            scheduleProcessingIfNeeded()
            return
        }
        backgroundTaskToken?.end()
        backgroundTaskToken = nil
    }

    /// Drain pending buddy-share uploads after launch, foreground, Wi‑Fi reconnect, or BG processing.
    @MainActor
    static func resumePendingWork(
        ownerProfileID: UUID,
        modelContext: ModelContext,
        userDefaults: UserDefaults = .standard
    ) async {
        guard AppUserSettings.shareDivesWithFriends(userDefaults: userDefaults) else { return }
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let ownerUID = Auth.auth().currentUser?.uid, !ownerUID.isEmpty else { return }

        beginBackgroundExecution()

        if GoDiveBuddySharePendingWorkStore.isFullRepublishPending(ownerProfileID: ownerProfileID) {
            await GoDiveSharedDiveProjectionSync.republishAllOwnedDives(
                ownerProfileID: ownerProfileID,
                modelContext: modelContext,
                userDefaults: userDefaults,
                caller: "resumePendingWork"
            )
            GoDiveBuddySharePendingWorkStore.clearFullRepublishPending(ownerProfileID: ownerProfileID)
        }

        let activityIDs = GoDiveBuddySharePendingWorkStore.pendingUpsertActivityIDs(
            ownerProfileID: ownerProfileID
        )
        let uploadsMedia = GoDiveBuddyShareBackgroundUploadPresentation.resumesContentUploadWithoutUserPrompt()

        if !activityIDs.isEmpty {
            var completedUpserts: Set<UUID> = []

            let dives = (try? modelContext.fetch(FetchDescriptor<DiveActivity>()))?
                .filter { $0.ownerProfileID == ownerProfileID && activityIDs.contains($0.id) } ?? []
            for dive in dives {
                let upserted = await GoDiveSharedDiveProjectionSync.upsertDive(
                    dive,
                    ownerUID: ownerUID,
                    modelContext: modelContext,
                    uploadsMedia: uploadsMedia
                )
                if upserted {
                    if uploadsMedia {
                        await GoDiveSharedMediaUploadQueue.shared.awaitPendingUpload(for: dive.id)
                    }
                    completedUpserts.insert(dive.id)
                }
            }

            let snorkels = (try? modelContext.fetch(FetchDescriptor<SnorkelActivity>()))?
                .filter { $0.ownerProfileID == ownerProfileID && activityIDs.contains($0.id) } ?? []
            for snorkel in snorkels {
                let upserted = await GoDiveSharedDiveProjectionSync.upsertSnorkel(
                    snorkel,
                    ownerUID: ownerUID,
                    modelContext: modelContext,
                    uploadsMedia: uploadsMedia
                )
                if upserted {
                    if uploadsMedia {
                        await GoDiveSharedMediaUploadQueue.shared.awaitPendingUpload(for: snorkel.id)
                    }
                    completedUpserts.insert(snorkel.id)
                }
            }

            GoDiveBuddySharePendingWorkStore.clearPendingUpserts(
                ownerProfileID: ownerProfileID,
                activityIDs: completedUpserts
            )
        }

        var gaveUpActivityIDs: [UUID] = []
        if !uploadsMedia {
            for activityID in GoDiveSharedMediaPublishState.allActivityIDs(ownerUID: ownerUID) {
                var record = GoDiveSharedMediaPublishState.loadActivityRecord(
                    ownerUID: ownerUID,
                    activityID: activityID
                )
                guard GoDiveSharedMediaPublishState.hasIncompleteContentItems(in: record) else { continue }
                let pending = await GoDiveSharedMediaUploadQueue.shared.hasPendingUpload(for: activityID)
                let sessionOwns = GoDiveBuddyShareContinuedUpload.sessionOwns(activityID: activityID)
                guard GoDiveSharedMediaUploadFailurePolicy.shouldRecordFailure(
                    hasPendingUpload: pending,
                    continuedSessionOwnsActivity: sessionOwns
                ) else {
                    if sessionOwns {
                        GoDiveSharedMediaUpload.suppressFailureWhileUploadContinues(
                            ownerUID: ownerUID,
                            activityID: activityID,
                            userDefaults: userDefaults
                        )
                    }
                    continue
                }
                if record.contentUploadGaveUp != true {
                    record.contentUploadGaveUp = true
                    GoDiveSharedMediaPublishState.saveActivityRecord(
                        ownerUID: ownerUID,
                        activityID: activityID,
                        record: record
                    )
                }
                gaveUpActivityIDs.append(activityID)
            }
        }

        await notifyGaveUpSharedMedia(
            ownerUID: ownerUID,
            activityIDs: gaveUpActivityIDs,
            ownerProfileID: ownerProfileID,
            modelContext: modelContext,
            userDefaults: userDefaults
        )

        await refreshBackgroundExecutionIdleState(
            ownerProfileID: ownerProfileID,
            ownerUID: ownerUID
        )
    }

    /// Re-runs friend-share media upload for one activity after a stuck publish.
    @MainActor
    static func retryFailedSharedMediaUpload(
        activityID: UUID,
        ownerProfileID: UUID,
        modelContext: ModelContext,
        userDefaults: UserDefaults = .standard
    ) async {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let ownerUID = Auth.auth().currentUser?.uid, !ownerUID.isEmpty else { return }
        guard GoDiveSharedMediaUpload.allowsContentUpload(userDefaults: userDefaults) else { return }
        await GoDiveSharedMediaUploadFailureNotifier.clear(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        )

        beginBackgroundExecution()

        let dives = (try? modelContext.fetch(FetchDescriptor<DiveActivity>()))?
            .filter { $0.ownerProfileID == ownerProfileID && $0.id == activityID } ?? []
        if let dive = dives.first {
            clearContentUploadGiveUp(ownerUID: ownerUID, activityID: activityID)
            let upserted = await GoDiveSharedDiveProjectionSync.upsertDive(
                dive,
                ownerUID: ownerUID,
                modelContext: modelContext
            )
            if upserted {
                await GoDiveSharedMediaUploadQueue.shared.awaitPendingUpload(for: dive.id)
            }
            await GoDiveSharedMediaUpload.resumeIncompleteContentPhase(
                ownerUID: ownerUID,
                activityID: dive.id,
                userDefaults: userDefaults,
                userInitiated: true
            )
        } else {
            let snorkels = (try? modelContext.fetch(FetchDescriptor<SnorkelActivity>()))?
                .filter { $0.ownerProfileID == ownerProfileID && $0.id == activityID } ?? []
            if let snorkel = snorkels.first {
                clearContentUploadGiveUp(ownerUID: ownerUID, activityID: activityID)
                let upserted = await GoDiveSharedDiveProjectionSync.upsertSnorkel(
                    snorkel,
                    ownerUID: ownerUID,
                    modelContext: modelContext
                )
                if upserted {
                    await GoDiveSharedMediaUploadQueue.shared.awaitPendingUpload(for: snorkel.id)
                }
                await GoDiveSharedMediaUpload.resumeIncompleteContentPhase(
                    ownerUID: ownerUID,
                    activityID: snorkel.id,
                    userDefaults: userDefaults,
                    userInitiated: true
                )
            }
        }

        await refreshBackgroundExecutionIdleState(
            ownerProfileID: ownerProfileID,
            ownerUID: ownerUID
        )
    }

    @MainActor
    private static func clearContentUploadGiveUp(ownerUID: String, activityID: UUID) {
        var record = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        guard record.contentUploadGaveUp == true else { return }
        record.contentUploadGaveUp = false
        GoDiveSharedMediaPublishState.saveActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID,
            record: record
        )
    }

    @MainActor
    private static func notifyGaveUpSharedMedia(
        ownerUID: String,
        activityIDs: [UUID],
        ownerProfileID: UUID,
        modelContext: ModelContext,
        userDefaults: UserDefaults
    ) async {
        guard !activityIDs.isEmpty else { return }
        let dives = (try? modelContext.fetch(FetchDescriptor<DiveActivity>()))?
            .filter { $0.ownerProfileID == ownerProfileID } ?? []
        let snorkels = (try? modelContext.fetch(FetchDescriptor<SnorkelActivity>()))?
            .filter { $0.ownerProfileID == ownerProfileID } ?? []
        let diveByID = Dictionary(uniqueKeysWithValues: dives.map { ($0.id, $0) })
        let snorkelByID = Dictionary(uniqueKeysWithValues: snorkels.map { ($0.id, $0) })

        for activityID in activityIDs {
            let pending = await GoDiveSharedMediaUploadQueue.shared.hasPendingUpload(for: activityID)
            let sessionOwns = GoDiveBuddyShareContinuedUpload.sessionOwns(activityID: activityID)
            guard GoDiveSharedMediaUploadFailurePolicy.shouldRecordFailure(
                hasPendingUpload: pending,
                continuedSessionOwnsActivity: sessionOwns
            ) else {
                continue
            }
            var record = GoDiveSharedMediaPublishState.loadActivityRecord(
                ownerUID: ownerUID,
                activityID: activityID
            )
            let label: String
            if let dive = diveByID[activityID] {
                label = GoDiveSharedMediaUploadFailureNotificationPresentation.activityLabel(
                    siteName: dive.resolvedSiteName,
                    startTime: dive.startTime,
                    timeZoneOffsetSeconds: dive.timeZoneOffsetSeconds
                )
            } else if let snorkel = snorkelByID[activityID] {
                label = GoDiveSharedMediaUploadFailureNotificationPresentation.activityLabel(
                    siteName: snorkel.resolvedSiteName,
                    startTime: snorkel.startTime,
                    timeZoneOffsetSeconds: snorkel.timeZoneOffsetSeconds
                )
            } else if let stored = record.activityLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !stored.isEmpty {
                label = stored
            } else {
                label = GoDiveSharedMediaUploadFailureNotificationPresentation.fallbackActivityLabel
            }
            if record.activityLabel != label {
                record.activityLabel = label
                GoDiveSharedMediaPublishState.saveActivityRecord(
                    ownerUID: ownerUID,
                    activityID: activityID,
                    record: record
                )
            }
            await GoDiveSharedMediaUploadFailureNotifier.notifyIfNeeded(
                ownerUID: ownerUID,
                activityID: activityID,
                activityLabel: label,
                userDefaults: userDefaults
            )
        }
    }

    @MainActor
    static func refreshBackgroundExecutionIdleState(
        ownerProfileID: UUID,
        ownerUID: String
    ) async {
        let queuePending = await GoDiveSharedMediaUploadQueue.shared.hasAnyPendingUpload()
        let publishPending = GoDiveSharedMediaPublishState.allActivityIDs(ownerUID: ownerUID).contains {
            GoDiveSharedMediaPublishState.hasIncompleteContentItems(
                in: GoDiveSharedMediaPublishState.loadActivityRecord(
                    ownerUID: ownerUID,
                    activityID: $0
                )
            )
        }
        let diskPending = !GoDiveBuddySharePendingWorkStore.pendingUpsertActivityIDs(
            ownerProfileID: ownerProfileID
        ).isEmpty
            || GoDiveBuddySharePendingWorkStore.isFullRepublishPending(ownerProfileID: ownerProfileID)

        endBackgroundExecutionIfIdle(
            queueHasPendingUpload: queuePending,
            publishStateHasPendingContent: publishPending,
            diskHasPendingUpsert: diskPending
        )
    }

    // MARK: - BGProcessing

    private static func handleProcessing(_ task: BGProcessingTask) {
        scheduleProcessingIfNeeded()
        let work = Task {
            await performUploadWindow()
        }
        task.expirationHandler = {
            work.cancel()
        }
        Task {
            let result = await work.result
            let succeeded: Bool
            if case .success = result {
                succeeded = true
            } else {
                succeeded = false
            }
            task.setTaskCompleted(success: succeeded)
        }
    }

    private static func performUploadWindow() async {
        AppModelContainer.beginLoadingProductionIfNeeded()
        let container = await AppModelContainer.loadProduction()
        let context = ModelContext(container)
        context.autosaveEnabled = true
        guard let profileID = AppLaunchSessionRestorePresentation.loadPersistedProfileID() else { return }
        await runResumeOnMainActor(profileID: profileID, modelContext: context)
        try? await Task.sleep(nanoseconds: processingWorkNanoseconds)
    }

    @MainActor
    private static func runResumeOnMainActor(
        profileID: UUID,
        modelContext: ModelContext
    ) async {
        await resumePendingWork(ownerProfileID: profileID, modelContext: modelContext)
    }
}

/// Presentation / test hooks for buddy-share background upload scheduling.
enum GoDiveBuddyShareBackgroundUploadPresentation: Sendable {
    nonisolated static var permittedTaskIdentifiers: [String] {
        [
            GoDiveBuddyShareBackgroundUpload.processingTaskIdentifier,
            GoDiveBuddyShareContinuedUploadPresentation.taskIdentifier,
        ]
    }

    nonisolated static func processingRequiresExternalPower() -> Bool { false }

    nonisolated static func processingRequiresNetworkConnectivity() -> Bool { true }

    /// Full-size media starts from Share or Retry. A later wake does not start that job again.
    nonisolated static func resumesContentUploadWithoutUserPrompt() -> Bool { false }
}
