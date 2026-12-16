import BackgroundTasks
import Foundation
import os

/// System progress for a buddy-media share the person just started.
///
/// A continued-processing task keeps that upload running after they leave GoDive and shows
/// **Upload in progress: 2/8 complete**. Silent resumes stay on the discretionary processing task.
enum GoDiveBuddyShareContinuedUploadPresentation: Sendable {
    /// One share upload at a time, so registration and submission use the same identifier.
    nonisolated static let taskIdentifier = "PrimoSoftware.GoDiveMVP.buddy-share-upload-continued"
    nonisolated static let title = "Sharing media"
    /// One media item on the system bar. Byte progress fills this slice. While export or a retry
    /// reports no new bytes, a one-second tick may also advance inside the slice for about ten
    /// minutes. iOS expires a continued-processing task that looks stalled, which is what was
    /// dismissing the Live Activity a few seconds after leaving the app.
    nonisolated static let unitsPerItem: Int64 = 600

    nonisolated static func subtitle(completed: Int, total: Int) -> String {
        ActivityFriendSharePresentation.statusUploadProgressLabel(completed: completed, total: total)
    }

    /// Only an explicit share or Retry, with work that can upload now, gets system progress.
    nonisolated static func shouldSubmit(
        userInitiated: Bool,
        jobCount: Int,
        allowsContentUpload: Bool,
        showsLiveActivity: Bool
    ) -> Bool {
        userInitiated && jobCount > 0 && allowsContentUpload && showsLiveActivity
    }

    /// Item checkpoints own the bar. The in-progress file moves it inside the current item and cannot finish the bar early.
    nonisolated static func progressUnitCounts(
        completedItems: Int,
        totalItems: Int,
        inProgressFileFraction: Double?
    ) -> (completed: Int64, total: Int64) {
        let totalItems = max(0, totalItems)
        let completedItems = min(max(0, completedItems), totalItems)
        let scale = unitsPerItem
        let totalUnits = Int64(max(totalItems, 1)) * scale
        if totalItems > 0, completedItems == totalItems {
            return (totalUnits, totalUnits)
        }
        var completedUnits = Int64(completedItems) * scale
        if let inProgressFileFraction, totalItems > 0 {
            let partial = Int64((min(max(inProgressFileFraction, 0), 1) * Double(scale)).rounded(.down))
            completedUnits += min(max(partial, 0), scale - 1)
        }
        return (min(completedUnits, totalUnits), totalUnits)
    }

    /// Real byte progress jumps the bar forward. A liveness tick adds one unit when bytes have not
    /// moved, and stops at the end of the current item so the bar cannot finish early.
    nonisolated static func displayedUnitCount(
        realCompleted: Int64,
        realTotal: Int64,
        previouslyDisplayed: Int64,
        tickLiveness: Bool
    ) -> Int64 {
        let total = max(0, realTotal)
        guard total > 0 else { return 0 }
        if realCompleted >= total { return total }
        let ceiling = total - 1
        let real = min(max(realCompleted, 0), ceiling)
        var shown = min(max(previouslyDisplayed, 0), ceiling)
        if real > shown {
            shown = real
        }
        let scale = max(unitsPerItem, 1)
        let itemEnd = ((real / scale) + 1) * scale - 1
        let livenessCeiling = min(ceiling, itemEnd)
        if tickLiveness, shown < livenessCeiling {
            shown += 1
        }
        return shown
    }
}

/// A tap on the system upload progress brings GoDive forward. Open Activity Settings only
/// when that progress is still on screen, so a dismiss does not send the person there later.
enum GoDiveBuddyShareLiveActivityTapPresentation: Sendable {
    nonisolated static func shouldOpenActivitySettings(
        returnedFromBackground: Bool,
        systemProgressVisible: Bool
    ) -> Bool {
        returnedFromBackground && systemProgressVisible
    }
}

/// A failure notice means an item failed export or upload and the pass has stopped.
/// Wi-Fi deferral, a still-queued pass, and the continued-processing session are not failures.
/// A batch interrupted by suspension stays resumable until a pass records a real item failure.
enum GoDiveSharedMediaUploadFailurePolicy: Sendable {
    nonisolated static func shouldRecordFailure(
        hasPendingUpload: Bool,
        continuedSessionOwnsActivity: Bool,
        networkAllowsContentUpload: Bool = true
    ) -> Bool {
        !hasPendingUpload && !continuedSessionOwnsActivity && networkAllowsContentUpload
    }

    /// Foreground and Wi-Fi return continue items that have not failed on their own.
    nonisolated static func shouldResumeInterruptedContent(
        allowsResume: Bool,
        hasIncompleteContent: Bool,
        contentUploadGaveUp: Bool,
        hasPendingUpload: Bool,
        continuedSessionOwnsActivity: Bool
    ) -> Bool {
        allowsResume
            && hasIncompleteContent
            && !contentUploadGaveUp
            && !hasPendingUpload
            && !continuedSessionOwnsActivity
    }
}

/// Submits and updates the continued-processing task for user-started shared-media uploads.
enum GoDiveBuddyShareContinuedUpload {
    private nonisolated static let log = Logger(
        subsystem: "PrimoSoftware.GoDiveMVP",
        category: "BuddyShareContinuedUpload"
    )

    private static var trackedOwners: [UUID: String] = [:]
    private static var task: BGContinuedProcessingTask?
    private static var submissionOutstanding = false
    private static var running = false
    private static var didComplete = false
    private static var observer: NSObjectProtocol?
    private static var stop = GoDiveBuddyShareContinuedUploadStop()
    private static var displayedUnits: Int64 = 0
    private static var livenessTick: Task<Void, Never>?
    private static var foregroundActivityID: UUID?

    @MainActor
    static func registerHandler() {
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: GoDiveBuddyShareContinuedUploadPresentation.taskIdentifier,
            using: nil
        ) { task in
            handle(task)
        }
        if !registered {
            log.error("Continued share upload handler was not registered")
        }
    }

    /// Remember this activity and ask the system to keep the share alive. No-op for silent resumes.
    @MainActor
    static func trackUserInitiatedUpload(
        ownerUID: String,
        activityID: UUID,
        jobCount: Int,
        allowsContentUpload: Bool
    ) {
        guard !GoDiveUITestConfiguration.isActive else { return }
        guard GoDiveBuddyShareContinuedUploadPresentation.shouldSubmit(
            userInitiated: true,
            jobCount: jobCount,
            allowsContentUpload: allowsContentUpload,
            showsLiveActivity: AppUserSettings.showSharedMediaUploadLiveActivity()
        ) else { return }

        trackedOwners[activityID] = ownerUID
        foregroundActivityID = activityID
        GoDiveSharedMediaUpload.suppressFailureWhileUploadContinues(
            ownerUID: ownerUID,
            activityID: activityID
        )
        if task != nil || submissionOutstanding {
            publishProgress(tickLiveness: false)
            return
        }

        let current = currentProgress()
        let request = BGContinuedProcessingTaskRequest(
            identifier: GoDiveBuddyShareContinuedUploadPresentation.taskIdentifier,
            title: GoDiveBuddyShareContinuedUploadPresentation.title,
            subtitle: GoDiveBuddyShareContinuedUploadPresentation.subtitle(
                completed: current.completed,
                total: current.total
            )
        )
        request.strategy = .queue
        submissionOutstanding = true
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            submissionOutstanding = false
            trackedOwners[activityID] = nil
            log.error("Continued share upload was not accepted: \(String(describing: error), privacy: .public)")
        }
    }

    /// Drops a finished activity from the system progress total before the next one starts.
    @MainActor
    static func releaseTrackedActivity(activityID: UUID) {
        guard trackedOwners.removeValue(forKey: activityID) != nil else { return }
        if foregroundActivityID == activityID {
            foregroundActivityID = trackedOwners.keys.first
        }
    }

    nonisolated private static func handle(_ task: BGTask) {
        guard let continued = task as? BGContinuedProcessingTask else {
            task.setTaskCompleted(success: false)
            return
        }
        Task { @MainActor in
            await run(continued)
        }
    }

    @MainActor
    private static func run(_ continued: BGContinuedProcessingTask) async {
        if running {
            continued.setTaskCompleted(success: false)
            return
        }
        guard AppUserSettings.showSharedMediaUploadLiveActivity() else {
            continued.setTaskCompleted(success: true)
            submissionOutstanding = false
            return
        }
        running = true
        didComplete = false
        displayedUnits = 0
        task = continued
        let currentStop = GoDiveBuddyShareContinuedUploadStop()
        stop = currentStop
        continued.expirationHandler = {
            Task { @MainActor in
                // The Lock Screen X hides the progress. The upload keeps running.
                endSystemProgressKeepingUpload()
                GoDiveBuddyShareBackgroundUpload.scheduleProcessingIfNeeded()
            }
        }
        observeProgress()
        publishProgress(tickLiveness: false)
        startLivenessTick()

        while !stop.isCancelled {
            suppressFailureNoticesWhileUploading()
            let pendingIDs = await GoDiveSharedMediaUploadQueue.shared.pendingActivityIDs(among: Array(trackedOwners.keys))
            if pendingIDs.isEmpty {
                break
            }
            for id in pendingIDs {
                if stop.isCancelled { break }
                await GoDiveSharedMediaUploadQueue.shared.awaitUploadFinished(for: id)
            }
        }

        let owners = trackedOwners
        let incomplete = owners.filter { activityID, ownerUID in
            !GoDiveSharedMediaUpload.pendingContentJobs(ownerUID: ownerUID, activityID: activityID).isEmpty
        }
        await finish(
            success: !stop.isCancelled && incomplete.isEmpty,
            stoppedWithItemsRemaining: incomplete
        )
    }

    /// True while a share the person just started is still uploading this activity.
    /// Dismissing the Live Activity does not end the session.
    @MainActor
    static func sessionOwns(activityID: UUID) -> Bool {
        guard trackedOwners[activityID] != nil else { return false }
        return running || task != nil || submissionOutstanding
    }

    /// True while the Lock Screen / Dynamic Island progress is on screen.
    @MainActor
    static var isSystemProgressVisible: Bool {
        task != nil
    }

    /// True after a share asked for system progress and before that UI has started or been dismissed.
    @MainActor
    static var mayPresentSystemProgress: Bool {
        task != nil || submissionOutstanding
    }

    /// Activity whose settings a tap on the system progress should open.
    @MainActor
    static var systemProgressActivityID: UUID? {
        guard task != nil else { return nil }
        return foregroundActivityID
    }

    @MainActor
    private static func observeProgress() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = NotificationCenter.default.addObserver(
            forName: GoDiveSharedMediaUploadProgressStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                publishProgress(tickLiveness: false)
            }
        }
    }

    @MainActor
    private static func startLivenessTick() {
        livenessTick?.cancel()
        livenessTick = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                publishProgress(tickLiveness: true)
            }
        }
    }

    @MainActor
    private static func publishProgress(tickLiveness: Bool) {
        guard let task else { return }
        suppressFailureNoticesWhileUploading()
        let current = currentProgress()
        let units = GoDiveBuddyShareContinuedUploadPresentation.progressUnitCounts(
            completedItems: current.completed,
            totalItems: current.total,
            inProgressFileFraction: current.fraction
        )
        displayedUnits = GoDiveBuddyShareContinuedUploadPresentation.displayedUnitCount(
            realCompleted: units.completed,
            realTotal: units.total,
            previouslyDisplayed: displayedUnits,
            tickLiveness: tickLiveness
        )
        task.progress.totalUnitCount = units.total
        task.progress.completedUnitCount = displayedUnits
        task.updateTitle(
            GoDiveBuddyShareContinuedUploadPresentation.title,
            subtitle: GoDiveBuddyShareContinuedUploadPresentation.subtitle(
                completed: current.completed,
                total: current.total
            )
        )
    }

    @MainActor
    private static func currentProgress() -> (completed: Int, total: Int, fraction: Double?) {
        var completed = 0
        var total = 0
        var fraction: Double?
        // The system total is the activity uploading now, not every activity waiting behind it.
        let activityIDs: [UUID]
        if let foregroundActivityID, trackedOwners[foregroundActivityID] != nil {
            activityIDs = [foregroundActivityID]
        } else {
            activityIDs = Array(trackedOwners.keys.prefix(1))
        }
        for activityID in activityIDs {
            if let counts = GoDiveSharedMediaUploadProgressStore.itemCounts(for: activityID) {
                completed += max(0, counts.completed)
                total += max(0, counts.total)
            }
            if let partial = GoDiveSharedMediaUploadProgressStore.inProgressFileFraction(for: activityID) {
                fraction = max(fraction ?? 0, partial)
            }
        }
        return (completed, total, fraction)
    }

    /// Hides the Lock Screen progress without cancelling the upload.
    @MainActor
    static func endSystemProgressKeepingUpload() {
        if task != nil {
            dismissSystemTask(success: true)
            return
        }
        BGTaskScheduler.shared.cancel(
            taskRequestWithIdentifier: GoDiveBuddyShareContinuedUploadPresentation.taskIdentifier
        )
        submissionOutstanding = false
    }

    @MainActor
    private static func dismissSystemTask(success: Bool) {
        livenessTick?.cancel()
        livenessTick = nil
        displayedUnits = 0
        guard let current = task else { return }
        current.setTaskCompleted(success: success)
        task = nil
    }

    @MainActor
    private static func suppressFailureNoticesWhileUploading() {
        for (activityID, ownerUID) in trackedOwners {
            GoDiveSharedMediaUpload.suppressFailureWhileUploadContinues(
                ownerUID: ownerUID,
                activityID: activityID
            )
        }
    }

    /// Hides system progress first, then records a failure only for uploads that have stopped.
    @MainActor
    private static func finish(
        success: Bool,
        stoppedWithItemsRemaining: [UUID: String]
    ) async {
        guard !didComplete else { return }
        didComplete = true
        dismissSystemTask(success: success)
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        running = false
        submissionOutstanding = false
        foregroundActivityID = nil
        trackedOwners.removeAll()
        if !success {
            GoDiveBuddyShareBackgroundUpload.scheduleProcessingIfNeeded()
        }
        for (activityID, ownerUID) in stoppedWithItemsRemaining {
            await GoDiveSharedMediaUpload.recordStoppedContentUploadIfNeeded(
                ownerUID: ownerUID,
                activityID: activityID
            )
        }
    }
}

/// Expiration signal for the continued share upload. Safe to cancel off the main actor.
nonisolated private final class GoDiveBuddyShareContinuedUploadStop: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}
