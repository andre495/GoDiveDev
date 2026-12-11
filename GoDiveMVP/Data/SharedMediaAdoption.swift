import Foundation
import SwiftData

/// A tagged buddy's pointer to media that still belongs to the original poster.
///
/// The poster's Photos pointer stays on their activity. Adding a shared item inserts a
/// second row on the buddy's own matching dive or snorkel. That row stores the poster's
/// identity and the shared media URLs. It does not copy the file into the buddy's Photos library.
enum SharedMediaAdoption: Sendable {

    struct Source: Equatable, Sendable {
        var ownerFirebaseUID: String
        var activityID: String
        var mediaID: String
        var kind: DiveMediaKind
        var thumbnailURL: String
        var contentURL: String
        var capturedAt: Date?

        nonisolated var isComplete: Bool {
            SharedMediaAdoption.isAdoptedPointer(
                ownerUID: ownerFirebaseUID,
                activityID: activityID,
                mediaID: mediaID
            )
        }
    }

    struct ActivityCandidate: Equatable, Sendable {
        var id: UUID
        var startTime: Date
        var siteName: String?
        /// Accepted “did not record” copy of this same source. Not a recording they made.
        var isSharedCopyOfSource: Bool = false
    }

    /// Tagged buddy with their own matched log. A match without a tag does not unlock the control.
    nonisolated static func showsAddControl(
        isTaggedOnActivity: Bool,
        hasMatchedOwnActivity: Bool
    ) -> Bool {
        isTaggedOnActivity && hasMatchedOwnActivity
    }

    nonisolated static func isAdoptedPointer(
        ownerUID: String,
        activityID: String,
        mediaID: String
    ) -> Bool {
        !normalized(ownerUID).isEmpty
            && !normalized(activityID).isEmpty
            && !normalized(mediaID).isEmpty
    }

    static func displayItem<T: ActivityOverviewGalleryMedia>(
        for media: T
    ) -> FriendSharedMediaPresentation.DisplayItem? {
        guard isAdoptedPointer(
            ownerUID: media.sourceOwnerFirebaseUID,
            activityID: media.sourceActivityID,
            mediaID: media.sourceMediaID
        ) else { return nil }
        let kind: FriendSharedMediaKind = media.resolvedMediaKind == .video ? .video : .photo
        return FriendSharedMediaPresentation.DisplayItem(
            mediaID: normalized(media.sourceMediaID),
            kind: kind,
            thumbnailURL: nonempty(media.sourceThumbnailURL),
            contentURL: nonempty(media.sourceContentURL)
        )
    }

    /// The viewer's own log that **`ActivityGroupMatching`** groups with the poster's activity.
    /// Copies received from this same share are skipped.
    nonisolated static func destinationActivityID(
        sharedStart: Date,
        siteName: String?,
        activityKind: FriendSharedActivityKind,
        sourceActivityID: String,
        candidates: [ActivityCandidate]
    ) -> UUID? {
        let kind: ActivityGroupMatching.Kind = activityKind == .snorkel ? .snorkel : .dive
        let friendID = "poster-\(sourceActivityID)"
        let friend = ActivityGroupMatching.Participant(
            id: friendID,
            activityDocumentID: sourceActivityID,
            ownerKey: "poster",
            displayName: "Poster",
            isViewer: false,
            kind: kind,
            start: sharedStart,
            siteName: siteName,
            locationName: nil,
            optedOut: false
        )
        let viewers: [ActivityGroupMatching.Participant] = candidates
            .filter { !$0.isSharedCopyOfSource }
            .map { candidate in
                let listID = kind == .snorkel
                    ? ActivityGroupMatching.viewerSnorkelID(candidate.id)
                    : ActivityGroupMatching.viewerDiveID(candidate.id)
                return ActivityGroupMatching.Participant(
                    id: listID,
                    activityDocumentID: candidate.id.uuidString,
                    ownerKey: ActivityGroupMatching.viewerOwnerKey,
                    displayName: "You",
                    isViewer: true,
                    kind: kind,
                    start: candidate.startTime,
                    siteName: candidate.siteName,
                    locationName: nil,
                    optedOut: false
                )
            }
        guard let group = ActivityGroupMatching.matchedGroups(from: viewers + [friend]).first(where: {
            $0.participants.contains { $0.id == friendID }
        }) else { return nil }
        let match = group.participants
            .filter(\.isViewer)
            .min { lhs, rhs in
                let left = abs(lhs.start.timeIntervalSince(sharedStart))
                let right = abs(rhs.start.timeIntervalSince(sharedStart))
                if left == right { return lhs.id < rhs.id }
                return left < right
            }
        return match.flatMap { UUID(uuidString: $0.activityDocumentID) }
    }

    nonisolated private static func normalized(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func nonempty(_ raw: String) -> String? {
        let trimmed = normalized(raw)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Inserts and removes the buddy's adopted media pointer on their own activity.
@MainActor
enum SharedMediaAdoptionStore {

    static func adoptedMediaIDs(
        sourceOwnerFirebaseUID: String,
        sourceActivityID: String,
        ownerProfileID: UUID,
        modelContext: ModelContext
    ) -> Set<String> {
        let ownerUID = sourceOwnerFirebaseUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let activityID = sourceActivityID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ownerUID.isEmpty, !activityID.isEmpty else { return [] }

        let diveIDs = ownedActivityIDs(
            ownerProfileID: ownerProfileID,
            modelContext: modelContext,
            kind: .scubaDive
        )
        let snorkelIDs = ownedActivityIDs(
            ownerProfileID: ownerProfileID,
            modelContext: modelContext,
            kind: .snorkel
        )
        var ids = Set<String>()
        for row in fetchDivePointers(sourceActivityID: activityID, modelContext: modelContext) {
            guard row.sourceOwnerFirebaseUID == ownerUID,
                  let diveID = row.diveActivityID,
                  diveIDs.contains(diveID)
            else { continue }
            ids.insert(row.sourceMediaID)
        }
        for row in fetchSnorkelPointers(sourceActivityID: activityID, modelContext: modelContext) {
            guard row.sourceOwnerFirebaseUID == ownerUID,
                  let snorkelID = row.snorkelActivityID,
                  snorkelIDs.contains(snorkelID)
            else { continue }
            ids.insert(row.sourceMediaID)
        }
        return ids
    }

    /// Returns **`true`** when the requested state is now stored.
    /// Adding returns **`false`** when the buddy has no matching activity.
    @discardableResult
    static func matchedActivityID(
        sharedStart: Date,
        siteName: String?,
        activityKind: FriendSharedActivityKind,
        sourceActivityID: String,
        ownerProfileID: UUID,
        modelContext: ModelContext
    ) -> UUID? {
        switch activityKind {
        case .scubaDive:
            let owned = (try? fetchDives(ownerProfileID: ownerProfileID, modelContext: modelContext)) ?? []
            let candidates = owned.map {
                SharedMediaAdoption.ActivityCandidate(
                    id: $0.id,
                    startTime: $0.startTime,
                    siteName: $0.siteName,
                    isSharedCopyOfSource: $0.sharedFromSourceActivityID == sourceActivityID
                )
            }
            return SharedMediaAdoption.destinationActivityID(
                sharedStart: sharedStart,
                siteName: siteName,
                activityKind: activityKind,
                sourceActivityID: sourceActivityID,
                candidates: candidates
            )
        case .snorkel:
            let owned = (try? fetchSnorkels(ownerProfileID: ownerProfileID, modelContext: modelContext)) ?? []
            let candidates = owned.map {
                SharedMediaAdoption.ActivityCandidate(
                    id: $0.id,
                    startTime: $0.startTime,
                    siteName: $0.siteName,
                    isSharedCopyOfSource: $0.sharedFromSourceActivityID == sourceActivityID
                )
            }
            return SharedMediaAdoption.destinationActivityID(
                sharedStart: sharedStart,
                siteName: siteName,
                activityKind: activityKind,
                sourceActivityID: sourceActivityID,
                candidates: candidates
            )
        }
    }

    static func setAdopted(
        _ adopted: Bool,
        source: SharedMediaAdoption.Source,
        activityKind: FriendSharedActivityKind,
        sharedStart: Date,
        siteName: String?,
        ownerProfileID: UUID,
        owner: UserProfile?,
        modelContext: ModelContext
    ) throws -> Bool {
        let normalizedSource = normalized(source)
        guard normalizedSource.isComplete else { return false }
        switch activityKind {
        case .scubaDive:
            return try setDiveAdopted(
                adopted,
                source: normalizedSource,
                sharedStart: sharedStart,
                siteName: siteName,
                ownerProfileID: ownerProfileID,
                owner: owner,
                modelContext: modelContext
            )
        case .snorkel:
            return try setSnorkelAdopted(
                adopted,
                source: normalizedSource,
                sharedStart: sharedStart,
                siteName: siteName,
                ownerProfileID: ownerProfileID,
                owner: owner,
                modelContext: modelContext
            )
        }
    }

    private static func normalized(_ source: SharedMediaAdoption.Source) -> SharedMediaAdoption.Source {
        SharedMediaAdoption.Source(
            ownerFirebaseUID: source.ownerFirebaseUID.trimmingCharacters(in: .whitespacesAndNewlines),
            activityID: source.activityID.trimmingCharacters(in: .whitespacesAndNewlines),
            mediaID: source.mediaID.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: source.kind,
            thumbnailURL: source.thumbnailURL.trimmingCharacters(in: .whitespacesAndNewlines),
            contentURL: source.contentURL.trimmingCharacters(in: .whitespacesAndNewlines),
            capturedAt: source.capturedAt
        )
    }

    private static func setDiveAdopted(
        _ adopted: Bool,
        source: SharedMediaAdoption.Source,
        sharedStart: Date,
        siteName: String?,
        ownerProfileID: UUID,
        owner: UserProfile?,
        modelContext: ModelContext
    ) throws -> Bool {
        let owned = try fetchDives(ownerProfileID: ownerProfileID, modelContext: modelContext)
        let existing = fetchDivePointers(sourceActivityID: source.activityID, modelContext: modelContext)
            .filter { row in
                row.sourceOwnerFirebaseUID == source.ownerFirebaseUID
                    && row.sourceMediaID == source.mediaID
                    && owned.contains { $0.id == row.diveActivityID }
            }
        if !adopted {
            for row in existing {
                guard let dive = owned.first(where: { $0.id == row.diveActivityID }) else { continue }
                try DiveActivityMediaStorage.removeMedia(
                    row,
                    from: dive,
                    owner: owner,
                    modelContext: modelContext
                )
            }
            return true
        }
        if !existing.isEmpty { return true }
        guard let destinationID = matchedActivityID(
            sharedStart: sharedStart,
            siteName: siteName,
            activityKind: .scubaDive,
            sourceActivityID: source.activityID,
            ownerProfileID: ownerProfileID,
            modelContext: modelContext
        ), let dive = owned.first(where: { $0.id == destinationID }) else {
            return false
        }
        let row = DiveMediaPhoto(
            sortOrder: DiveActivityMediaStorage.nextSortOrder(on: dive),
            mediaKind: source.kind,
            capturedAt: source.capturedAt ?? sharedStart,
            sourceOwnerFirebaseUID: source.ownerFirebaseUID,
            sourceActivityID: source.activityID,
            sourceMediaID: source.mediaID,
            sourceThumbnailURL: source.thumbnailURL,
            sourceContentURL: source.contentURL,
            dive: dive
        )
        dive.mediaPhotos.append(row)
        modelContext.insert(row)
        try modelContext.save()
        DiveActivityMediaStorage.postMediaDidChange()
        return true
    }

    private static func setSnorkelAdopted(
        _ adopted: Bool,
        source: SharedMediaAdoption.Source,
        sharedStart: Date,
        siteName: String?,
        ownerProfileID: UUID,
        owner: UserProfile?,
        modelContext: ModelContext
    ) throws -> Bool {
        let owned = try fetchSnorkels(ownerProfileID: ownerProfileID, modelContext: modelContext)
        let existing = fetchSnorkelPointers(sourceActivityID: source.activityID, modelContext: modelContext)
            .filter { row in
                row.sourceOwnerFirebaseUID == source.ownerFirebaseUID
                    && row.sourceMediaID == source.mediaID
                    && owned.contains { $0.id == row.snorkelActivityID }
            }
        if !adopted {
            for row in existing {
                guard let snorkel = owned.first(where: { $0.id == row.snorkelActivityID }) else { continue }
                try SnorkelActivityMediaStorage.removeMedia(
                    row,
                    from: snorkel,
                    owner: owner,
                    modelContext: modelContext
                )
            }
            return true
        }
        if !existing.isEmpty { return true }
        guard let destinationID = matchedActivityID(
            sharedStart: sharedStart,
            siteName: siteName,
            activityKind: .snorkel,
            sourceActivityID: source.activityID,
            ownerProfileID: ownerProfileID,
            modelContext: modelContext
        ), let snorkel = owned.first(where: { $0.id == destinationID }) else {
            return false
        }
        let row = SnorkelMediaPhoto(
            sortOrder: snorkel.mediaPhotos.count,
            mediaKind: source.kind,
            capturedAt: source.capturedAt ?? sharedStart,
            sourceOwnerFirebaseUID: source.ownerFirebaseUID,
            sourceActivityID: source.activityID,
            sourceMediaID: source.mediaID,
            sourceThumbnailURL: source.thumbnailURL,
            sourceContentURL: source.contentURL,
            snorkelActivity: snorkel
        )
        snorkel.mediaPhotos.append(row)
        modelContext.insert(row)
        try modelContext.save()
        DiveActivityMediaStorage.postMediaDidChange()
        return true
    }

    private static func ownedActivityIDs(
        ownerProfileID: UUID,
        modelContext: ModelContext,
        kind: FriendSharedActivityKind
    ) -> Set<UUID> {
        switch kind {
        case .scubaDive:
            return Set((try? fetchDives(ownerProfileID: ownerProfileID, modelContext: modelContext))?.map(\.id) ?? [])
        case .snorkel:
            return Set((try? fetchSnorkels(ownerProfileID: ownerProfileID, modelContext: modelContext))?.map(\.id) ?? [])
        }
    }

    private static func fetchDives(
        ownerProfileID: UUID,
        modelContext: ModelContext
    ) throws -> [DiveActivity] {
        try modelContext.fetch(
            FetchDescriptor<DiveActivity>(
                predicate: #Predicate { $0.ownerProfileID == ownerProfileID }
            )
        )
    }

    private static func fetchSnorkels(
        ownerProfileID: UUID,
        modelContext: ModelContext
    ) throws -> [SnorkelActivity] {
        try modelContext.fetch(
            FetchDescriptor<SnorkelActivity>(
                predicate: #Predicate { $0.ownerProfileID == ownerProfileID }
            )
        )
    }

    private static func fetchDivePointers(
        sourceActivityID: String,
        modelContext: ModelContext
    ) -> [DiveMediaPhoto] {
        (try? modelContext.fetch(
            FetchDescriptor<DiveMediaPhoto>(
                predicate: #Predicate { $0.sourceActivityID == sourceActivityID }
            )
        )) ?? []
    }

    private static func fetchSnorkelPointers(
        sourceActivityID: String,
        modelContext: ModelContext
    ) -> [SnorkelMediaPhoto] {
        (try? modelContext.fetch(
            FetchDescriptor<SnorkelMediaPhoto>(
                predicate: #Predicate { $0.sourceActivityID == sourceActivityID }
            )
        )) ?? []
    }
}
