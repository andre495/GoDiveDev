import FirebaseAuth
import FirebaseFirestore
import Foundation
import os
import SwiftData

/// Publishes and reads per-member trip activity projections (`users/{uid}/tripActivityShares/{tripId}`).
enum GoDiveTripActivityShareSync: Sendable {
    nonisolated static let subcollection = "tripActivityShares"
    nonisolated static let activitiesSubcollection = "activities"
    nonisolated static let shareActivitiesField = "shareActivities"

    private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "TripActivityShare")

    struct MemberActivities: Sendable {
        var friendUID: String
        var optedOut: Bool
        var dives: [GoDiveSharedDiveProjectionMapping.FriendVisibleDive]
    }

    @MainActor
    static func syncOwnedContribution(
        for trip: DiveTrip,
        modelContext: ModelContext
    ) async {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty else { return }
        guard let ownerID = trip.ownerProfileID else { return }

        let shared = TripActivitySharePresentation.isSharedTrip(
            isAcceptedInvitee: DiveTripShareLineagePresentation.isAcceptedInvite(trip),
            sharedWithFriendCount: trip.sharedWithFriendUIDs.count,
            goDiveBuddyCount: TripActivitySharePresentation.goDiveBuddyCount(
                linkedUIDs: DiveTripPlannedBuddyLinking.plannedBuddies(for: trip).map {
                    DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: $0)
                }
            )
        )
        guard TripActivitySharePresentation.shouldSyncRemote(
            isSharedTrip: shared,
            didPublishTripActivities: trip.didPublishTripActivities
        ) else { return }

        let canonicalID = TripActivitySharePresentation.canonicalTripID(
            localTripID: trip.id,
            sharedTripSourceID: trip.sharedTripSourceID
        )
        if !DiveTripShareLineagePresentation.isSharedInviteeCopy(trip),
           !trip.sharedWithFriendUIDs.isEmpty {
            await GoDiveTripShareSync.publishActivityMemberUIDs(ownerUID: uid, trip: trip)
        }
        let parent = activitiesParent(ownerUID: uid, canonicalTripID: canonicalID)
        let publish = TripActivitySharePresentation.shouldPublish(
            isSharedTrip: shared,
            sharesActivities: trip.sharesActivitiesWithTripBuddies
        )

        if !publish {
            await clearActivities(parent: parent)
            if trip.didPublishTripActivities {
                trip.didPublishTripActivities = false
                try? modelContext.save()
            }
            return
        }

        let snorkels = snorkelsInWindow(for: trip, ownerID: ownerID, modelContext: modelContext)
        let dives = trip.linkedActivities.filter { $0.ownerProfileID == ownerID }
        let keepIDs = Set(dives.map(\.id.uuidString) + snorkels.map(\.id.uuidString))

        do {
            let existing = try await parent.collection(activitiesSubcollection).getDocuments()
            for document in existing.documents where !keepIDs.contains(document.documentID) {
                try await document.reference.delete()
            }
            for dive in dives {
                guard !Task.isCancelled else { return }
                let fields = await GoDiveSharedDiveProjectionSync.tripActivityShareFields(
                    from: dive,
                    ownerUID: uid,
                    modelContext: modelContext
                )
                try await parent.collection(activitiesSubcollection)
                    .document(dive.id.uuidString)
                    .setData(fields, merge: true)
            }
            for snorkel in snorkels {
                guard !Task.isCancelled else { return }
                let fields = await GoDiveSharedDiveProjectionSync.tripActivityShareFields(
                    from: snorkel,
                    ownerUID: uid,
                    modelContext: modelContext
                )
                try await parent.collection(activitiesSubcollection)
                    .document(snorkel.id.uuidString)
                    .setData(fields, merge: true)
            }
            try await parent.setData(
                [
                    shareActivitiesField: true,
                    "schemaVersion": 1,
                    "updatedAt": FieldValue.serverTimestamp(),
                ],
                merge: true
            )
            if !trip.didPublishTripActivities {
                trip.didPublishTripActivities = true
                try? modelContext.save()
            }
        } catch {
            log.error("Trip activity share publish failed: \(String(describing: error), privacy: .private)")
        }
    }

    nonisolated static func fetchMemberActivities(
        canonicalTripID: String,
        memberUIDs: [String]
    ) async -> [MemberActivities] {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return [] }
        guard await waitUntilSignedIn() else { return [] }
        let tripID = canonicalTripID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tripID.isEmpty else { return [] }

        var results: [MemberActivities] = []
        results.reserveCapacity(memberUIDs.count)
        await withTaskGroup(of: MemberActivities?.self) { group in
            for uid in memberUIDs {
                group.addTask {
                    await fetchOneMember(ownerUID: uid, canonicalTripID: tripID)
                }
            }
            for await member in group {
                if let member {
                    results.append(member)
                }
            }
        }
        let order = Dictionary(uniqueKeysWithValues: memberUIDs.enumerated().map { ($1, $0) })
        return results.sorted { lhs, rhs in
            (order[lhs.friendUID] ?? 0) < (order[rhs.friendUID] ?? 0)
        }
    }

    private static func fetchOneMember(
        ownerUID: String,
        canonicalTripID: String
    ) async -> MemberActivities? {
        let uid = ownerUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty else { return nil }
        let parent = activitiesParent(ownerUID: uid, canonicalTripID: canonicalTripID)
        do {
            let parentSnap = try await parent.getDocument()
            if parentSnap.exists, parentSnap.data()?[shareActivitiesField] as? Bool == false {
                return MemberActivities(friendUID: uid, optedOut: true, dives: [])
            }
            let snap = try await parent.collection(activitiesSubcollection).getDocuments()
            let dives = snap.documents.map {
                GoDiveSharedDiveProjectionMapping.parseFriendVisibleDive(
                    id: $0.documentID,
                    data: $0.data()
                )
            }
            return MemberActivities(
                friendUID: uid,
                optedOut: false,
                dives: LogbookBuddyFeedPresentation.sortFriendVisibleDivesNewestFirst(dives)
            )
        } catch {
            log.error("Trip activity share fetch failed: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    @MainActor
    private static func clearActivities(parent: DocumentReference) async {
        do {
            let existing = try await parent.collection(activitiesSubcollection).getDocuments()
            for document in existing.documents {
                try await document.reference.delete()
            }
            try await parent.setData(
                [
                    shareActivitiesField: false,
                    "schemaVersion": 1,
                    "updatedAt": FieldValue.serverTimestamp(),
                ],
                merge: true
            )
        } catch {
            log.error("Trip activity share clear failed: \(String(describing: error), privacy: .private)")
        }
    }

    private static func activitiesParent(
        ownerUID: String,
        canonicalTripID: String
    ) -> DocumentReference {
        Firestore.firestore()
            .collection("users")
            .document(ownerUID)
            .collection(subcollection)
            .document(canonicalTripID)
    }

    @MainActor
    private static func snorkelsInWindow(
        for trip: DiveTrip,
        ownerID: UUID,
        modelContext: ModelContext
    ) -> [SnorkelActivity] {
        let descriptor = FetchDescriptor<SnorkelActivity>(
            predicate: #Predicate { $0.ownerProfileID == ownerID }
        )
        let snorkels = (try? modelContext.fetch(descriptor)) ?? []
        let allowed = Set(
            TripActivitySharePresentation.idsInTripWindow(
                snorkels.map { .init(id: $0.id, start: $0.startTime) },
                tripStart: trip.startDate,
                tripEnd: trip.endDate
            )
        )
        return snorkels.filter { allowed.contains($0.id) }
    }

    /// Shared trips whose published activities changed with this save (linked dives, in-window snorkels, their media and sightings).
    @MainActor
    static func affectedTripIDs(
        from models: [any PersistentModel],
        ownerProfileID: UUID,
        trips: [DiveTrip],
        calendar: Calendar = .current
    ) -> [UUID] {
        let shared = trips.filter { trip in
            trip.ownerProfileID == ownerProfileID && shouldSync(trip)
        }
        var ids = Set<UUID>()

        func consider(_ trip: DiveTrip?) {
            guard let trip, trip.ownerProfileID == ownerProfileID, shouldSync(trip) else { return }
            ids.insert(trip.id)
        }

        func considerSnorkel(_ snorkel: SnorkelActivity) {
            guard snorkel.ownerProfileID == ownerProfileID else { return }
            for trip in shared where DiveTripDateRange.contains(
                snorkel.startTime,
                start: trip.startDate,
                end: trip.endDate,
                calendar: calendar
            ) {
                ids.insert(trip.id)
            }
        }

        for model in models {
            switch model {
            case let trip as DiveTrip:
                consider(trip)
            case let link as DiveTripActivityLink:
                consider(link.trip)
            case let dive as DiveActivity:
                guard dive.ownerProfileID == ownerProfileID else { continue }
                for link in dive.tripActivityLinks {
                    consider(link.trip)
                }
            case let snorkel as SnorkelActivity:
                considerSnorkel(snorkel)
            case let sighting as SightingInstance:
                if let dive = sighting.diveActivity {
                    for link in dive.tripActivityLinks {
                        consider(link.trip)
                    }
                }
                if let snorkel = sighting.snorkelActivity {
                    considerSnorkel(snorkel)
                }
            case let photo as DiveMediaPhoto:
                if let dive = photo.dive {
                    for link in dive.tripActivityLinks {
                        consider(link.trip)
                    }
                }
            case let photo as SnorkelMediaPhoto:
                if let snorkel = photo.snorkelActivity {
                    considerSnorkel(snorkel)
                }
            default:
                break
            }
        }

        return ids.sorted { $0.uuidString < $1.uuidString }
    }

    /// Publishes trip activity shares after a local log save, so buddies see linked dives without opening the trip first.
    @MainActor
    static func scheduleSyncForLocalChanges(
        models: [any PersistentModel],
        ownerProfileID: UUID,
        modelContext: ModelContext
    ) {
        guard models.contains(where: isTripActivityShareRelevant) else { return }
        let trips = (try? modelContext.fetch(FetchDescriptor<DiveTrip>())) ?? []
        let ids = affectedTripIDs(
            from: models,
            ownerProfileID: ownerProfileID,
            trips: trips
        )
        guard !ids.isEmpty else { return }
        pendingTripIDs.formUnion(ids)
        scheduledModelContext = modelContext
        startScheduledFlushIfNeeded()
    }

    @MainActor
    static func cancelScheduledSync() {
        flushTask?.cancel()
        flushTask = nil
        pendingTripIDs = []
        scheduledModelContext = nil
    }

    @MainActor
    private static var pendingTripIDs: Set<UUID> = []
    @MainActor
    private static var flushTask: Task<Void, Never>?
    @MainActor
    private static weak var scheduledModelContext: ModelContext?

    @MainActor
    private static func startScheduledFlushIfNeeded() {
        guard flushTask == nil else { return }
        guard !pendingTripIDs.isEmpty, scheduledModelContext != nil else { return }
        flushTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            let ids = pendingTripIDs
            let context = scheduledModelContext
            pendingTripIDs = []
            if !Task.isCancelled, let context {
                let trips = (try? context.fetch(FetchDescriptor<DiveTrip>())) ?? []
                for trip in trips where ids.contains(trip.id) {
                    if Task.isCancelled { break }
                    await syncOwnedContribution(for: trip, modelContext: context)
                }
            }
            flushTask = nil
            startScheduledFlushIfNeeded()
        }
    }

    @MainActor
    private static func shouldSync(_ trip: DiveTrip) -> Bool {
        let shared = TripActivitySharePresentation.isSharedTrip(
            isAcceptedInvitee: DiveTripShareLineagePresentation.isAcceptedInvite(trip),
            sharedWithFriendCount: trip.sharedWithFriendUIDs.count,
            goDiveBuddyCount: TripActivitySharePresentation.goDiveBuddyCount(
                linkedUIDs: DiveTripPlannedBuddyLinking.plannedBuddies(for: trip).map {
                    DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: $0)
                }
            )
        )
        return TripActivitySharePresentation.shouldSyncRemote(
            isSharedTrip: shared,
            didPublishTripActivities: trip.didPublishTripActivities
        )
    }

    private static func isTripActivityShareRelevant(_ model: any PersistentModel) -> Bool {
        model is DiveTrip
            || model is DiveTripActivityLink
            || model is DiveActivity
            || model is SnorkelActivity
            || model is SightingInstance
            || model is DiveMediaPhoto
            || model is SnorkelMediaPhoto
    }

    static func waitUntilSignedIn() async -> Bool {
        if Auth.auth().currentUser != nil { return true }
        guard GoDiveFirebaseBootstrap.isConfigured else { return false }
        for _ in 0..<8 {
            if Task.isCancelled { return false }
            try? await Task.sleep(for: .milliseconds(250))
            if Auth.auth().currentUser != nil { return true }
        }
        return Auth.auth().currentUser != nil
    }
}
