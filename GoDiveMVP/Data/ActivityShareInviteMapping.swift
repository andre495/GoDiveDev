import FirebaseFirestore
import Foundation

/// Firestore invite for a buddy who did not record. The copy is created on their phone after they accept.
enum ActivityShareInviteMapping: Sendable {
    nonisolated static let subcollection = "activityShareInvites"
    nonisolated static let schemaVersion = 1
    nonisolated static let maxNotesLength = 4_000
    nonisolated static let maxSightings = 40
    nonisolated static let maxMedia = 20

    nonisolated static let personalMetricKeys: Set<String> = [
        "tankPressureStartPSI",
        "tankPressureEndPSI",
        "gasType",
        "oxygenMix",
        "avgSAC",
        "avgRMV",
        "tankMaterial",
        "tankVolumeDescription",
        "avgHeartRateBPM",
        "maxHeartRateBPM",
        "heartRateBPM",
    ]

    enum InviteStatus: String, Sendable, Equatable {
        case pending
        case accepted
        case declined
        case revoked
    }

    struct Sighting: Equatable, Sendable {
        var commonName: String
        var scientificName: String?
        var catalogUUID: String?
    }

    struct MediaRef: Equatable, Sendable, Codable {
        var mediaID: String? = nil
        var kind: String
        var thumbnailURL: String?
        var contentURL: String?
    }

    struct Payload: Equatable, Sendable {
        var activityKind: FriendSharedActivityKind
        var sourceActivityID: String
        var startTime: Date
        var timeZoneOffsetSeconds: Int?
        var durationMinutes: Int
        var maxDepthMeters: Double?
        var averageDepthMeters: Double?
        var bottomTimeSeconds: Int?
        var siteName: String?
        var locationName: String?
        var entryLatitude: Double?
        var entryLongitude: Double?
        var waterTempAvgCelsius: Double?
        var waterTempMinCelsius: Double?
        var waterTempMaxCelsius: Double?
        var diveVisibilityRaw: String?
        var diveCurrentStrengthRaw: String?
        var surfaceCondition: String?
        var entryType: String?
        var diveWaterTypeRaw: String?
        var swimDistanceMeters: Double?
        var activityTagNames: [String]
        var sightings: [Sighting]
        var notes: String?
        var media: [MediaRef]
        var shareNotes: Bool
        var shareMedia: Bool
        var profileTrackBase64: String?
        var swimTrackBase64: String?
    }

    struct InviteSnapshot: Equatable, Sendable, Identifiable {
        var inviteID: String
        var sharerUID: String
        var sharerDisplayName: String?
        var status: InviteStatus
        var payload: Payload
        var createdAt: Date
        var updatedAt: Date?

        nonisolated var id: String { inviteID }
    }

    nonisolated static let sharePromptTitleDive = "Share with a buddy who did not record this dive?"
    nonisolated static let sharePromptTitleSnorkel = "Share with a buddy who did not record this snorkel?"
    nonisolated static let shareNotesPrompt = "Share notes?"
    nonisolated static let shareMediaPrompt = "Share photos and videos?"
    nonisolated static let shareButtonTitle = "Share"
    nonisolated static let acceptButtonTitle = "Accept"
    nonisolated static let declineButtonTitle = "Decline"
    nonisolated static let alreadyLoggedMessage = "You already have this activity in your log."
    nonisolated static let sendFailedMessage = "Couldn't share this activity. Try again."
    nonisolated static let acceptFailedMessage = "Couldn't add this activity. Try again."
    nonisolated static let declineFailedMessage = "Couldn't decline this activity. Try again."

    nonisolated static func sharedFromLine(displayName: String?) -> String? {
        let trimmed = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        return "Shared from \(trimmed)"
    }

    nonisolated static func inviteDocumentID(sharerUID: String, sourceActivityID: String) -> String {
        let sharer = sharerUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let activity = sourceActivityID.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(sharer)_\(activity)"
    }

    /// Caption under a buddy you tagged with “did not record”: invited until they accept, then shared.
    nonisolated static func buddyTagCaption(for status: InviteStatus?) -> String? {
        switch status {
        case .pending: "invited"
        case .accepted: "shared"
        case .declined, .revoked, nil: nil
        }
    }

    nonisolated static func notificationMessage(displayName: String, kind: FriendSharedActivityKind) -> String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let who = name.isEmpty ? "A buddy" : name
        let activity = kind == .snorkel ? "snorkel" : "dive"
        return "\(who) shared a \(activity) with you"
    }

    nonisolated static func containsPersonalMetrics(_ fields: [String: Any]) -> Bool {
        !personalMetricKeys.isDisjoint(with: Set(fields.keys))
    }

    nonisolated static func firestoreData(
        for invite: InviteSnapshot,
        includeCreatedAt: Bool
    ) -> [String: Any] {
        let payload = invite.payload
        var data: [String: Any] = [
            "schemaVersion": schemaVersion,
            "sharerUid": invite.sharerUID,
            "status": invite.status.rawValue,
            "activityKind": payload.activityKind.rawValue,
            "sourceActivityId": payload.sourceActivityID,
            "startTime": Timestamp(date: payload.startTime),
            "durationMinutes": payload.durationMinutes,
            "shareNotes": payload.shareNotes,
            "shareMedia": payload.shareMedia,
        ]
        if let name = trimmed(invite.sharerDisplayName) {
            data["sharerDisplayName"] = name
        }
        setOptional(payload.timeZoneOffsetSeconds, key: "timeZoneOffsetSeconds", into: &data)
        setOptional(payload.maxDepthMeters, key: "maxDepthMeters", into: &data)
        setOptional(payload.averageDepthMeters, key: "averageDepthMeters", into: &data)
        setOptional(payload.bottomTimeSeconds, key: "bottomTimeSeconds", into: &data)
        setOptionalString(payload.siteName, key: "siteName", into: &data)
        setOptionalString(payload.locationName, key: "locationName", into: &data)
        setOptional(payload.entryLatitude, key: "entryLatitude", into: &data)
        setOptional(payload.entryLongitude, key: "entryLongitude", into: &data)
        setOptional(payload.waterTempAvgCelsius, key: "waterTempAvgCelsius", into: &data)
        setOptional(payload.waterTempMinCelsius, key: "waterTempMinCelsius", into: &data)
        setOptional(payload.waterTempMaxCelsius, key: "waterTempMaxCelsius", into: &data)
        setOptionalString(payload.diveVisibilityRaw, key: "diveVisibilityRaw", into: &data)
        setOptionalString(payload.diveCurrentStrengthRaw, key: "diveCurrentStrengthRaw", into: &data)
        setOptionalString(payload.surfaceCondition, key: "surfaceCondition", into: &data)
        setOptionalString(payload.entryType, key: "entryType", into: &data)
        setOptionalString(payload.diveWaterTypeRaw, key: "diveWaterTypeRaw", into: &data)
        setOptional(payload.swimDistanceMeters, key: "swimDistanceMeters", into: &data)
        if !payload.activityTagNames.isEmpty {
            data["activityTagNames"] = payload.activityTagNames
        }
        let sightings = Array(payload.sightings.prefix(maxSightings)).compactMap { sighting -> [String: Any]? in
            let common = sighting.commonName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !common.isEmpty else { return nil }
            var row: [String: Any] = ["commonName": common]
            if let scientific = trimmed(sighting.scientificName) {
                row["scientificName"] = scientific
            }
            if let catalog = trimmed(sighting.catalogUUID) {
                row["catalogUUID"] = catalog
            }
            return row
        }
        if !sightings.isEmpty {
            data["sightings"] = sightings
        }
        if payload.shareNotes, let notes = trimmed(payload.notes) {
            data["notes"] = String(notes.prefix(maxNotesLength))
        }
        if payload.shareMedia {
            let media = Array(payload.media.prefix(maxMedia)).map { item -> [String: Any] in
                var row: [String: Any] = ["kind": item.kind]
                if let mediaID = trimmed(item.mediaID) { row["mediaId"] = mediaID }
                if let thumbnail = trimmed(item.thumbnailURL) { row["thumbnailURL"] = thumbnail }
                if let content = trimmed(item.contentURL) { row["contentURL"] = content }
                return row
            }
            if !media.isEmpty { data["media"] = media }
        }
        if let track = trimmed(payload.profileTrackBase64) {
            data["profileTrackBase64"] = track
        }
        if let track = trimmed(payload.swimTrackBase64) {
            data["swimTrackBase64"] = track
        }
        if includeCreatedAt {
            data["createdAt"] = FieldValue.serverTimestamp()
        }
        if let updatedAt = invite.updatedAt {
            data["updatedAt"] = Timestamp(date: updatedAt)
        }
        return data
    }

    nonisolated static func inviteSnapshot(inviteID: String, data: [String: Any]) -> InviteSnapshot? {
        guard let sharerUID = trimmed(data["sharerUid"] as? String),
              let statusRaw = trimmed(data["status"] as? String),
              let status = InviteStatus(rawValue: statusRaw),
              let sourceActivityID = trimmed(data["sourceActivityId"] as? String),
              let createdAt = date(from: data["createdAt"])
        else { return nil }
        let kind = FriendSharedActivityKind(rawValue: data["activityKind"] as? String ?? "") ?? .scubaDive
        let start = date(from: data["startTime"]) ?? createdAt
        let sightings = (data["sightings"] as? [[String: Any]])?.compactMap { row -> Sighting? in
            guard let common = trimmed(row["commonName"] as? String) else { return nil }
            return Sighting(
                commonName: common,
                scientificName: trimmed(row["scientificName"] as? String),
                catalogUUID: trimmed(row["catalogUUID"] as? String)
            )
        } ?? []
        let media = (data["media"] as? [[String: Any]])?.compactMap { row -> MediaRef? in
            guard let kind = trimmed(row["kind"] as? String) else { return nil }
            return MediaRef(
                mediaID: trimmed(row["mediaId"] as? String),
                kind: kind,
                thumbnailURL: trimmed(row["thumbnailURL"] as? String),
                contentURL: trimmed(row["contentURL"] as? String)
            )
        } ?? []
        let shareNotes = data["shareNotes"] as? Bool ?? false
        let shareMedia = data["shareMedia"] as? Bool ?? false
        let payload = Payload(
            activityKind: kind,
            sourceActivityID: sourceActivityID,
            startTime: start,
            timeZoneOffsetSeconds: data["timeZoneOffsetSeconds"] as? Int,
            durationMinutes: data["durationMinutes"] as? Int ?? 0,
            maxDepthMeters: doubleValue(data["maxDepthMeters"]),
            averageDepthMeters: doubleValue(data["averageDepthMeters"]),
            bottomTimeSeconds: data["bottomTimeSeconds"] as? Int,
            siteName: trimmed(data["siteName"] as? String),
            locationName: trimmed(data["locationName"] as? String),
            entryLatitude: doubleValue(data["entryLatitude"]),
            entryLongitude: doubleValue(data["entryLongitude"]),
            waterTempAvgCelsius: doubleValue(data["waterTempAvgCelsius"]),
            waterTempMinCelsius: doubleValue(data["waterTempMinCelsius"]),
            waterTempMaxCelsius: doubleValue(data["waterTempMaxCelsius"]),
            diveVisibilityRaw: trimmed(data["diveVisibilityRaw"] as? String),
            diveCurrentStrengthRaw: trimmed(data["diveCurrentStrengthRaw"] as? String),
            surfaceCondition: trimmed(data["surfaceCondition"] as? String),
            entryType: trimmed(data["entryType"] as? String),
            diveWaterTypeRaw: trimmed(data["diveWaterTypeRaw"] as? String),
            swimDistanceMeters: doubleValue(data["swimDistanceMeters"]),
            activityTagNames: data["activityTagNames"] as? [String] ?? [],
            sightings: sightings,
            notes: shareNotes ? trimmed(data["notes"] as? String) : nil,
            media: shareMedia ? media : [],
            shareNotes: shareNotes,
            shareMedia: shareMedia,
            profileTrackBase64: trimmed(data["profileTrackBase64"] as? String),
            swimTrackBase64: trimmed(data["swimTrackBase64"] as? String)
        )
        return InviteSnapshot(
            inviteID: inviteID,
            sharerUID: sharerUID,
            sharerDisplayName: trimmed(data["sharerDisplayName"] as? String),
            status: status,
            payload: payload,
            createdAt: createdAt,
            updatedAt: date(from: data["updatedAt"])
        )
    }

    nonisolated static func mediaJSON(_ media: [MediaRef]) -> String? {
        guard !media.isEmpty, let data = try? JSONEncoder().encode(media) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    nonisolated static func media(fromJSON json: String?) -> [MediaRef] {
        guard let json, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([MediaRef].self, from: data)) ?? []
    }

    nonisolated static func incomingParticipant(from payload: Payload) -> ActivityGroupMatching.Participant {
        ActivityGroupMatching.Participant(
            id: "incoming-\(payload.sourceActivityID)",
            activityDocumentID: payload.sourceActivityID,
            ownerKey: "incoming",
            displayName: "Shared dive",
            isViewer: false,
            kind: payload.activityKind == .snorkel ? .snorkel : .dive,
            start: payload.startTime,
            siteName: payload.siteName,
            locationName: payload.locationName,
            optedOut: false
        )
    }

    nonisolated private static func trimmed(_ raw: String?) -> String? {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    nonisolated private static func setOptional(_ value: Any?, key: String, into fields: inout [String: Any]) {
        if let value { fields[key] = value }
    }

    nonisolated private static func setOptionalString(_ value: String?, key: String, into fields: inout [String: Any]) {
        if let value = trimmed(value) { fields[key] = value }
    }

    nonisolated private static func date(from value: Any?) -> Date? {
        if let timestamp = value as? Timestamp { return timestamp.dateValue() }
        if let date = value as? Date { return date }
        return nil
    }

    nonisolated private static func doubleValue(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}

/// Shared-from copies stay in the personal log and species stats, and do not file a second community sighting.
enum ActivityShareCommunityContribution: Sendable {
    nonisolated static func shouldContribute(sharedFromFirebaseUID: String?) -> Bool {
        let uid = sharedFromFirebaseUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return uid.isEmpty
    }
}
