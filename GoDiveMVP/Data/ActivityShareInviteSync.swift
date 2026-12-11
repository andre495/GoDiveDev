import FirebaseAuth
import FirebaseFirestore
import Foundation
import os
import SwiftData

extension Notification.Name {
    static let activityShareInvitesDidChange = Notification.Name("GoDiveActivityShareInvitesDidChange")
}

/// Sends and accepts “share with a buddy who did not record” invites.
enum ActivityShareInviteSync {
    nonisolated private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "ActivityShareInvite")

    enum SendFailure: Error {
        case unavailable
        case notFriends
    }

    @MainActor
    static func send(
        dive: DiveActivity,
        recipientUID: String,
        shareNotes: Bool,
        shareMedia: Bool,
        sharerDisplayName: String?,
        modelContext: ModelContext
    ) async throws {
        let payload = await payload(
            from: dive,
            shareNotes: shareNotes,
            shareMedia: shareMedia,
            modelContext: modelContext
        )
        try await send(payload: payload, recipientUID: recipientUID, sharerDisplayName: sharerDisplayName)
    }

    @MainActor
    static func send(
        snorkel: SnorkelActivity,
        recipientUID: String,
        shareNotes: Bool,
        shareMedia: Bool,
        sharerDisplayName: String?,
        modelContext: ModelContext
    ) async throws {
        let payload = await payload(
            from: snorkel,
            shareNotes: shareNotes,
            shareMedia: shareMedia,
            modelContext: modelContext
        )
        try await send(payload: payload, recipientUID: recipientUID, sharerDisplayName: sharerDisplayName)
    }

    @MainActor
    static func accept(
        invite: ActivityShareInviteMapping.InviteSnapshot,
        owner: UserProfile,
        modelContext: ModelContext
    ) async throws -> UUID {
        let activityID = try ActivityShareInviteMaterializer.accept(
            invite: invite,
            owner: owner,
            modelContext: modelContext
        )
        try await updateStatus(inviteID: invite.inviteID, status: .accepted)
        NotificationCenter.default.post(name: .activityShareInvitesDidChange, object: nil)
        return activityID
    }

    @MainActor
    static func decline(inviteID: String) async throws {
        try await updateStatus(inviteID: inviteID, status: .declined)
        NotificationCenter.default.post(name: .activityShareInvitesDidChange, object: nil)
    }

    nonisolated static func fetchIncomingInvites(recipientUID: String) async -> [ActivityShareInviteMapping.InviteSnapshot] {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return [] }
        do {
            let snap = try await Firestore.firestore()
                .collection("users")
                .document(recipientUID)
                .collection(ActivityShareInviteMapping.subcollection)
                .getDocuments()
            return snap.documents.compactMap {
                ActivityShareInviteMapping.inviteSnapshot(inviteID: $0.documentID, data: $0.data())
            }
        } catch {
            log.error("Activity share invite fetch failed")
            return []
        }
    }

    @MainActor
    private static func send(
        payload: ActivityShareInviteMapping.Payload,
        recipientUID: String,
        sharerDisplayName: String?
    ) async throws {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured,
              let sharerUID = Auth.auth().currentUser?.uid,
              !sharerUID.isEmpty
        else { throw SendFailure.unavailable }
        let recipient = recipientUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipient.isEmpty, recipient != sharerUID else { throw SendFailure.unavailable }
        guard await GoDiveFriendGraphService.areFriends(sharerUID, recipient) else {
            throw SendFailure.notFriends
        }
        let inviteID = ActivityShareInviteMapping.inviteDocumentID(
            sharerUID: sharerUID,
            sourceActivityID: payload.sourceActivityID
        )
        let ref = Firestore.firestore()
            .collection("users")
            .document(recipient)
            .collection(ActivityShareInviteMapping.subcollection)
            .document(inviteID)
        let existing = try? await ref.getDocument()
        if existing?.exists == true {
            NotificationCenter.default.post(name: .activityShareInvitesDidChange, object: nil)
            return
        }
        let invite = ActivityShareInviteMapping.InviteSnapshot(
            inviteID: inviteID,
            sharerUID: sharerUID,
            sharerDisplayName: sharerDisplayName,
            status: .pending,
            payload: payload,
            createdAt: .now,
            updatedAt: nil
        )
        var fields = ActivityShareInviteMapping.firestoreData(for: invite, includeCreatedAt: true)
        fields["createdAt"] = FieldValue.serverTimestamp()
        try await ref.setData(fields)
        NotificationCenter.default.post(name: .activityShareInvitesDidChange, object: nil)
    }

    /// Invite status for buddies this diver shared an activity with. Keyed by recipient Firebase UID.
    @MainActor
    static func outgoingStatuses(
        sourceActivityID: String,
        recipientUIDs: [String]
    ) async -> [String: ActivityShareInviteMapping.InviteStatus] {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured,
              let sharerUID = Auth.auth().currentUser?.uid,
              !sharerUID.isEmpty
        else { return [:] }
        let activityID = sourceActivityID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !activityID.isEmpty else { return [:] }
        let inviteID = ActivityShareInviteMapping.inviteDocumentID(
            sharerUID: sharerUID,
            sourceActivityID: activityID
        )
        var result: [String: ActivityShareInviteMapping.InviteStatus] = [:]
        let db = Firestore.firestore()
        for raw in recipientUIDs {
            let uid = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uid.isEmpty, uid != sharerUID else { continue }
            let snap = try? await db.collection("users")
                .document(uid)
                .collection(ActivityShareInviteMapping.subcollection)
                .document(inviteID)
                .getDocument()
            guard let statusRaw = snap?.data()?["status"] as? String,
                  let status = ActivityShareInviteMapping.InviteStatus(rawValue: statusRaw)
            else { continue }
            result[uid] = status
        }
        return result
    }

    @MainActor
    private static func updateStatus(
        inviteID: String,
        status: ActivityShareInviteMapping.InviteStatus
    ) async throws {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured,
              let uid = Auth.auth().currentUser?.uid,
              !uid.isEmpty
        else { throw SendFailure.unavailable }
        let ref = Firestore.firestore()
            .collection("users")
            .document(uid)
            .collection(ActivityShareInviteMapping.subcollection)
            .document(inviteID)
        try await ref.setData(
            [
                "status": status.rawValue,
                "updatedAt": FieldValue.serverTimestamp(),
            ],
            merge: true
        )
    }

    @MainActor
    private static func payload(
        from dive: DiveActivity,
        shareNotes: Bool,
        shareMedia: Bool,
        modelContext: ModelContext
    ) async -> ActivityShareInviteMapping.Payload {
        let uid = Auth.auth().currentUser?.uid ?? ""
        let media = await mediaRefs(shareMedia: shareMedia, activityID: dive.id, ownerUID: uid, dive: dive)
        let names = MarineLifeSpeciesResolver.commonNameByUUID(modelContext: modelContext)
        let scientific = MarineLifeSpeciesResolver.scientificNameByUUID(modelContext: modelContext)
        let sightings = GoDiveSharedDiveProjectionMapping.sightingSnapshotsForShare(
            marineLifeUUIDs: dive.marineLifeSightings.map(\.marineLifeUUID),
            commonNameByUUID: names,
            scientificNameByUUID: scientific
        ).map {
            ActivityShareInviteMapping.Sighting(
                commonName: $0.commonName,
                scientificName: $0.scientificName,
                catalogUUID: $0.catalogUUID
            )
        }
        let rawTrack = dive.profileTrackData
            ?? (try? DiveProfileTrackCodec.encode(points: dive.profilePoints, diveStartTime: dive.startTime))
        let sanitized = ActivityShareTrackSanitizer.sanitizedDiveTrack(rawTrack, diveStartTime: dive.startTime)
        return ActivityShareInviteMapping.Payload(
            activityKind: .scubaDive,
            sourceActivityID: dive.id.uuidString,
            startTime: dive.startTime,
            timeZoneOffsetSeconds: dive.timeZoneOffsetSeconds,
            durationMinutes: dive.durationMinutes,
            maxDepthMeters: dive.maxDepthMeters,
            averageDepthMeters: dive.averageDepthMeters,
            bottomTimeSeconds: dive.bottomTimeSeconds,
            siteName: dive.siteName,
            locationName: dive.locationName,
            entryLatitude: dive.entryLatitude,
            entryLongitude: dive.entryLongitude,
            waterTempAvgCelsius: dive.waterTempAvgCelsius,
            waterTempMinCelsius: dive.waterTempMinCelsius,
            waterTempMaxCelsius: dive.waterTempMaxCelsius,
            diveVisibilityRaw: dive.diveVisibilityRaw,
            diveCurrentStrengthRaw: dive.diveCurrentStrengthRaw,
            surfaceCondition: dive.surfaceCondition,
            entryType: dive.entryType,
            diveWaterTypeRaw: dive.diveWaterTypeRaw,
            swimDistanceMeters: nil,
            activityTagNames: dive.activityTags.map(\.name).filter { !$0.isEmpty },
            sightings: sightings,
            notes: shareNotes ? dive.notes : nil,
            media: media,
            shareNotes: shareNotes,
            shareMedia: shareMedia,
            profileTrackBase64: sanitized?.base64EncodedString(),
            swimTrackBase64: nil
        )
    }

    @MainActor
    private static func payload(
        from snorkel: SnorkelActivity,
        shareNotes: Bool,
        shareMedia: Bool,
        modelContext: ModelContext
    ) async -> ActivityShareInviteMapping.Payload {
        let uid = Auth.auth().currentUser?.uid ?? ""
        let media = await mediaRefs(shareMedia: shareMedia, activityID: snorkel.id, ownerUID: uid, snorkel: snorkel)
        let names = MarineLifeSpeciesResolver.commonNameByUUID(modelContext: modelContext)
        let scientific = MarineLifeSpeciesResolver.scientificNameByUUID(modelContext: modelContext)
        let sightings = GoDiveSharedDiveProjectionMapping.sightingSnapshotsForShare(
            marineLifeUUIDs: snorkel.marineLifeSightings.map(\.marineLifeUUID),
            commonNameByUUID: names,
            scientificNameByUUID: scientific
        ).map {
            ActivityShareInviteMapping.Sighting(
                commonName: $0.commonName,
                scientificName: $0.scientificName,
                catalogUUID: $0.catalogUUID
            )
        }
        let rawTrack = snorkel.swimTrackData
            ?? (try? SnorkelSwimTrackCodec.encode(points: snorkel.profilePoints, activityStartTime: snorkel.startTime))
        let sanitized = ActivityShareTrackSanitizer.sanitizedSnorkelTrack(
            rawTrack,
            activityStartTime: snorkel.startTime
        )
        return ActivityShareInviteMapping.Payload(
            activityKind: .snorkel,
            sourceActivityID: snorkel.id.uuidString,
            startTime: snorkel.startTime,
            timeZoneOffsetSeconds: snorkel.timeZoneOffsetSeconds,
            durationMinutes: snorkel.durationMinutes,
            maxDepthMeters: snorkel.maxDepthMeters,
            averageDepthMeters: nil,
            bottomTimeSeconds: nil,
            siteName: snorkel.siteName,
            locationName: snorkel.locationName,
            entryLatitude: snorkel.entryLatitude,
            entryLongitude: snorkel.entryLongitude,
            waterTempAvgCelsius: snorkel.avgTemperatureCelsius,
            waterTempMinCelsius: nil,
            waterTempMaxCelsius: nil,
            diveVisibilityRaw: nil,
            diveCurrentStrengthRaw: nil,
            surfaceCondition: nil,
            entryType: nil,
            diveWaterTypeRaw: nil,
            swimDistanceMeters: snorkel.swimDistanceMeters,
            activityTagNames: snorkel.activityTags.map(\.name).filter { !$0.isEmpty },
            sightings: sightings,
            notes: shareNotes ? snorkel.notes : nil,
            media: media,
            shareNotes: shareNotes,
            shareMedia: shareMedia,
            profileTrackBase64: nil,
            swimTrackBase64: sanitized?.base64EncodedString()
        )
    }

    @MainActor
    private static func mediaRefs(
        shareMedia: Bool,
        activityID: UUID,
        ownerUID: String,
        dive: DiveActivity? = nil,
        snorkel: SnorkelActivity? = nil
    ) async -> [ActivityShareInviteMapping.MediaRef] {
        guard shareMedia, !ownerUID.isEmpty else { return [] }
        let uploaded: [GoDiveSharedDiveProjectionMapping.MediaItemSnapshot]
        if let dive {
            uploaded = await GoDiveSharedMediaUpload.uploadMediaItems(
                activityID: activityID,
                on: dive,
                ownerUID: ownerUID
            )
        } else if let snorkel {
            uploaded = await GoDiveSharedMediaUpload.uploadMediaItems(
                activityID: activityID,
                on: snorkel,
                ownerUID: ownerUID
            )
        } else {
            uploaded = []
        }
        return uploaded.map {
            ActivityShareInviteMapping.MediaRef(
                mediaID: $0.mediaID,
                kind: $0.kind.rawValue,
                thumbnailURL: $0.thumbnailURL,
                contentURL: $0.contentURL
            )
        }
    }
}

/// Publishes a leave-group flag so friends drop this activity from the shared card.
enum ActivityGroupOptOutSync {
    static func publish(activityIDs: [String], ownerUID: String?) async {
        let uid = ownerUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !uid.isEmpty else { return }
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        let user = Firestore.firestore().collection("users").document(uid)
        let ids = activityIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        for id in ids {
            let shared = user.collection(GoDiveSharedDiveProjectionMapping.sharedDivesSubcollection).document(id)
            if let snap = try? await shared.getDocument(), snap.exists {
                try? await shared.setData(["groupMatchOptOut": true], merge: true)
            }
            if let trips = try? await user.collection(GoDiveTripActivityShareSync.subcollection).getDocuments() {
                for trip in trips.documents {
                    let activity = trip.reference.collection("activities").document(id)
                    if let snap = try? await activity.getDocument(), snap.exists {
                        try? await activity.setData(["groupMatchOptOut": true], merge: true)
                    }
                }
            }
        }
    }
}
