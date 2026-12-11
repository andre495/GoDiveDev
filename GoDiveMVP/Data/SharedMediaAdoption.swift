import Foundation
import SwiftData

/// A tagged buddy's pointer to media that still belongs to the original poster.
///
/// The poster's Photos pointer stays on their activity. Checking the corner box on that
/// shared activity inserts a second row on the buddy's own dive or snorkel. The new row
/// stores the poster's identity and the shared media URLs. It does not copy the file
/// into the buddy's Photos library.
enum SharedMediaAdoption: Sendable {

    /// How far a buddy's logged start may sit from the shared activity when the time windows do not overlap.
    nonisolated static let matchingStartWindow: TimeInterval = 6 * 60 * 60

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
        var durationMinutes: Int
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

    /// Overlapping logged activities win. Otherwise the closest start inside **`matchingStartWindow`**.
    nonisolated static func destinationActivityID(
        sharedStart: Date,
        sharedDurationMinutes: Int,
        candidates: [ActivityCandidate]
    ) -> UUID? {
        guard !candidates.isEmpty else { return nil }
        let sharedEnd = sharedStart.addingTimeInterval(seconds(fromMinutes: sharedDurationMinutes))
        let overlapping = candidates.filter { candidate in
            let candidateEnd = candidate.startTime.addingTimeInterval(
                seconds(fromMinutes: candidate.durationMinutes)
            )
            return candidate.startTime < sharedEnd && sharedStart < candidateEnd
        }
        let pool = overlapping.isEmpty
            ? candidates.filter {
                abs($0.startTime.timeIntervalSince(sharedStart)) <= matchingStartWindow
            }
            : overlapping
        return pool.min { lhs, rhs in
            let left = abs(lhs.startTime.timeIntervalSince(sharedStart))
            let right = abs(rhs.startTime.timeIntervalSince(sharedStart))
            if left == right {
                return lhs.id.uuidString < rhs.id.uuidString
            }
            return left < right
        }?.id
    }

    nonisolated private static func seconds(fromMinutes minutes: Int) -> TimeInterval {
        TimeInterval(max(minutes, 0) * 60)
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
    static func setAdopted(
        _ adopted: Bool,
        source: SharedMediaAdoption.Source,
        activityKind: FriendSharedActivityKind,
        sharedStart: Date,
        sharedDurationMinutes: Int,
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
                sharedDurationMinutes: sharedDurationMinutes,
                ownerProfileID: ownerProfileID,
                owner: owner,
                modelContext: modelContext
            )
        case .snorkel:
            return try setSnorkelAdopted(
                adopted,
                source: normalizedSource,
                sharedStart: sharedStart,
                sharedDurationMinutes: sharedDurationMinutes,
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
        sharedDurationMinutes: Int,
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
        let candidates = owned.map {
            SharedMediaAdoption.ActivityCandidate(
                id: $0.id,
                startTime: $0.startTime,
                durationMinutes: $0.durationMinutes
            )
        }
        guard let destinationID = SharedMediaAdoption.destinationActivityID(
            sharedStart: sharedStart,
            sharedDurationMinutes: sharedDurationMinutes,
            candidates: candidates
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
        sharedDurationMinutes: Int,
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
        let candidates = owned.map {
            SharedMediaAdoption.ActivityCandidate(
                id: $0.id,
                startTime: $0.startTime,
                durationMinutes: $0.durationMinutes
            )
        }
        guard let destinationID = SharedMediaAdoption.destinationActivityID(
            sharedStart: sharedStart,
            sharedDurationMinutes: sharedDurationMinutes,
            candidates: candidates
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
