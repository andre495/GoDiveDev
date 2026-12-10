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

    nonisolated static func subtitle(completed: Int, total: Int) -> String {
        ActivityFriendSharePresentation.statusUploadProgressLabel(completed: completed, total: total)
    }

    /// Only an explicit share or Retry, with work that can upload now, gets system progress.
    nonisolated static func shouldSubmit(
        userInitiated: Bool,
        jobCount: Int,
        allowsContentUpload: Bool
    ) -> Bool {
        userInitiated && jobCount > 0 && allowsContentUpload
    }

    /// Item checkpoints own the bar. The in-progress file moves it inside the current item and cannot finish the bar early.
    nonisolated static func progressUnitCounts(
        completedItems: Int,
        totalItems: Int,
        inProgressFileFraction: Double?
    ) -> (completed: Int64, total: Int64) {
        let totalItems = max(0, totalItems)
        let completedItems = min(max(0, completedItems), totalItems)
        let scale: Int64 = 100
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
            allowsContentUpload: allowsContentUpload
        ) else { return }

        trackedOwners[activityID] = ownerUID
        if task != nil || submissionOutstanding {
            publishProgress()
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
        running = true
        didComplete = false
        task = continued
        let currentStop = GoDiveBuddyShareContinuedUploadStop()
        stop = currentStop
        continued.expirationHandler = {
            currentStop.cancel()
            Task { @MainActor in
                await cancelTrackedUploads()
            }
        }
        observeProgress()
        publishProgress()

        while !stop.isCancelled {
            let pendingIDs = await GoDiveSharedMediaUploadQueue.shared.pendingActivityIDs(among: Array(trackedOwners.keys))
            if pendingIDs.isEmpty {
                break
            }
            for id in pendingIDs {
                if stop.isCancelled { break }
                await GoDiveSharedMediaUploadQueue.shared.awaitUploadFinished(for: id)
            }
        }

        let incomplete = trackedOwners.contains { activityID, ownerUID in
            !GoDiveSharedMediaUpload.pendingContentJobs(ownerUID: ownerUID, activityID: activityID).isEmpty
        }
        finish(success: !stop.isCancelled && !incomplete)
    }

    @MainActor
    private static func cancelTrackedUploads() async {
        let ids = Array(trackedOwners.keys)
        for id in ids {
            await GoDiveSharedMediaUploadQueue.shared.cancel(activityID: id)
        }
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
                publishProgress()
            }
        }
    }

    @MainActor
    private static func publishProgress() {
        guard let task else { return }
        let current = currentProgress()
        let units = GoDiveBuddyShareContinuedUploadPresentation.progressUnitCounts(
            completedItems: current.completed,
            totalItems: current.total,
            inProgressFileFraction: current.fraction
        )
        task.progress.totalUnitCount = units.total
        task.progress.completedUnitCount = units.completed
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
        for activityID in trackedOwners.keys {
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

    @MainActor
    private static func finish(success: Bool) {
        guard let current = task, !didComplete else { return }
        didComplete = true
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        current.setTaskCompleted(success: success)
        task = nil
        running = false
        submissionOutstanding = false
        trackedOwners.removeAll()
        if !success {
            GoDiveBuddyShareBackgroundUpload.scheduleProcessingIfNeeded()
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
