import Foundation
import os
import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage
import SwiftData

/// Outcome of a full friend-share republish gate (testable without Firestore).
nonisolated enum GoDiveSharedDiveRepublishDecision: Equatable, Sendable {
    /// Settings → Share activities is off — remove all remote projections.
    case wipeAllBecauseSharingDisabled
    /// Sharing is on, but friends are unavailable / empty — do not touch remote docs.
    case skipLeavingRemoteIntact
    /// Sharing is on and friends exist — upsert owned publishable activities.
    case publishOwned
}

/// Mirrors friend-visible dive projections to Firestore for accepted friends.
enum GoDiveSharedDiveProjectionSync: Sendable {
    nonisolated private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "FriendShareSync")

    @MainActor
    static func shareOptions(userDefaults: UserDefaults = .standard) -> GoDiveSharedDiveProjectionMapping.ShareOptions {
        GoDiveSharedDiveProjectionMapping.ShareOptions(
            includeNotes: AppUserSettings.shareNotesWithFriends(userDefaults: userDefaults),
            notesText: nil,
            includeMedia: AppUserSettings.shareMediaWithFriends(userDefaults: userDefaults),
            selectedMediaIDs: []
        )
    }

    @MainActor
    static func shareOptions(
        for dive: DiveActivity,
        userDefaults: UserDefaults = .standard
    ) -> GoDiveSharedDiveProjectionMapping.ShareOptions {
        ActivityFriendShareConfiguration.shareOptions(for: dive, userDefaults: userDefaults)
    }

    @MainActor
    static func shareOptions(
        for snorkel: SnorkelActivity,
        userDefaults: UserDefaults = .standard
    ) -> GoDiveSharedDiveProjectionMapping.ShareOptions {
        ActivityFriendShareConfiguration.shareOptions(for: snorkel, userDefaults: userDefaults)
    }

    /// Whether the owner should publish projections right now.
    @MainActor
    static func shouldPublishProjections(
        userDefaults: UserDefaults = .standard,
        assumeHasFriends: Bool = false
    ) async -> Bool {
        guard AppUserSettings.shareDivesWithFriends(userDefaults: userDefaults) else { return false }
        if assumeHasFriends { return true }
        return await GoDiveFriendGraphService.hasAnyFriends()
    }

    /// Full-republish policy: wipe remote projections only when the owner turned sharing off.
    /// When sharing is on but friends are unavailable / empty, leave Firebase intact so a later
    /// upsert does not recreate existing docs as "first share" and re-notify buddies.
    nonisolated static func republishDecision(
        shareDivesWithFriendsEnabled: Bool,
        canPublishToFriends: Bool
    ) -> GoDiveSharedDiveRepublishDecision {
        if !shareDivesWithFriendsEnabled {
            return .wipeAllBecauseSharingDisabled
        }
        if !canPublishToFriends {
            return .skipLeavingRemoteIntact
        }
        return .publishOwned
    }

    @MainActor
    static func republishAllOwnedDives(
        ownerProfileID: UUID,
        modelContext: ModelContext,
        userDefaults: UserDefaults = .standard,
        assumeHasFriends: Bool = false,
        caller: String = "unknown"
    ) async {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty else { return }

        let sharingEnabled = AppUserSettings.shareDivesWithFriends(userDefaults: userDefaults)
        let canPublish = await shouldPublishProjections(
            userDefaults: userDefaults,
            assumeHasFriends: assumeHasFriends
        )
        switch republishDecision(
            shareDivesWithFriendsEnabled: sharingEnabled,
            canPublishToFriends: canPublish
        ) {
        case .wipeAllBecauseSharingDisabled:
            await deleteAllSharedDivesForCurrentUser()
            return
        case .skipLeavingRemoteIntact:
            log.notice("Friend-share republish skipped (caller=\(caller)); leaving existing sharedDives intact")
            return
        case .publishOwned:
            break
        }

        // Rebuild / CloudKit restore can lose local `friendSharePushSignalRecorded`. Re-attach it
        // from projections already viewable by buddies before any upsert can write push signals.
        await hydratePushSignalRecordedFromRemoteProjections(
            ownerUID: uid,
            ownerProfileID: ownerProfileID,
            modelContext: modelContext
        )

        let dives = (try? modelContext.fetch(FetchDescriptor<DiveActivity>()))?
            .filter { $0.ownerProfileID == ownerProfileID } ?? []

        for dive in dives {
            guard !Task.isCancelled else { return }
            if ActivityFriendShareConfiguration.shouldPublish(dive: dive, userDefaults: userDefaults) {
                _ = await upsertDive(
                    dive,
                    ownerUID: uid,
                    options: shareOptions(for: dive, userDefaults: userDefaults),
                    modelContext: modelContext,
                    bumpUpdatedAt: false
                )
            } else {
                await deleteDiveProjection(diveID: dive.id)
            }
            // Let hit-testing breathe between MainActor projection writes.
            await Task.yield()
        }

        let snorkels = (try? modelContext.fetch(FetchDescriptor<SnorkelActivity>()))?
            .filter { $0.ownerProfileID == ownerProfileID } ?? []
        for snorkel in snorkels {
            guard !Task.isCancelled else { return }
            if ActivityFriendShareConfiguration.shouldPublish(snorkel: snorkel, userDefaults: userDefaults) {
                _ = await upsertSnorkel(
                    snorkel,
                    ownerUID: uid,
                    options: shareOptions(for: snorkel, userDefaults: userDefaults),
                    modelContext: modelContext,
                    bumpUpdatedAt: false
                )
            } else {
                await deleteDiveProjection(diveID: snorkel.id)
            }
            await Task.yield()
        }
    }

    @MainActor
    static func upsertDive(
        _ dive: DiveActivity,
        ownerUID: String? = nil,
        options: GoDiveSharedDiveProjectionMapping.ShareOptions? = nil,
        modelContext: ModelContext,
        bumpUpdatedAt: Bool = true,
        uploadsMedia: Bool = true
    ) async -> Bool {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return false }
        guard let uid = ownerUID ?? Auth.auth().currentUser?.uid, !uid.isEmpty else { return false }

        guard ActivityFriendShareConfiguration.shouldPublish(dive: dive) else {
            await deleteDiveProjection(diveID: dive.id, ownerUID: uid)
            return true
        }

        guard await shouldPublishProjections() else { return false }

        let shareOptions = options ?? shareOptions(for: dive)
        for photo in dive.mediaPhotos {
            DiveMediaLibraryIdentifierRepair.resolveLocalIdentifierIfNeeded(
                for: photo,
                modelContext: modelContext
            )
        }
        var mediaItems: [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot] = []
        if shareOptions.includeMedia {
            if uploadsMedia {
                mediaItems = await GoDiveSharedMediaUpload.uploadMediaItems(
                    activityID: dive.id,
                    on: dive,
                    ownerUID: uid,
                    selectedMediaIDs: shareOptions.selectedMediaIDs,
                    restrictsToExplicitSelection: shareOptions.restrictsMediaToExplicitSelection
                )
            } else {
                mediaItems = GoDiveSharedMediaPublishState.loadActivity(
                    ownerUID: uid,
                    activityID: dive.id
                ).items.map { $0.snapshot() }
            }
        } else {
            await GoDiveSharedMediaUpload.clearActivityMedia(ownerUID: uid, activityID: dive.id)
        }

        let snapshot = await makeSnapshot(
            from: dive,
            mediaItems: mediaItems,
            modelContext: modelContext
        )
        var fields = GoDiveSharedDiveProjectionMapping.projectionFields(
            from: snapshot,
            options: shareOptions
        )
        applyEmptySightingsDelete(to: &fields, hasSightings: !snapshot.sightings.isEmpty)
        applyOptOutFieldDeletes(to: &fields, options: shareOptions)

        let projectionRef = Firestore.firestore()
            .collection("users")
            .document(uid)
            .collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection)
            .document(dive.id.uuidString)

        do {
            let existingProjection = try await projectionRef.getDocument()
            GoDiveSharedDiveProjectionMapping.applyShareTimestampPolicy(
                to: &fields,
                projectionAlreadyExists: existingProjection.exists,
                bumpUpdatedAt: bumpUpdatedAt,
                existingData: existingProjection.data(),
                activityStartTime: dive.startTime
            )
            ActivityGroupOptOutStore.applyFirestoreFlag(to: &fields, activityID: dive.id.uuidString)
            try await projectionRef.setData(fields, merge: true)
            await GoDiveSharedMediaUpload.syncFirestoreMediaItemsFromPublishStateIfProjectionExists(
                ownerUID: uid,
                activityID: dive.id
            )
            markPushSignalRecordedIfNeeded(
                activityAlreadySharedRemotely: existingProjection.exists,
                activity: dive,
                modelContext: modelContext
            )
            // One push per activity: only on first projection create, and never again after
            // a signal was recorded (media/notes republishes must not re-notify).
            if GoDiveBuddyActivityPushSignalSync.shouldRecordPushSignal(
                projectionAlreadyExisted: existingProjection.exists,
                pushSignalAlreadyRecorded: dive.friendSharePushSignalRecorded
            ) {
                let recorded = await GoDiveBuddyActivityPushSignalSync.recordFirstShareIfNeeded(
                    ownerUID: uid,
                    activityID: dive.id,
                    activityKind: snapshot.activityKind,
                    startTime: dive.startTime,
                    taggedBuddies: GoDiveSharedDiveProjectionMapping.taggedBuddiesFirestoreRows(
                        from: snapshot.taggedBuddies
                    )
                )
                if recorded {
                    dive.friendSharePushSignalRecorded = true
                    try? modelContext.save()
                }
            }
            return true
        } catch {
            GoDiveSecurityEvent.record(.friendShareSyncFailed, detail: "upsert")
            log.error("Shared dive upsert failed: \(String(describing: error), privacy: .private)")
            return false
        }
    }

    @MainActor
    static func upsertSnorkel(
        _ snorkel: SnorkelActivity,
        ownerUID: String? = nil,
        options: GoDiveSharedDiveProjectionMapping.ShareOptions? = nil,
        modelContext: ModelContext,
        bumpUpdatedAt: Bool = true,
        uploadsMedia: Bool = true
    ) async -> Bool {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return false }
        guard let uid = ownerUID ?? Auth.auth().currentUser?.uid, !uid.isEmpty else { return false }

        guard ActivityFriendShareConfiguration.shouldPublish(snorkel: snorkel) else {
            await deleteDiveProjection(diveID: snorkel.id, ownerUID: uid)
            return true
        }

        guard await shouldPublishProjections() else { return false }

        let shareOptions = options ?? shareOptions(for: snorkel)
        for photo in snorkel.mediaPhotos {
            SnorkelMediaLibraryIdentifierRepair.resolveLocalIdentifierIfNeeded(
                for: photo,
                modelContext: modelContext
            )
        }
        var mediaItems: [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot] = []
        if shareOptions.includeMedia {
            if uploadsMedia {
                mediaItems = await GoDiveSharedMediaUpload.uploadMediaItems(
                    activityID: snorkel.id,
                    on: snorkel,
                    ownerUID: uid,
                    selectedMediaIDs: shareOptions.selectedMediaIDs,
                    restrictsToExplicitSelection: shareOptions.restrictsMediaToExplicitSelection
                )
            } else {
                mediaItems = GoDiveSharedMediaPublishState.loadActivity(
                    ownerUID: uid,
                    activityID: snorkel.id
                ).items.map { $0.snapshot() }
            }
        } else {
            await GoDiveSharedMediaUpload.clearActivityMedia(ownerUID: uid, activityID: snorkel.id)
        }

        let snapshot = await makeSnorkelSnapshot(
            from: snorkel,
            mediaItems: mediaItems,
            modelContext: modelContext
        )
        var fields = GoDiveSharedDiveProjectionMapping.projectionFields(
            from: snapshot,
            options: shareOptions
        )
        applyEmptySightingsDelete(to: &fields, hasSightings: !snapshot.sightings.isEmpty)
        applyOptOutFieldDeletes(to: &fields, options: shareOptions)

        let projectionRef = Firestore.firestore()
            .collection("users")
            .document(uid)
            .collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection)
            .document(snorkel.id.uuidString)

        do {
            let existingProjection = try await projectionRef.getDocument()
            GoDiveSharedDiveProjectionMapping.applyShareTimestampPolicy(
                to: &fields,
                projectionAlreadyExists: existingProjection.exists,
                bumpUpdatedAt: bumpUpdatedAt,
                existingData: existingProjection.data(),
                activityStartTime: snorkel.startTime
            )
            ActivityGroupOptOutStore.applyFirestoreFlag(to: &fields, activityID: snorkel.id.uuidString)
            try await projectionRef.setData(fields, merge: true)
            await GoDiveSharedMediaUpload.syncFirestoreMediaItemsFromPublishStateIfProjectionExists(
                ownerUID: uid,
                activityID: snorkel.id
            )
            markPushSignalRecordedIfNeeded(
                activityAlreadySharedRemotely: existingProjection.exists,
                activity: snorkel,
                modelContext: modelContext
            )
            if GoDiveBuddyActivityPushSignalSync.shouldRecordPushSignal(
                projectionAlreadyExisted: existingProjection.exists,
                pushSignalAlreadyRecorded: snorkel.friendSharePushSignalRecorded
            ) {
                let recorded = await GoDiveBuddyActivityPushSignalSync.recordFirstShareIfNeeded(
                    ownerUID: uid,
                    activityID: snorkel.id,
                    activityKind: snapshot.activityKind,
                    startTime: snorkel.startTime,
                    taggedBuddies: GoDiveSharedDiveProjectionMapping.taggedBuddiesFirestoreRows(
                        from: snapshot.taggedBuddies
                    )
                )
                if recorded {
                    snorkel.friendSharePushSignalRecorded = true
                    try? modelContext.save()
                }
            }
            return true
        } catch {
            GoDiveSecurityEvent.record(.friendShareSyncFailed, detail: "upsertSnorkel")
            log.error("Shared snorkel upsert failed: \(String(describing: error), privacy: .private)")
            return false
        }
    }

    @MainActor
    static func deleteActivityProjection(activityID: UUID) async {
        await deleteDiveProjection(diveID: activityID)
    }

    @MainActor
    static func deleteDiveProjection(diveID: UUID, ownerUID: String? = nil) async {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let uid = ownerUID ?? Auth.auth().currentUser?.uid, !uid.isEmpty else { return }

        await GoDiveSharedMediaUpload.clearActivityMedia(ownerUID: uid, activityID: diveID)

        do {
            let activityRef = Firestore.firestore()
                .collection("users")
                .document(uid)
                .collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection)
                .document(diveID.uuidString)
            await GoDiveSharedActivityLikeSync.deleteAllLikes(for: activityRef)
            await GoDiveSharedActivityCommentSync.deleteAllComments(for: activityRef)
            try await activityRef.delete()
            await GoDiveBuddyActivityPushSignalSync.deleteSignal(
                ownerUID: uid,
                activityID: diveID
            )
        } catch {
            log.error("Shared dive delete failed: \(String(describing: error), privacy: .private)")
        }
    }

    @MainActor
    static func deleteAllSharedDivesForCurrentUser() async {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty else { return }
        let db = Firestore.firestore()
        do {
            let snap = try await db.collection("users").document(uid)
                .collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection)
                .getDocuments()
            for doc in snap.documents {
                await GoDiveSharedActivityLikeSync.deleteAllLikes(for: doc.reference)
                await GoDiveSharedActivityCommentSync.deleteAllComments(for: doc.reference)
                try await doc.reference.delete()
            }
            await GoDiveSharedMediaStorage.deleteAllForOwner(ownerUID: uid)
            GoDiveSharedMediaPublishState.clearOwner(ownerUID: uid)
        } catch {
            log.error("Shared dives wipe failed: \(String(describing: error), privacy: .private)")
        }
    }

    @MainActor
    static func fetchBuddyFeedSnapshot(
        modelContext: ModelContext? = nil
    ) async -> (
        friends: [GoDiveFriendGraphService.FriendEdge],
        rows: [LogbookBuddyFeedPresentation.Row]
    ) {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return ([], []) }
        guard Auth.auth().currentUser != nil else { return ([], []) }

        let friends: [GoDiveFriendGraphService.FriendEdge]
        do {
            friends = try await GoDiveFriendGraphService.listFriendEdges()
        } catch {
            log.error("Buddy feed friend list failed: \(String(describing: error), privacy: .private)")
            return ([], [])
        }

        var divesByFriendUID: [String: [GoDiveSharedDiveProjectionMapping.FriendVisibleDive]] = [:]
        divesByFriendUID.reserveCapacity(friends.count)
        await withTaskGroup(of: (String, [GoDiveSharedDiveProjectionMapping.FriendVisibleDive]).self) { group in
            for friend in friends {
                let friendUID = friend.friendUID
                group.addTask {
                    // Catalog resolve happens once below after merge (not per-friend).
                    let dives = await fetchFriendSharedDives(friendUID: friendUID)
                    return (friendUID, dives)
                }
            }
            for await (uid, dives) in group {
                divesByFriendUID[uid] = dives
            }
        }
        let baseRows = LogbookBuddyFeedPresentation.rows(
            friends: friends,
            divesByFriendUID: divesByFriendUID
        )
        let likedRowIDs = await GoDiveSharedActivityLikeSync.likedRowIDsForCurrentUser(among: baseRows)
        let likedRows = LogbookBuddyFeedPresentation.enrichingRows(baseRows, likedRowIDs: likedRowIDs)
        let commonNameByUUID = modelContext.map {
            MarineLifeSpeciesResolver.commonNameByUUID(modelContext: $0)
        } ?? [:]
        let scientificNameByUUID = modelContext.map {
            MarineLifeSpeciesResolver.scientificNameByUUID(modelContext: $0)
        } ?? [:]
        let rows = LogbookBuddyFeedPresentation.resolvingSightingDisplayNames(
            rows: likedRows,
            commonNameByUUID: commonNameByUUID,
            scientificNameByUUID: scientificNameByUUID
        )
        return (friends, rows)
    }

    @MainActor
    static func fetchBuddyFeedRows(modelContext: ModelContext? = nil) async -> [LogbookBuddyFeedPresentation.Row] {
        await fetchBuddyFeedSnapshot(modelContext: modelContext).rows
    }

    nonisolated static func fetchFriendSharedDive(
        friendUID: String,
        diveDocumentID: String
    ) async -> GoDiveSharedDiveProjectionMapping.FriendVisibleDive? {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return nil }
        guard Auth.auth().currentUser != nil else { return nil }
        let trimmedUID = friendUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDiveID = diveDocumentID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUID.isEmpty, !trimmedDiveID.isEmpty else { return nil }

        do {
            let doc = try await Firestore.firestore()
                .collection("users")
                .document(trimmedUID)
                .collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection)
                .document(trimmedDiveID)
                .getDocument()
            guard doc.exists, let data = doc.data() else { return nil }
            return GoDiveSharedDiveProjectionMapping.parseFriendVisibleDive(
                id: doc.documentID,
                data: data
            )
        } catch {
            log.error("Friend shared dive fetch failed: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    nonisolated static func fetchFriendSharedDives(friendUID: String) async -> [GoDiveSharedDiveProjectionMapping.FriendVisibleDive] {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return [] }
        guard Auth.auth().currentUser != nil else { return [] }
        let trimmed = friendUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        do {
            let snap = try await Firestore.firestore()
                .collection("users")
                .document(trimmed)
                .collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection)
                .order(by: "startTime", descending: true)
                .getDocuments()
            let dives = snap.documents.map {
                GoDiveSharedDiveProjectionMapping.parseFriendVisibleDive(id: $0.documentID, data: $0.data())
            }
            return LogbookBuddyFeedPresentation.sortFriendVisibleDivesNewestFirst(dives)
        } catch {
            log.error("Friend shared dives fetch failed: \(String(describing: error), privacy: .private)")
            return []
        }
    }

    /// Resolves slug sighting names using the viewer’s local Field Guide catalog.
    @MainActor
    static func resolvingSightingDisplayNames(
        _ dive: GoDiveSharedDiveProjectionMapping.FriendVisibleDive,
        modelContext: ModelContext
    ) -> GoDiveSharedDiveProjectionMapping.FriendVisibleDive {
        GoDiveSharedDiveProjectionMapping.withResolvedSightingNames(
            dive,
            commonNameByUUID: MarineLifeSpeciesResolver.commonNameByUUID(modelContext: modelContext),
            scientificNameByUUID: MarineLifeSpeciesResolver.scientificNameByUUID(modelContext: modelContext)
        )
    }

    @MainActor
    static func resolvingSightingDisplayNames(
        _ dives: [GoDiveSharedDiveProjectionMapping.FriendVisibleDive],
        modelContext: ModelContext
    ) -> [GoDiveSharedDiveProjectionMapping.FriendVisibleDive] {
        GoDiveSharedDiveProjectionMapping.withResolvedSightingNames(
            dives,
            commonNameByUUID: MarineLifeSpeciesResolver.commonNameByUUID(modelContext: modelContext),
            scientificNameByUUID: MarineLifeSpeciesResolver.scientificNameByUUID(modelContext: modelContext)
        )
    }

    /// Cached media URLs first so the activity document can land before photo export. `uploadsMedia` runs the export.
    @MainActor
    private static func tripActivityMediaItems(
        activityID: UUID,
        ownerUID: String,
        options: GoDiveSharedDiveProjectionMapping.ShareOptions,
        uploadsMedia: Bool,
        repair: () -> Void,
        upload: () async -> [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot]
    ) async -> [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot] {
        guard options.includeMedia else { return [] }
        if uploadsMedia {
            repair()
            return await upload()
        }
        return GoDiveSharedMediaPublishState.loadActivity(
            ownerUID: ownerUID,
            activityID: activityID
        ).items.map { $0.snapshot() }
    }

    /// Trip-scoped projection: media included, notes omitted. Does not write `sharedDives` or send a push.
    @MainActor
    static func tripActivityShareFields(
        from dive: DiveActivity,
        ownerUID: String,
        modelContext: ModelContext,
        uploadsMedia: Bool = true
    ) async -> [String: Any] {
        let options = TripActivitySharePresentation.shareOptions()
        let mediaItems = await tripActivityMediaItems(
            activityID: dive.id,
            ownerUID: ownerUID,
            options: options,
            uploadsMedia: uploadsMedia,
            repair: {
                for photo in dive.mediaPhotos {
                    DiveMediaLibraryIdentifierRepair.resolveLocalIdentifierIfNeeded(
                        for: photo,
                        modelContext: modelContext
                    )
                }
            },
            upload: {
                await GoDiveSharedMediaUpload.uploadMediaItems(
                    activityID: dive.id,
                    on: dive,
                    ownerUID: ownerUID,
                    selectedMediaIDs: options.selectedMediaIDs,
                    restrictsToExplicitSelection: options.restrictsMediaToExplicitSelection
                )
            }
        )
        let snapshot = await makeSnapshot(
            from: dive,
            mediaItems: mediaItems,
            modelContext: modelContext
        )
        var fields = GoDiveSharedDiveProjectionMapping.projectionFields(
            from: snapshot,
            options: options
        )
        applyEmptySightingsDelete(to: &fields, hasSightings: !snapshot.sightings.isEmpty)
        applyOptOutFieldDeletes(to: &fields, options: options)
        ActivityGroupOptOutStore.applyFirestoreFlag(to: &fields, activityID: dive.id.uuidString)
        return fields
    }

    @MainActor
    static func tripActivityShareFields(
        from snorkel: SnorkelActivity,
        ownerUID: String,
        modelContext: ModelContext,
        uploadsMedia: Bool = true
    ) async -> [String: Any] {
        let options = TripActivitySharePresentation.shareOptions()
        let mediaItems = await tripActivityMediaItems(
            activityID: snorkel.id,
            ownerUID: ownerUID,
            options: options,
            uploadsMedia: uploadsMedia,
            repair: {
                for photo in snorkel.mediaPhotos {
                    SnorkelMediaLibraryIdentifierRepair.resolveLocalIdentifierIfNeeded(
                        for: photo,
                        modelContext: modelContext
                    )
                }
            },
            upload: {
                await GoDiveSharedMediaUpload.uploadMediaItems(
                    activityID: snorkel.id,
                    on: snorkel,
                    ownerUID: ownerUID,
                    selectedMediaIDs: options.selectedMediaIDs,
                    restrictsToExplicitSelection: options.restrictsMediaToExplicitSelection
                )
            }
        )
        let snapshot = await makeSnorkelSnapshot(
            from: snorkel,
            mediaItems: mediaItems,
            modelContext: modelContext
        )
        var fields = GoDiveSharedDiveProjectionMapping.projectionFields(
            from: snapshot,
            options: options
        )
        applyEmptySightingsDelete(to: &fields, hasSightings: !snapshot.sightings.isEmpty)
        applyOptOutFieldDeletes(to: &fields, options: options)
        ActivityGroupOptOutStore.applyFirestoreFlag(to: &fields, activityID: snorkel.id.uuidString)
        return fields
    }

    @MainActor
    private static func makeSnapshot(
        from dive: DiveActivity,
        mediaItems: [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot],
        modelContext: ModelContext
    ) async -> GoDiveSharedDiveProjectionMapping.DiveSnapshot {
        let tagNames = dive.activityTags.map(\.name).filter { !$0.isEmpty }
        let buddies: [GoDiveSharedDiveProjectionMapping.TaggedBuddySnapshot] = dive.buddies.compactMap { tag in
            guard let buddy = tag.buddy else { return nil }
            let name = buddy.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return .init(displayName: name, firebaseUID: buddy.linkedFirebaseUID)
        }
        let commonNameByUUID = MarineLifeSpeciesResolver.commonNameByUUID(modelContext: modelContext)
        let scientificNameByUUID = MarineLifeSpeciesResolver.scientificNameByUUID(modelContext: modelContext)
        let sightings = GoDiveSharedDiveProjectionMapping.sightingSnapshotsForShare(
            marineLifeUUIDs: dive.marineLifeSightings.map(\.marineLifeUUID),
            commonNameByUUID: commonNameByUUID,
            scientificNameByUUID: scientificNameByUUID
        )
        let equipment = dive.equipmentList?.entries.compactMap { entry -> String? in
            guard let item = entry.equipment else { return nil }
            let manufacturer = item.manufacturer.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = item.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = [manufacturer, model].filter { !$0.isEmpty }.joined(separator: " ")
            return label.isEmpty ? nil : label
        } ?? []

        let place = regionCountryFields(
            linkedSite: dive.resolvedLinkedSite,
            locationName: dive.locationName
        )
        let sharedMediaIDs = Set(mediaItems.map(\.mediaID))
        let mediaBuddyTags = projectionMediaBuddyTags(
            from: dive.mediaBuddyTags,
            sharedMediaIDs: sharedMediaIDs
        )

        return GoDiveSharedDiveProjectionMapping.DiveSnapshot(
            id: dive.id,
            activityKind: .scubaDive,
            startTime: dive.startTime,
            timeZoneOffsetSeconds: dive.timeZoneOffsetSeconds,
            durationMinutes: dive.durationMinutes,
            maxDepthMeters: dive.maxDepthMeters,
            averageDepthMeters: dive.averageDepthMeters,
            bottomTimeSeconds: dive.bottomTimeSeconds,
            diveNumber: dive.diveNumber,
            waterTempAvgCelsius: dive.waterTempAvgCelsius,
            waterTempMinCelsius: dive.waterTempMinCelsius,
            waterTempMaxCelsius: dive.waterTempMaxCelsius,
            siteName: dive.siteName,
            locationName: dive.locationName,
            region: place.region,
            country: place.country,
            swimDistanceMeters: nil,
            entryLatitude: dive.entryLatitude,
            entryLongitude: dive.entryLongitude,
            notes: dive.notes,
            diveCurrentStrengthRaw: dive.diveCurrentStrengthRaw,
            surfaceCondition: dive.surfaceCondition,
            entryType: dive.entryType,
            diveVisibilityRaw: dive.diveVisibilityRaw,
            diveOperatorName: dive.diveOperatorName,
            diveMasterName: dive.diveMasterName,
            diveWaterTypeRaw: dive.diveWaterTypeRaw,
            diverWeightKilograms: dive.diverWeightKilograms,
            tankMaterial: dive.tankMaterial,
            tankVolumeDescription: dive.tankVolumeDescription,
            tankPressureStartPSI: dive.tankPressureStartPSI,
            tankPressureEndPSI: dive.tankPressureEndPSI,
            gasType: dive.gasType,
            oxygenMix: dive.oxygenMix,
            avgSAC: dive.avgSAC,
            avgRMV: dive.avgRMV,
            activityTagNames: tagNames,
            sightings: sightings,
            taggedBuddies: buddies,
            equipmentSummary: equipment,
            profileTrackData: await resolvedProfileTrackData(for: dive, modelContext: modelContext),
            swimTrackData: nil,
            mediaItems: mediaItems,
            mediaBuddyTags: mediaBuddyTags,
            mediaPreviews: [],
            featuredMediaPhotoID: DiveActivityMediaPresentation.featuredPhotoID(on: dive)?.uuidString
        )
    }

    @MainActor
    private static func makeSnorkelSnapshot(
        from snorkel: SnorkelActivity,
        mediaItems: [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot],
        modelContext: ModelContext
    ) async -> GoDiveSharedDiveProjectionMapping.DiveSnapshot {
        let place = regionCountryFields(
            linkedSite: snorkel.resolvedLinkedSite,
            locationName: snorkel.locationName
        )
        let sharedMediaIDs = Set(mediaItems.map(\.mediaID))
        let mediaBuddyTags = projectionMediaBuddyTags(
            from: snorkel.mediaBuddyTags,
            sharedMediaIDs: sharedMediaIDs
        )
        let commonNameByUUID = MarineLifeSpeciesResolver.commonNameByUUID(modelContext: modelContext)
        let scientificNameByUUID = MarineLifeSpeciesResolver.scientificNameByUUID(modelContext: modelContext)
        let sightings = GoDiveSharedDiveProjectionMapping.sightingSnapshotsForShare(
            marineLifeUUIDs: snorkel.marineLifeSightings.map(\.marineLifeUUID),
            commonNameByUUID: commonNameByUUID,
            scientificNameByUUID: scientificNameByUUID
        )

        return GoDiveSharedDiveProjectionMapping.DiveSnapshot(
            id: snorkel.id,
            activityKind: .snorkel,
            startTime: snorkel.startTime,
            timeZoneOffsetSeconds: snorkel.timeZoneOffsetSeconds,
            durationMinutes: snorkel.durationMinutes,
            maxDepthMeters: snorkel.maxDepthMeters ?? 0,
            averageDepthMeters: nil,
            bottomTimeSeconds: nil,
            diveNumber: nil,
            waterTempAvgCelsius: snorkel.avgTemperatureCelsius,
            waterTempMinCelsius: nil,
            waterTempMaxCelsius: nil,
            siteName: snorkel.siteName,
            locationName: snorkel.locationName,
            region: place.region,
            country: place.country,
            swimDistanceMeters: snorkel.swimDistanceMeters,
            entryLatitude: snorkel.entryLatitude,
            entryLongitude: snorkel.entryLongitude,
            notes: snorkel.notes,
            diveCurrentStrengthRaw: nil,
            surfaceCondition: nil,
            entryType: nil,
            diveVisibilityRaw: nil,
            diveOperatorName: nil,
            diveMasterName: nil,
            diveWaterTypeRaw: nil,
            diverWeightKilograms: nil,
            tankMaterial: nil,
            tankVolumeDescription: nil,
            tankPressureStartPSI: nil,
            tankPressureEndPSI: nil,
            gasType: nil,
            oxygenMix: nil,
            avgSAC: nil,
            avgRMV: nil,
            activityTagNames: [],
            sightings: sightings,
            taggedBuddies: [],
            equipmentSummary: [],
            profileTrackData: nil,
            swimTrackData: await resolvedSwimTrackData(for: snorkel, modelContext: modelContext),
            mediaItems: mediaItems,
            mediaBuddyTags: mediaBuddyTags,
            mediaPreviews: [],
            featuredMediaPhotoID: SnorkelActivityMediaPresentation.featuredPhotoID(on: snorkel)?.uuidString
        )
    }

    /// Loads samples and LZFSE-encodes on a background SwiftData context, then applies the blob on main.
    @MainActor
    private static func ensureProfileTrackBlob(
        for dive: DiveActivity,
        modelContext: ModelContext
    ) async {
        if let existing = dive.profileTrackData, !existing.isEmpty {
            return
        }
        let encoded = await DiveProfilePointStore.encodeMissingTrackBlobForSharing(
            activityID: dive.id,
            container: modelContext.container
        )
        guard let encoded, !encoded.isEmpty else { return }
        if dive.profileTrackData == nil || dive.profileTrackData?.isEmpty == true {
            dive.profileTrackData = encoded
        }
    }

    @MainActor
    private static func resolvedProfileTrackData(
        for dive: DiveActivity,
        modelContext: ModelContext
    ) async -> Data? {
        await ensureProfileTrackBlob(for: dive, modelContext: modelContext)
        return dive.profileTrackData
    }

    /// Loads samples and LZFSE-encodes on a background SwiftData context, then applies the blob on main.
    @MainActor
    private static func ensureSwimTrackBlob(
        for snorkel: SnorkelActivity,
        modelContext: ModelContext
    ) async {
        if let existing = snorkel.swimTrackData, !existing.isEmpty {
            return
        }
        let encoded = await SnorkelProfilePointStore.encodeMissingTrackBlobForSharing(
            activityID: snorkel.id,
            container: modelContext.container
        )
        guard let encoded, !encoded.isEmpty else { return }
        if snorkel.swimTrackData == nil || snorkel.swimTrackData?.isEmpty == true {
            snorkel.swimTrackData = encoded
        }
    }

    @MainActor
    private static func resolvedSwimTrackData(
        for snorkel: SnorkelActivity,
        modelContext: ModelContext
    ) async -> Data? {
        await ensureSwimTrackBlob(for: snorkel, modelContext: modelContext)
        return snorkel.swimTrackData
    }

    @MainActor
    private static func projectionMediaBuddyTags(
        from tags: [DiveMediaBuddyTag],
        sharedMediaIDs: Set<String>
    ) -> [GoDiveSharedDiveProjectionMapping.MediaBuddyTagSnapshot] {
        var seen = Set<String>()
        return tags.compactMap { tag -> GoDiveSharedDiveProjectionMapping.MediaBuddyTagSnapshot? in
            guard let mediaPhotoID = tag.mediaPhotoID,
                  sharedMediaIDs.contains(mediaPhotoID.uuidString),
                  let buddy = tag.buddy
            else { return nil }
            let name = buddy.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let dedupeKey = "\(mediaPhotoID.uuidString)|\(name)"
            guard seen.insert(dedupeKey).inserted else { return nil }
            return GoDiveSharedDiveProjectionMapping.MediaBuddyTagSnapshot(
                mediaID: mediaPhotoID.uuidString,
                displayName: name,
                firebaseUID: buddy.linkedFirebaseUID
            )
        }
    }

    @MainActor
    private static func regionCountryFields(
        linkedSite: DiveLinkedSiteResolver.ResolvedSite?,
        locationName: String?
    ) -> (region: String?, country: String?) {
        if let linkedSite {
            let region = linkedSite.region.trimmingCharacters(in: .whitespacesAndNewlines)
            let country = linkedSite.country.trimmingCharacters(in: .whitespacesAndNewlines)
            if !region.isEmpty || !country.isEmpty {
                return (
                    region.isEmpty ? nil : region,
                    country.isEmpty ? nil : country
                )
            }
        }
        let fields = DiveImportedLocationParsing.placeFields(fromLocationName: locationName)
        let region = fields.region.trimmingCharacters(in: .whitespacesAndNewlines)
        let country = DiveSiteCountryPresentation.canonicalDisplayName(
            for: fields.country.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        return (
            region.isEmpty ? nil : region,
            country.isEmpty ? nil : country
        )
    }

    /// Merge writes omit an empty `sightings` array, which would leave removed species on the shared doc.
    nonisolated static func applyEmptySightingsDelete(
        to fields: inout [String: Any],
        hasSightings: Bool
    ) {
        if !hasSightings {
            fields["sightings"] = FieldValue.delete()
        }
    }

    nonisolated static func applyOptOutFieldDeletes(
        to fields: inout [String: Any],
        options: GoDiveSharedDiveProjectionMapping.ShareOptions
    ) {
        if !options.includeNotes {
            fields["notes"] = FieldValue.delete()
        }
        if !options.includeMedia {
            fields["mediaItems"] = FieldValue.delete()
            fields["featuredMediaId"] = FieldValue.delete()
            fields["mediaPreviews"] = FieldValue.delete()
            fields["featuredMediaPhotoId"] = FieldValue.delete()
        }
    }

    /// Marks local activities as already push-signaled when a Firebase projection already exists.
    nonisolated static func activityIDsNeedingPushSignalHydration(
        remoteProjectionIDs: Set<UUID>,
        localActivities: [(id: UUID, pushSignalAlreadyRecorded: Bool)]
    ) -> Set<UUID> {
        Set(
            localActivities.compactMap { activity in
                guard !activity.pushSignalAlreadyRecorded,
                      remoteProjectionIDs.contains(activity.id)
                else { return nil }
                return activity.id
            }
        )
    }

    @MainActor
    private static func hydratePushSignalRecordedFromRemoteProjections(
        ownerUID: String,
        ownerProfileID: UUID,
        modelContext: ModelContext
    ) async {
        let remoteIDs = await fetchOwnedSharedDiveDocumentIDs(ownerUID: ownerUID)
        guard !remoteIDs.isEmpty else { return }

        let dives = (try? modelContext.fetch(FetchDescriptor<DiveActivity>()))?
            .filter { $0.ownerProfileID == ownerProfileID } ?? []
        let snorkels = (try? modelContext.fetch(FetchDescriptor<SnorkelActivity>()))?
            .filter { $0.ownerProfileID == ownerProfileID } ?? []

        let needingHydration = activityIDsNeedingPushSignalHydration(
            remoteProjectionIDs: remoteIDs,
            localActivities:
                dives.map { ($0.id, $0.friendSharePushSignalRecorded) }
                + snorkels.map { ($0.id, $0.friendSharePushSignalRecorded) }
        )
        guard !needingHydration.isEmpty else { return }

        var didChange = false
        for dive in dives where needingHydration.contains(dive.id) {
            dive.friendSharePushSignalRecorded = true
            didChange = true
        }
        for snorkel in snorkels where needingHydration.contains(snorkel.id) {
            snorkel.friendSharePushSignalRecorded = true
            didChange = true
        }
        if didChange {
            try? modelContext.save()
            log.notice("Hydrated friend-share push flags from existing sharedDives")
        }
    }

    @MainActor
    private static func fetchOwnedSharedDiveDocumentIDs(ownerUID: String) async -> Set<UUID> {
        do {
            let snap = try await Firestore.firestore()
                .collection("users")
                .document(ownerUID)
                .collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection)
                .getDocuments()
            return Set(snap.documents.compactMap { UUID(uuidString: $0.documentID) })
        } catch {
            log.error(
                "Owned sharedDives ID fetch failed: \(String(describing: error), privacy: .private)"
            )
            return []
        }
    }

    @MainActor
    private static func markPushSignalRecordedIfNeeded(
        activityAlreadySharedRemotely: Bool,
        activity dive: DiveActivity,
        modelContext: ModelContext
    ) {
        guard activityAlreadySharedRemotely, !dive.friendSharePushSignalRecorded else { return }
        dive.friendSharePushSignalRecorded = true
        try? modelContext.save()
    }

    @MainActor
    private static func markPushSignalRecordedIfNeeded(
        activityAlreadySharedRemotely: Bool,
        activity snorkel: SnorkelActivity,
        modelContext: ModelContext
    ) {
        guard activityAlreadySharedRemotely, !snorkel.friendSharePushSignalRecorded else { return }
        snorkel.friendSharePushSignalRecorded = true
        try? modelContext.save()
    }
}
