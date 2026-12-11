import Foundation
import SwiftData

/// Writes an accepted activity-share invite into the recipient’s own log. Air and heart rate stay empty.
@MainActor
enum ActivityShareInviteMaterializer {
    enum Failure: Error, Equatable {
        case missingOwner
        case alreadyLogged
    }

    static func existingCopy(
        inviteID: String,
        ownerProfileID: UUID,
        modelContext: ModelContext
    ) -> UUID? {
        let dives = (try? modelContext.fetch(FetchDescriptor<DiveActivity>())) ?? []
        if let dive = dives.first(where: {
            $0.ownerProfileID == ownerProfileID && $0.sharedFromInviteID == inviteID
        }) {
            return dive.id
        }
        let snorkels = (try? modelContext.fetch(FetchDescriptor<SnorkelActivity>())) ?? []
        return snorkels.first(where: {
            $0.ownerProfileID == ownerProfileID && $0.sharedFromInviteID == inviteID
        })?.id
    }

    @discardableResult
    static func accept(
        invite: ActivityShareInviteMapping.InviteSnapshot,
        owner: UserProfile,
        modelContext: ModelContext
    ) throws -> UUID {
        if let existing = existingCopy(
            inviteID: invite.inviteID,
            ownerProfileID: owner.id,
            modelContext: modelContext
        ) {
            return existing
        }
        let existingViewer = viewerActivities(ownerProfileID: owner.id, modelContext: modelContext)
        let incoming = ActivityShareInviteMapping.incomingParticipant(from: invite.payload)
        if ActivityGroupMatching.conflictsWithExistingLog(
            incoming: incoming,
            existingViewerActivities: existingViewer
        ) {
            throw Failure.alreadyLogged
        }

        let createdID: UUID
        if invite.payload.activityKind == .snorkel {
            createdID = insertSnorkel(invite: invite, owner: owner, modelContext: modelContext)
        } else {
            createdID = insertDive(invite: invite, owner: owner, modelContext: modelContext)
        }
        try modelContext.save()
        _ = try? DiveTripActivityLinking.applyAutoLinkForOwner(
            ownerProfileID: owner.id,
            modelContext: modelContext
        )
        _ = try? modelContext.save()
        return createdID
    }

    private static func insertDive(
        invite: ActivityShareInviteMapping.InviteSnapshot,
        owner: UserProfile,
        modelContext: ModelContext
    ) -> UUID {
        let payload = invite.payload
        let activity = DiveActivity(
            source: .manual,
            sourceDiveId: nil,
            startTime: payload.startTime,
            timeZoneOffsetSeconds: payload.timeZoneOffsetSeconds,
            durationMinutes: payload.durationMinutes,
            maxDepthMeters: payload.maxDepthMeters ?? 0,
            averageDepthMeters: payload.averageDepthMeters,
            bottomTimeSeconds: payload.bottomTimeSeconds,
            siteName: payload.siteName,
            locationName: payload.locationName,
            entryCoordinate: coordinate(payload),
            notes: payload.shareNotes ? payload.notes : nil,
            diveCurrentStrength: payload.diveCurrentStrengthRaw.flatMap(DiveCurrentStrength.init(rawValue:)),
            surfaceCondition: payload.surfaceCondition,
            entryType: payload.entryType,
            diveVisibility: payload.diveVisibilityRaw.flatMap(DiveVisibilityRating.init(rawValue:)),
            diveWaterType: payload.diveWaterTypeRaw.flatMap(DiveWaterType.init(rawValue:))
        )
        activity.waterTempAvgCelsius = payload.waterTempAvgCelsius
        activity.waterTempMinCelsius = payload.waterTempMinCelsius
        activity.waterTempMaxCelsius = payload.waterTempMaxCelsius
        applyLineage(invite, displayName: invite.sharerDisplayName, ontoDive: activity)
        if let encoded = payload.profileTrackBase64, let data = Data(base64Encoded: encoded) {
            activity.profileTrackData = data
        }
        DiveActivityOwnership.assignOwner(owner, to: activity)
        modelContext.insert(activity)
        try? DiveActivityDiveNumbering.assignNextDiveNumberChainedAfterNewest(
            for: activity,
            modelContext: modelContext
        )
        attachSightings(payload.sightings, start: payload.startTime, dive: activity, modelContext: modelContext)
        attachTags(payload.activityTagNames, owner: owner, dive: activity, modelContext: modelContext)
        attachSharedMedia(invite, dive: activity, modelContext: modelContext)
        return activity.id
    }

    private static func insertSnorkel(
        invite: ActivityShareInviteMapping.InviteSnapshot,
        owner: UserProfile,
        modelContext: ModelContext
    ) -> UUID {
        let payload = invite.payload
        let activity = SnorkelActivity(
            source: .manual,
            startTime: payload.startTime,
            timeZoneOffsetSeconds: payload.timeZoneOffsetSeconds,
            durationMinutes: payload.durationMinutes,
            swimDistanceMeters: payload.swimDistanceMeters,
            avgTemperatureCelsius: payload.waterTempAvgCelsius,
            maxDepthMeters: payload.maxDepthMeters,
            entryCoordinate: coordinate(payload)
        )
        activity.siteName = payload.siteName
        activity.locationName = payload.locationName
        activity.notes = payload.shareNotes ? payload.notes : nil
        activity.avgHeartRateBPM = nil
        activity.maxHeartRateBPM = nil
        applyLineage(invite, displayName: invite.sharerDisplayName, ontoSnorkel: activity)
        if let encoded = payload.swimTrackBase64, let data = Data(base64Encoded: encoded) {
            activity.swimTrackData = data
        }
        SnorkelActivityOwnership.assignOwner(owner, to: activity)
        modelContext.insert(activity)
        attachSightings(payload.sightings, start: payload.startTime, snorkel: activity, modelContext: modelContext)
        attachTags(payload.activityTagNames, owner: owner, snorkel: activity, modelContext: modelContext)
        attachSharedMedia(invite, snorkel: activity, modelContext: modelContext)
        return activity.id
    }

    private static func applyLineage(
        _ invite: ActivityShareInviteMapping.InviteSnapshot,
        displayName: String?,
        ontoDive activity: DiveActivity
    ) {
        activity.sharedFromDisplayName = displayName
        activity.sharedFromFirebaseUID = invite.sharerUID
        activity.sharedFromSourceActivityID = invite.payload.sourceActivityID
        activity.sharedFromInviteID = invite.inviteID
        activity.sharedFromMediaJSON = invite.payload.shareMedia
            ? ActivityShareInviteMapping.mediaJSON(invite.payload.media)
            : nil
    }

    private static func applyLineage(
        _ invite: ActivityShareInviteMapping.InviteSnapshot,
        displayName: String?,
        ontoSnorkel activity: SnorkelActivity
    ) {
        activity.sharedFromDisplayName = displayName
        activity.sharedFromFirebaseUID = invite.sharerUID
        activity.sharedFromSourceActivityID = invite.payload.sourceActivityID
        activity.sharedFromInviteID = invite.inviteID
        activity.sharedFromMediaJSON = invite.payload.shareMedia
            ? ActivityShareInviteMapping.mediaJSON(invite.payload.media)
            : nil
    }

    /// Photos and videos chosen in the “did not record” share settings, as pointers to the poster’s media.
    private static func attachSharedMedia(
        _ invite: ActivityShareInviteMapping.InviteSnapshot,
        dive: DiveActivity? = nil,
        snorkel: SnorkelActivity? = nil,
        modelContext: ModelContext
    ) {
        guard invite.payload.shareMedia else { return }
        let payload = invite.payload
        for (index, item) in payload.media.enumerated() {
            let trimmedID = item.mediaID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let mediaID = trimmedID.isEmpty ? "\(payload.sourceActivityID)-\(index)" : trimmedID
            let kind: DiveMediaKind = item.kind == FriendSharedMediaKind.video.rawValue ? .video : .image
            if let dive {
                let row = DiveMediaPhoto(
                    sortOrder: index,
                    mediaKind: kind,
                    capturedAt: payload.startTime,
                    sourceOwnerFirebaseUID: invite.sharerUID,
                    sourceActivityID: payload.sourceActivityID,
                    sourceMediaID: mediaID,
                    sourceThumbnailURL: item.thumbnailURL ?? "",
                    sourceContentURL: item.contentURL ?? "",
                    dive: dive
                )
                dive.mediaPhotos.append(row)
                modelContext.insert(row)
            }
            if let snorkel {
                let row = SnorkelMediaPhoto(
                    sortOrder: index,
                    mediaKind: kind,
                    capturedAt: payload.startTime,
                    sourceOwnerFirebaseUID: invite.sharerUID,
                    sourceActivityID: payload.sourceActivityID,
                    sourceMediaID: mediaID,
                    sourceThumbnailURL: item.thumbnailURL ?? "",
                    sourceContentURL: item.contentURL ?? "",
                    snorkelActivity: snorkel
                )
                snorkel.mediaPhotos.append(row)
                modelContext.insert(row)
            }
        }
    }

    private static func coordinate(_ payload: ActivityShareInviteMapping.Payload) -> DiveCoordinate? {
        guard let latitude = payload.entryLatitude, let longitude = payload.entryLongitude else { return nil }
        return DiveCoordinate(latitude: latitude, longitude: longitude)
    }

    private static func attachSightings(
        _ sightings: [ActivityShareInviteMapping.Sighting],
        start: Date,
        dive: DiveActivity? = nil,
        snorkel: SnorkelActivity? = nil,
        modelContext: ModelContext
    ) {
        for sighting in sightings {
            let catalog = sighting.catalogUUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !catalog.isEmpty else { continue }
            let row = SightingInstance(
                marineLifeUUID: catalog,
                sightingDateTime: start,
                diveActivity: dive,
                snorkelActivity: snorkel
            )
            modelContext.insert(row)
        }
    }

    private static func attachTags(
        _ names: [String],
        owner: UserProfile,
        dive: DiveActivity? = nil,
        snorkel: SnorkelActivity? = nil,
        modelContext: ModelContext
    ) {
        for name in names {
            guard let tag = try? ActivityTagStore.findOrCreateTag(
                rawName: name,
                ownerProfileID: owner.id,
                modelContext: modelContext
            ) else { continue }
            if let dive {
                ActivityTagStore.applyTag(tag, to: dive)
            }
            if let snorkel {
                ActivityTagStore.applyTag(tag, to: snorkel)
            }
        }
    }

    private static func viewerActivities(
        ownerProfileID: UUID,
        modelContext: ModelContext
    ) -> [ActivityGroupMatching.Participant] {
        let dives = ((try? modelContext.fetch(FetchDescriptor<DiveActivity>())) ?? [])
            .filter { $0.ownerProfileID == ownerProfileID }
        let snorkels = ((try? modelContext.fetch(FetchDescriptor<SnorkelActivity>())) ?? [])
            .filter { $0.ownerProfileID == ownerProfileID }
        let viewer = dives.map {
            ActivityGroupMatching.ViewerActivity(
                id: $0.id,
                kind: .dive,
                start: $0.startTime,
                siteName: $0.siteName,
                locationName: $0.locationName
            )
        } + snorkels.map {
            ActivityGroupMatching.ViewerActivity(
                id: $0.id,
                kind: .snorkel,
                start: $0.startTime,
                siteName: $0.siteName,
                locationName: $0.locationName
            )
        }
        return ActivityGroupMatching.participants(
            buddyRows: [],
            viewerActivities: viewer,
            optedOutIDs: []
        )
    }
}
