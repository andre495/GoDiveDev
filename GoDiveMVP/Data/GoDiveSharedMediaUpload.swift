import FirebaseAuth
import FirebaseFirestore
import Foundation
import os

/// Two-phase friend-share media publish: thumbnails + Firestore first, content tiers in background.
///
/// Phase one never touches the expensive exports — it uploads stored 256 px preview bytes and
/// checkpoints publish state after **every** item, so an interrupted publish resumes where it
/// stopped instead of re-uploading. Content jobs carry only a Photos identifier; the queue exports
/// one item at a time (4096 px JPEG / 1080p MP4) and uploads the previous file while the next
/// one exports. Firestore is patched when the pass finishes.
enum GoDiveSharedMediaUpload: Sendable {
    nonisolated private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "FriendShareMediaUpload")

    struct ContentUploadJob: Sendable {
        var mediaID: UUID
        var kind: FriendSharedMediaKind
        var photosLocalIdentifier: String
    }

    @MainActor
    static func clearActivityMedia(ownerUID: String, activityID: UUID) async {
        await GoDiveSharedMediaStorage.deleteAllActivityMedia(ownerUID: ownerUID, activityID: activityID)
        GoDiveSharedMediaPublishState.clearActivity(ownerUID: ownerUID, activityID: activityID)
        await GoDiveSharedMediaUploadFailureNotifier.clear(ownerUID: ownerUID, activityID: activityID)
        GoDiveSharedMediaUploadProgressStore.reset(activityID: activityID)
        await GoDiveSharedMediaUploadQueue.shared.cancel(activityID: activityID)
    }

    @MainActor
    static func uploadMediaItems(
        activityID: UUID,
        on dive: DiveActivity,
        ownerUID: String,
        selectedMediaIDs: Set<UUID> = [],
        restrictsToExplicitSelection: Bool = false,
        userDefaults: UserDefaults = .standard
    ) async -> [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot] {
        let sorted = DiveActivityMediaPresentation.sortedPhotos(on: dive)
        let featuredID = DiveActivityMediaPresentation.featuredPhotoID(on: dive)
        return await publishPhaseOne(
            activityID: activityID,
            sortedMedia: sorted,
            featuredID: featuredID,
            ownerUID: ownerUID,
            selectedMediaIDs: selectedMediaIDs,
            restrictsToExplicitSelection: restrictsToExplicitSelection,
            activityLabel: GoDiveSharedMediaUploadFailureNotificationPresentation.activityLabel(
                siteName: dive.resolvedSiteName,
                startTime: dive.startTime,
                timeZoneOffsetSeconds: dive.timeZoneOffsetSeconds
            ),
            userDefaults: userDefaults
        )
    }

    @MainActor
    static func uploadMediaItems(
        activityID: UUID,
        on snorkel: SnorkelActivity,
        ownerUID: String,
        selectedMediaIDs: Set<UUID> = [],
        restrictsToExplicitSelection: Bool = false,
        userDefaults: UserDefaults = .standard
    ) async -> [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot] {
        let sorted = SnorkelActivityMediaPresentation.sortedPhotos(snorkel.mediaPhotos)
        let featuredID = SnorkelActivityMediaPresentation.featuredPhotoID(on: snorkel)
        return await publishPhaseOne(
            activityID: activityID,
            sortedMedia: sorted,
            featuredID: featuredID,
            ownerUID: ownerUID,
            selectedMediaIDs: selectedMediaIDs,
            restrictsToExplicitSelection: restrictsToExplicitSelection,
            activityLabel: GoDiveSharedMediaUploadFailureNotificationPresentation.activityLabel(
                siteName: snorkel.resolvedSiteName,
                startTime: snorkel.startTime,
                timeZoneOffsetSeconds: snorkel.timeZoneOffsetSeconds
            ),
            userDefaults: userDefaults
        )
    }

    /// Phase one finished without a thumbnail when there was media to publish.
    nonisolated static func phaseOnePublishedNothing(attemptedCount: Int, publishedCount: Int) -> Bool {
        attemptedCount > 0 && publishedCount == 0
    }

    @MainActor
    private static func publishPhaseOne<T: ActivityOverviewGalleryMedia>(
        activityID: UUID,
        sortedMedia: [T],
        featuredID: UUID?,
        ownerUID: String,
        selectedMediaIDs: Set<UUID>,
        restrictsToExplicitSelection: Bool,
        activityLabel: String,
        userDefaults: UserDefaults
    ) async -> [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot] {
        let galleryMedia: [T]
        if restrictsToExplicitSelection {
            guard !selectedMediaIDs.isEmpty else {
                await clearActivityMedia(ownerUID: ownerUID, activityID: activityID)
                return []
            }
            galleryMedia = sortedMedia.filter { selectedMediaIDs.contains($0.id) }
        } else {
            galleryMedia = sortedMedia
        }
        let publishableMedia = galleryMedia.filter { SharedMediaAdoption.displayItem(for: $0) == nil }
        let candidates = publishableMedia.map { GoDiveSharedMediaSelection.shareCandidate(from: $0) }
        let selected = GoDiveSharedMediaSelection.filteredForShare(publishableMedia)
        let trimSummary = GoDiveSharedMediaSelection.capTrimSummary(
            candidates: candidates,
            shared: selected.map { GoDiveSharedMediaSelection.shareCandidate(from: $0) }
        )
        if let trimNotice = GoDiveSharedMediaSelection.trimNoticeMessage(trimSummary) {
            log.info("Friend share media capped for activity \(activityID.uuidString, privacy: .private): \(trimNotice, privacy: .public)")
        }
        GoDiveSharedMediaUploadProgressStore.reset(activityID: activityID)
        let uploadOrder = GoDiveSharedMediaSelection.uploadOrder(selected: selected, featuredID: featuredID)
        let currentIDs = Set(uploadOrder.map { $0.id.uuidString })

        // A still-running content phase for an older publish of this activity would race the
        // incremental checkpoints below.
        await GoDiveSharedMediaUploadQueue.shared.cancel(activityID: activityID)

        let previous = GoDiveSharedMediaPublishState.loadActivity(ownerUID: ownerUID, activityID: activityID)
        GoDiveSharedMediaUploadProgressStore.setItemCounts(
            activityID: activityID,
            counts: GoDiveSharedMediaUploadItemProgress.Counts(
                completed: completedContentItems(in: uploadOrder, previous: previous),
                total: uploadOrder.count
            )
        )
        let removedIDs = GoDiveSharedMediaPublishState.removedMediaIDs(
            previous: previous,
            currentMediaIDs: currentIDs
        )
        for removedID in removedIDs {
            guard let uuid = UUID(uuidString: removedID) else { continue }
            await GoDiveSharedMediaStorage.deleteMediaItem(
                ownerUID: ownerUID,
                activityID: activityID,
                mediaID: uuid
            )
        }

        // Cached records for items not yet re-processed — kept in every checkpoint so an
        // interrupted publish never loses previously uploaded URLs.
        let removedSet = Set(removedIDs)
        var pendingPrevious = previous.items.filter { !removedSet.contains($0.mediaID) }

        var records: [GoDiveSharedMediaPublishState.PublishedMediaRecord] = []
        records.reserveCapacity(uploadOrder.count)
        var contentJobs: [ContentUploadJob] = []

        for media in uploadOrder {
            let mediaIDString = media.id.uuidString
            pendingPrevious.removeAll { $0.mediaID == mediaIDString }

            let sourceFingerprint = GoDiveSharedMediaPublishState.sourceFingerprint(
                mediaKind: media.mediaKind,
                photosLocalIdentifier: media.photosLocalIdentifier,
                capturedAt: media.capturedAt,
                sortOrder: media.sortOrder
            )
            let kind: FriendSharedMediaKind = media.resolvedMediaKind == .video ? .video : .photo

            if let cached = GoDiveSharedMediaPublishState.record(for: media.id, in: previous),
               cached.sourceFingerprint == sourceFingerprint,
               !cached.thumbnailURL.isEmpty {
                records.append(cached)
            } else {
                guard let thumbnail = await GoDiveSharedMediaExport.exportThumbnailJPEG(for: media),
                      let thumbnailURL = await GoDiveSharedMediaStorage.uploadTier(
                          ownerUID: ownerUID,
                          activityID: activityID,
                          mediaID: media.id,
                          tier: .thumb,
                          data: thumbnail
                      )
                else { continue }

                records.append(
                    GoDiveSharedMediaPublishState.PublishedMediaRecord(
                        mediaID: mediaIDString,
                        kind: kind.rawValue,
                        sourceFingerprint: sourceFingerprint,
                        exportFingerprint: nil,
                        thumbnailURL: thumbnailURL,
                        contentURL: nil,
                        width: nil,
                        height: nil,
                        durationSeconds: nil,
                        contentBytes: nil
                    )
                )
            }

            GoDiveSharedMediaPublishState.saveActivity(
                ownerUID: ownerUID,
                activityID: activityID,
                record: .init(
                    items: records + pendingPrevious,
                    contentUploadGaveUp: false,
                    activityLabel: activityLabel
                )
            )

            if records.last?.mediaID == mediaIDString, records.last?.contentURL == nil {
                contentJobs.append(
                    ContentUploadJob(
                        mediaID: media.id,
                        kind: kind,
                        photosLocalIdentifier: media.photosLocalIdentifier
                    )
                )
            }
        }

        let publishedNothing = phaseOnePublishedNothing(
            attemptedCount: uploadOrder.count,
            publishedCount: records.count
        )
        GoDiveSharedMediaPublishState.saveActivity(
            ownerUID: ownerUID,
            activityID: activityID,
            record: .init(
                items: records,
                contentUploadGaveUp: publishedNothing,
                activityLabel: activityLabel
            )
        )
        GoDiveSharedMediaUploadProgressStore.setItemCounts(
            activityID: activityID,
            counts: GoDiveSharedMediaUploadItemProgress.counts(
                items: records,
                plannedTotal: uploadOrder.count
            )
        )

        if publishedNothing {
            await GoDiveSharedMediaUploadFailureNotifier.notifyIfNeeded(
                ownerUID: ownerUID,
                activityID: activityID,
                activityLabel: activityLabel,
                userDefaults: userDefaults,
                includeInHomeBell: true
            )
        } else {
            await GoDiveSharedMediaUploadFailureNotifier.clear(
                ownerUID: ownerUID,
                activityID: activityID,
                userDefaults: userDefaults
            )
        }

        if !contentJobs.isEmpty {
            await GoDiveSharedMediaUploadQueue.shared.scheduleContentPhase(
                ownerUID: ownerUID,
                activityID: activityID,
                jobs: contentJobs,
                userDefaults: userDefaults,
                userInitiated: true
            )
        }

        return records.map { $0.snapshot() }
    }

    @MainActor
    static func resumeIncompleteContentPhase(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard,
        userInitiated: Bool = false,
        replaceExisting: Bool = true
    ) async {
        let jobs = pendingContentJobs(ownerUID: ownerUID, activityID: activityID)
        guard !jobs.isEmpty else { return }
        await GoDiveSharedMediaUploadQueue.shared.scheduleContentPhase(
            ownerUID: ownerUID,
            activityID: activityID,
            jobs: jobs,
            userDefaults: userDefaults,
            userInitiated: userInitiated,
            replaceExisting: replaceExisting
        )
    }

    nonisolated static func pendingContentJobs(
        ownerUID: String,
        activityID: UUID
    ) -> [ContentUploadJob] {
        let record = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        var jobs: [ContentUploadJob] = []
        jobs.reserveCapacity(record.items.count)
        for item in record.items {
            guard !item.thumbnailURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (item.contentURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let mediaID = UUID(uuidString: item.mediaID),
                  let localID = GoDiveSharedMediaPublishState.photosLocalIdentifier(
                    fromSourceFingerprint: item.sourceFingerprint
                  )
            else { continue }
            let kind = FriendSharedMediaKind(rawValue: item.kind) ?? .photo
            jobs.append(
                ContentUploadJob(
                    mediaID: mediaID,
                    kind: kind,
                    photosLocalIdentifier: localID
                )
            )
        }
        return jobs
    }

    nonisolated static func allowsContentUpload(userDefaults: UserDefaults = .standard) -> Bool {
        AppNetworkConnectivityPresentation.allowsFriendShareContentUpload(
            isConnected: AppNetworkConnectivitySnapshot.shared.allowsCloudMediaFetch,
            usesWiFi: AppNetworkConnectivitySnapshot.shared.usesWiFiInterface,
            wifiOnly: AppUserSettings.shareMediaOnWiFiOnly(userDefaults: userDefaults)
        )
    }

    /// Content-tier export + SHA-256 + Storage upload — intentionally **not** `@MainActor`.
    nonisolated static func performContentPhase(
        ownerUID: String,
        activityID: UUID,
        jobs: [ContentUploadJob],
        userDefaults: UserDefaults,
        attemptGeneration: UInt64? = nil
    ) async {
        // Waiting for Wi-Fi is not a failed upload. The next foreground or Wi-Fi return continues it.
        guard allowsContentUpload(userDefaults: userDefaults) else { return }

        var patchedAnyRecord = false
        publishItemCounts(ownerUID: ownerUID, activityID: activityID)

        // One export at a time. The previous file uploads, and is checkpointed, while the next item exports.
        var readyToUpload: PreparedSharedContent?
        for job in jobs {
            async let nextExport = prepareContentExport(job)
            if let pendingUpload = readyToUpload {
                async let uploaded = uploadPreparedContent(
                    pendingUpload,
                    ownerUID: ownerUID,
                    activityID: activityID
                )
                let exported = await nextExport
                if await uploaded {
                    patchedAnyRecord = true
                }
                if Task.isCancelled {
                    if let exported {
                        discardPreparedFile(exported)
                    }
                    return
                }
                readyToUpload = exported
            } else {
                let exported = await nextExport
                if Task.isCancelled {
                    if let exported {
                        discardPreparedFile(exported)
                    }
                    return
                }
                readyToUpload = exported
            }
        }

        if let readyToUpload {
            if Task.isCancelled {
                discardPreparedFile(readyToUpload)
                return
            }
            if await uploadPreparedContent(
                readyToUpload,
                ownerUID: ownerUID,
                activityID: activityID
            ) {
                patchedAnyRecord = true
            }
        }

        guard patchedAnyRecord, !Task.isCancelled else {
            guard !Task.isCancelled else { return }
            finishRemainingContent(
                ownerUID: ownerUID,
                activityID: activityID,
                userDefaults: userDefaults,
                attemptGeneration: attemptGeneration
            )
            return
        }
        let finalState = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        await patchFirestoreMediaItems(
            ownerUID: ownerUID,
            activityID: activityID,
            records: finalState.items
        )
        finishRemainingContent(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults,
            attemptGeneration: attemptGeneration
        )
    }

    /// Serializes per-item content checkpoints. Concurrent jobs must not clobber each other's URLs.
    nonisolated private static let contentCheckpointLock = NSLock()

    nonisolated private static func publishItemCounts(ownerUID: String, activityID: UUID) {
        let record = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        let planned = GoDiveSharedMediaUploadProgressStore.itemCounts(for: activityID)?.total ?? 0
        GoDiveSharedMediaUploadProgressStore.setItemCounts(
            activityID: activityID,
            counts: GoDiveSharedMediaUploadItemProgress.counts(
                items: record.items,
                plannedTotal: planned
            )
        )
    }

    @discardableResult
    nonisolated private static func checkpointContentItem(
        ownerUID: String,
        activityID: UUID,
        record: GoDiveSharedMediaPublishState.PublishedMediaRecord
    ) -> Bool {
        contentCheckpointLock.lock()
        var state = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        guard let index = state.items.firstIndex(where: { $0.mediaID == record.mediaID }) else {
            contentCheckpointLock.unlock()
            return false
        }
        state.items[index] = record
        GoDiveSharedMediaPublishState.saveActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID,
            record: state
        )
        let planned = GoDiveSharedMediaUploadProgressStore.itemCounts(for: activityID)?.total ?? 0
        let counts = GoDiveSharedMediaUploadItemProgress.counts(
            items: state.items,
            plannedTotal: planned
        )
        contentCheckpointLock.unlock()
        GoDiveSharedMediaUploadProgressStore.setItemCounts(activityID: activityID, counts: counts)
        return true
    }

    private static func completedContentItems(
        in uploadOrder: [any ActivityOverviewGalleryMedia],
        previous: GoDiveSharedMediaPublishState.ActivityRecord
    ) -> Int {
        uploadOrder.reduce(into: 0) { count, media in
            let fingerprint = GoDiveSharedMediaPublishState.sourceFingerprint(
                mediaKind: media.mediaKind,
                photosLocalIdentifier: media.photosLocalIdentifier,
                capturedAt: media.capturedAt,
                sortOrder: media.sortOrder
            )
            guard let cached = GoDiveSharedMediaPublishState.record(for: media.id, in: previous),
                  cached.sourceFingerprint == fingerprint
            else { return }
            let thumb = cached.thumbnailURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let content = (cached.contentURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !thumb.isEmpty, !content.isEmpty {
                count += 1
            }
        }
    }

    /// Clears a failure notice that is still on screen while this activity's upload is running.
    @MainActor
    static func suppressFailureWhileUploadContinues(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard
    ) {
        guard GoDiveBuddyShareContinuedUpload.sessionOwns(activityID: activityID) else { return }
        let notified = GoDiveSharedMediaUploadFailureNoticeStore.hasNotified(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        )
        var state = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        let flagged = state.contentUploadGaveUp == true
        guard flagged || notified else { return }
        if flagged {
            state.contentUploadGaveUp = false
            GoDiveSharedMediaPublishState.saveActivityRecord(
                ownerUID: ownerUID,
                activityID: activityID,
                record: state
            )
        }
        GoDiveSharedMediaUploadFailureNotifier.clearImmediately(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        )
    }

    /// Records a failure after the continued-processing session has ended and the queue is idle.
    @MainActor
    static func recordStoppedContentUploadIfNeeded(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults = .standard
    ) async {
        guard !pendingContentJobs(ownerUID: ownerUID, activityID: activityID).isEmpty else { return }
        let pending = await GoDiveSharedMediaUploadQueue.shared.hasPendingUpload(for: activityID)
        let sessionOwns = GoDiveBuddyShareContinuedUpload.sessionOwns(activityID: activityID)
        guard GoDiveSharedMediaUploadFailurePolicy.shouldRecordFailure(
            hasPendingUpload: pending,
            continuedSessionOwnsActivity: sessionOwns,
            networkAllowsContentUpload: allowsContentUpload(userDefaults: userDefaults)
        ) else { return }
        await recordContentUploadFailure(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults,
            attemptGeneration: nil
        )
    }

    nonisolated private static func finishContentAttempt(
        ownerUID: String,
        activityID: UUID,
        gaveUp: Bool,
        userDefaults: UserDefaults,
        attemptGeneration: UInt64? = nil
    ) {
        Task { @MainActor in
            if gaveUp {
                let superseded = await GoDiveSharedMediaUploadQueue.shared.hasSupersedingAttempt(
                    activityID: activityID,
                    generation: attemptGeneration
                )
                let sessionOwns = GoDiveBuddyShareContinuedUpload.sessionOwns(activityID: activityID)
                guard GoDiveSharedMediaUploadFailurePolicy.shouldRecordFailure(
                    hasPendingUpload: superseded,
                    continuedSessionOwnsActivity: sessionOwns,
                    networkAllowsContentUpload: allowsContentUpload(userDefaults: userDefaults)
                ) else {
                    suppressFailureWhileUploadContinues(
                        ownerUID: ownerUID,
                        activityID: activityID,
                        userDefaults: userDefaults
                    )
                    return
                }
                await recordContentUploadFailure(
                    ownerUID: ownerUID,
                    activityID: activityID,
                    userDefaults: userDefaults,
                    attemptGeneration: attemptGeneration
                )
                return
            }
            var state = GoDiveSharedMediaPublishState.loadActivityRecord(
                ownerUID: ownerUID,
                activityID: activityID
            )
            state.contentUploadGaveUp = false
            GoDiveSharedMediaPublishState.saveActivityRecord(
                ownerUID: ownerUID,
                activityID: activityID,
                record: state
            )
            await GoDiveSharedMediaUploadFailureNotifier.clear(
                ownerUID: ownerUID,
                activityID: activityID,
                userDefaults: userDefaults
            )
        }
    }

    /// Writes the gave-up flag and posts one notice. If the upload is running again by the time
    /// the notice lands, that notice is removed so it cannot sit beside an active Live Activity.
    @MainActor
    private static func recordContentUploadFailure(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults,
        attemptGeneration: UInt64?
    ) async {
        var state = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        state.contentUploadGaveUp = true
        GoDiveSharedMediaPublishState.saveActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID,
            record: state
        )
        let label = GoDiveSharedMediaUploadFailureNotificationPresentation.normalizedActivityLabel(
            state.activityLabel ?? ""
        )
        await GoDiveSharedMediaUploadFailureNotifier.notifyIfNeeded(
            ownerUID: ownerUID,
            activityID: activityID,
            activityLabel: label,
            userDefaults: userDefaults,
            includeInHomeBell: true
        )
        let sessionOwns = GoDiveBuddyShareContinuedUpload.sessionOwns(activityID: activityID)
        let superseded = await GoDiveSharedMediaUploadQueue.shared.hasSupersedingAttempt(
            activityID: activityID,
            generation: attemptGeneration
        )
        let pending: Bool
        if attemptGeneration == nil {
            pending = await GoDiveSharedMediaUploadQueue.shared.hasPendingUpload(for: activityID)
        } else {
            pending = false
        }
        guard sessionOwns || superseded || pending else { return }
        revertContentUploadFailure(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        )
    }

    @MainActor
    private static func revertContentUploadFailure(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults
    ) {
        var state = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        if state.contentUploadGaveUp == true {
            state.contentUploadGaveUp = false
            GoDiveSharedMediaPublishState.saveActivityRecord(
                ownerUID: ownerUID,
                activityID: activityID,
                record: state
            )
        }
        GoDiveSharedMediaUploadFailureNotifier.clearImmediately(
            ownerUID: ownerUID,
            activityID: activityID,
            userDefaults: userDefaults
        )
    }

    /// A stopped attempt waits for Retry. Cancellation from a newer publish leaves that attempt's flag alone.
    /// A pass that is still owned by the continued-processing session does not record a failure;
    /// that session records it only after the upload has stopped.
    nonisolated private static func finishRemainingContent(
        ownerUID: String,
        activityID: UUID,
        userDefaults: UserDefaults,
        attemptGeneration: UInt64? = nil
    ) {
        let remaining = pendingContentJobs(ownerUID: ownerUID, activityID: activityID)
        guard !remaining.isEmpty else {
            finishContentAttempt(
                ownerUID: ownerUID,
                activityID: activityID,
                gaveUp: false,
                userDefaults: userDefaults,
                attemptGeneration: attemptGeneration
            )
            return
        }
        guard !Task.isCancelled else { return }
        finishContentAttempt(
            ownerUID: ownerUID,
            activityID: activityID,
            gaveUp: true,
            userDefaults: userDefaults,
            attemptGeneration: attemptGeneration
        )
    }

    private struct PreparedSharedContent: Sendable {
        var job: ContentUploadJob
        var jpeg: Data?
        var video: GoDiveSharedVideoExportPayload?
    }

    nonisolated private static func discardPreparedFile(_ prepared: PreparedSharedContent) {
        guard let fileURL = prepared.video?.fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    nonisolated private static func prepareContentExport(
        _ job: ContentUploadJob
    ) async -> PreparedSharedContent? {
        guard !Task.isCancelled else { return nil }
        switch job.kind {
        case .photo:
            guard let jpeg = await GoDiveSharedMediaExport.exportPhotoContentJPEG(
                photosLocalIdentifier: job.photosLocalIdentifier
            ) else {
                log.error(
                    "Shared photo content export failed media=\(job.mediaID.uuidString, privacy: .private)"
                )
                return nil
            }
            return PreparedSharedContent(job: job, jpeg: jpeg, video: nil)
        case .video:
            guard let mp4 = await GoDiveSharedMediaExport.exportSharedVideoMP4(
                photosLocalIdentifier: job.photosLocalIdentifier,
                mediaID: job.mediaID
            ) else { return nil }
            guard !Task.isCancelled else {
                try? FileManager.default.removeItem(at: mp4.fileURL)
                return nil
            }
            return PreparedSharedContent(job: job, jpeg: nil, video: mp4)
        }
    }

    /// Uploads one prepared item and checkpoints it before returning, so a later export stall
    /// keeps items whose Storage upload already finished.
    nonisolated private static func uploadPreparedContent(
        _ prepared: PreparedSharedContent,
        ownerUID: String,
        activityID: UUID
    ) async -> Bool {
        defer { discardPreparedFile(prepared) }
        guard !Task.isCancelled else { return false }

        let job = prepared.job
        let contentURL: String?
        let contentBytes: Int?
        var width: Int?
        var height: Int?
        var durationSeconds: Double?
        let exportFingerprint: String

        if let jpeg = prepared.jpeg {
            exportFingerprint = GoDiveSharedMediaPublishState.sha256Hex(jpeg)
            contentURL = await GoDiveSharedMediaStorage.uploadTier(
                ownerUID: ownerUID,
                activityID: activityID,
                mediaID: job.mediaID,
                tier: .photo,
                data: jpeg
            )
            contentBytes = contentURL == nil ? nil : jpeg.count
            let dimensions = GoDiveSharedMediaExport.jpegDimensions(jpeg)
            width = dimensions?.width
            height = dimensions?.height
        } else if let mp4 = prepared.video {
            guard let fingerprint = GoDiveSharedMediaPublishState.sha256Hex(fileURL: mp4.fileURL) else {
                log.error(
                    "Shared video fingerprint failed media=\(job.mediaID.uuidString, privacy: .private)"
                )
                return false
            }
            exportFingerprint = fingerprint
            contentURL = await GoDiveSharedMediaStorage.uploadFile(
                ownerUID: ownerUID,
                activityID: activityID,
                mediaID: job.mediaID,
                tier: .video,
                fileURL: mp4.fileURL
            )
            contentBytes = contentURL == nil ? nil : mp4.byteCount
            width = mp4.width
            height = mp4.height
            durationSeconds = GoDiveSharedMediaLimits.maxSharedVideoDurationSeconds
        } else {
            return false
        }

        guard let contentURL else {
            log.error(
                "Shared media content upload failed media=\(job.mediaID.uuidString, privacy: .private)"
            )
            return false
        }

        let activity = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        guard var existing = GoDiveSharedMediaPublishState.record(for: job.mediaID, in: activity) else {
            return false
        }
        existing.contentURL = contentURL
        existing.contentBytes = contentBytes
        existing.width = width ?? existing.width
        existing.height = height ?? existing.height
        existing.durationSeconds = durationSeconds ?? existing.durationSeconds
        existing.exportFingerprint = exportFingerprint
        return checkpointContentItem(
            ownerUID: ownerUID,
            activityID: activityID,
            record: existing
        )
    }

    nonisolated static func patchFirestoreMediaItems(
        ownerUID: String,
        activityID: UUID,
        records: [GoDiveSharedMediaPublishState.PublishedMediaRecord]
    ) async {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard Auth.auth().currentUser?.uid == ownerUID else { return }

        let rows = records.map { $0.snapshot() }.map(GoDiveSharedDiveProjectionMapping.mediaItemFirestoreRow)
        let ref = Firestore.firestore()
            .collection("users")
            .document(ownerUID)
            .collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection)
            .document(activityID.uuidString)
        do {
            let snapshot = try await ref.getDocument()
            guard snapshot.exists else {
                log.debug("Shared media Firestore patch skipped — projection doc missing")
                return
            }
            // Do not bump `updatedAt` — content-tier URL patches after republish were
            // making every buddy Home Notification look brand-new (Kathleen flood).
            try await ref.updateData(["mediaItems": rows])
        } catch {
            log.error("Shared media Firestore patch failed: \(String(describing: error), privacy: .private)")
        }
    }

    /// After the projection doc exists, merge any content-tier URLs that landed
    /// while phase-one thumbs were still publishing.
    nonisolated static func syncFirestoreMediaItemsFromPublishStateIfProjectionExists(
        ownerUID: String,
        activityID: UUID
    ) async {
        let state = GoDiveSharedMediaPublishState.loadActivityRecord(
            ownerUID: ownerUID,
            activityID: activityID
        )
        guard !state.items.isEmpty else { return }
        await patchFirestoreMediaItems(
            ownerUID: ownerUID,
            activityID: activityID,
            records: state.items
        )
    }
}

/// A finished attempt may clear the queue slot only when it is still the attempt stored there.
/// An older attempt that ends after a newer share replaced it must not drop the upload that is still running.
enum GoDiveSharedMediaUploadQueueSlot: Sendable {
    nonisolated static func shouldRelease(storedGeneration: UInt64?, finishingGeneration: UInt64) -> Bool {
        storedGeneration == finishingGeneration
    }
}

/// Serializes background content-tier uploads per activity.
actor GoDiveSharedMediaUploadQueue {
    static let shared = GoDiveSharedMediaUploadQueue()

    private struct Slot {
        let generation: UInt64
        let task: Task<Void, Never>
    }

    private var tasks: [String: Slot] = [:]
    private var nextGeneration: UInt64 = 0

    func cancel(activityID: UUID) {
        let key = activityID.uuidString
        tasks[key]?.task.cancel()
        tasks[key] = nil
        Task { @MainActor in
            await notifyIdleStateIfNeeded()
        }
    }

    func scheduleContentPhase(
        ownerUID: String,
        activityID: UUID,
        jobs: [GoDiveSharedMediaUpload.ContentUploadJob],
        userDefaults: UserDefaults,
        userInitiated: Bool = false,
        replaceExisting: Bool = true
    ) async {
        guard !jobs.isEmpty else { return }
        let key = activityID.uuidString
        if !replaceExisting, tasks[key] != nil { return }
        nextGeneration += 1
        let generation = nextGeneration
        tasks[key]?.task.cancel()
        let task = Task {
            await GoDiveSharedMediaUpload.performContentPhase(
                ownerUID: ownerUID,
                activityID: activityID,
                jobs: jobs,
                userDefaults: userDefaults,
                attemptGeneration: generation
            )
            await GoDiveSharedMediaUploadQueue.shared.releaseTask(forKey: key, generation: generation)
        }
        tasks[key] = Slot(generation: generation, task: task)
        Task { @MainActor in
            GoDiveBuddyShareBackgroundUpload.beginBackgroundExecution()
        }
        if userInitiated {
            let allows = GoDiveSharedMediaUpload.allowsContentUpload(userDefaults: userDefaults)
            await GoDiveBuddyShareContinuedUpload.trackUserInitiatedUpload(
                ownerUID: ownerUID,
                activityID: activityID,
                jobCount: jobs.count,
                allowsContentUpload: allows
            )
        }
    }

    func pendingActivityIDs(among ids: [UUID]) -> [UUID] {
        ids.filter { tasks[$0.uuidString] != nil }
    }

    func awaitUploadFinished(for activityID: UUID) async {
        guard let uploadTask = tasks[activityID.uuidString]?.task else { return }
        await uploadTask.value
    }

    func hasPendingUpload(for activityID: UUID) -> Bool {
        tasks[activityID.uuidString] != nil
    }

    /// True when a newer content pass replaced this attempt and is still queued.
    func hasSupersedingAttempt(activityID: UUID, generation: UInt64?) -> Bool {
        guard let generation, let slot = tasks[activityID.uuidString] else { return false }
        return slot.generation != generation
    }

    func hasAnyPendingUpload() -> Bool {
        !tasks.isEmpty
    }

    /// Waits for the in-flight content-tier upload for one activity (bounded wait).
    func awaitPendingUpload(
        for activityID: UUID,
        timeoutNanoseconds: UInt64 = 180_000_000_000
    ) async {
        let key = activityID.uuidString
        guard let uploadTask = tasks[key]?.task else { return }

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await uploadTask.value
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            }
            await group.next()
            group.cancelAll()
        }
    }

    private func releaseTask(forKey key: String, generation: UInt64) {
        guard GoDiveSharedMediaUploadQueueSlot.shouldRelease(
            storedGeneration: tasks[key]?.generation,
            finishingGeneration: generation
        ) else { return }
        tasks[key] = nil
        Task { @MainActor in
            await notifyIdleStateIfNeeded()
        }
    }

    @MainActor
    private func notifyIdleStateIfNeeded() async {
        guard GoDiveFirebaseBootstrap.isConfigured,
              let ownerUID = Auth.auth().currentUser?.uid,
              let ownerProfileID = AppLaunchSessionRestorePresentation.loadPersistedProfileID()
        else { return }
        await GoDiveBuddyShareBackgroundUpload.refreshBackgroundExecutionIdleState(
            ownerProfileID: ownerProfileID,
            ownerUID: ownerUID
        )
    }
}
