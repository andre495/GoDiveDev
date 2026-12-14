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
/// - **`BGProcessingTask`** — opportunistic wake to drain pending projection upserts. It does not start content encodes.
/// - **Launch / foreground / Wi-Fi return** — replays disk-backed pending upserts and continues content tiers
///   that were interrupted and have not failed on their own.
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
    /// `contentResume` continues interrupted media only for a foreground or Wi-Fi return.
    @MainActor
    static func resumePendingWork(
        ownerProfileID: UUID,
        modelContext: ModelContext,
        userDefaults: UserDefaults = .standard,
        contentResume: GoDiveSharedMediaContentResume = .leaveUnfinished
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
        let uploadsMedia = GoDiveBuddyShareBackgroundUploadPresentation.upsertsRestartContentExport()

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

        if GoDiveBuddyShareBackgroundUploadPresentation.resumesInterruptedContent(contentResume),
           GoDiveSharedMediaUpload.allowsContentUpload(userDefaults: userDefaults) {
            for activityID in GoDiveSharedMediaPublishState.allActivityIDs(ownerUID: ownerUID) {
                let record = GoDiveSharedMediaPublishState.loadActivityRecord(
                    ownerUID: ownerUID,
                    activityID: activityID
                )
                let incomplete = GoDiveSharedMediaPublishState.hasIncompleteContentItems(in: record)
                let gaveUp = record.contentUploadGaveUp == true
                let pending = await GoDiveSharedMediaUploadQueue.shared.hasPendingUpload(for: activityID)
                let sessionOwns = GoDiveBuddyShareContinuedUpload.sessionOwns(activityID: activityID)
                if pending || sessionOwns {
                    if incomplete, !gaveUp {
                        await GoDiveSharedMediaUploadQueue.shared.awaitUploadFinished(for: activityID)
                    }
                    continue
                }
                guard GoDiveSharedMediaUploadFailurePolicy.shouldResumeInterruptedContent(
                    allowsResume: true,
                    hasIncompleteContent: incomplete,
                    contentUploadGaveUp: gaveUp,
                    hasPendingUpload: false,
                    continuedSessionOwnsActivity: false
                ) else { continue }
                await GoDiveSharedMediaUpload.resumeIncompleteContentPhase(
                    ownerUID: ownerUID,
                    activityID: activityID,
                    userDefaults: userDefaults,
                    userInitiated: false,
                    replaceExisting: false
                )
                // One activity at a time so two dives do not encode video together.
                await GoDiveSharedMediaUploadQueue.shared.awaitUploadFinished(for: activityID)
            }
        }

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

/// Whether a wake should continue media that was interrupted before any item failed on its own.
nonisolated enum GoDiveSharedMediaContentResume: Sendable {
    /// Person is in the app, or Wi-Fi just became available.
    case continueInterrupted
    /// App backgrounded, or a discretionary processing wake.
    case leaveUnfinished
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

    /// Save-triggered projection upserts reuse cached media rows. They do not start a content export.
    nonisolated static func upsertsRestartContentExport() -> Bool { false }

    /// Foreground and Wi-Fi return continue an interrupted share. A background wake does not.
    nonisolated static func resumesInterruptedContent(
        _ resume: GoDiveSharedMediaContentResume
    ) -> Bool {
        switch resume {
        case .continueInterrupted:
            return true
        case .leaveUnfinished:
            return false
        }
    }
}
