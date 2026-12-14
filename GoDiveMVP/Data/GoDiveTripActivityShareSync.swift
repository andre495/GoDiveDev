import FirebaseAuth
import FirebaseFirestore
import Foundation
import os
import SwiftData

/// Publishes and reads per-member trip activity projections (`users/{uid}/tripActivityShares/{tripId}`).
///
/// Documents newer than this build’s schema are skipped. A member still on the previous app has no parent doc; their friend-shared dives in the trip dates are used instead.
enum GoDiveTripActivityShareSync: Sendable {
    nonisolated static let subcollection = "tripActivityShares"
    nonisolated static let activitiesSubcollection = "activities"
    nonisolated static let shareActivitiesField = "shareActivities"
    /// Canonical trip owner. Rules use this to find `sharedTrips.activityMemberUIDs` when the reader is not friends with the publisher.
    nonisolated static let sharedTripOwnerUIDField = "sharedTripOwnerUID"
    /// Parent doc version. Activity rows use the shared-dive projection schema, which can move independently.
    nonisolated static let parentSchemaVersion = 1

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
        let tripID = trip.id
        let requestID = UUID()
        publishRequests[tripID] = requestID
        let previous = publishChains[tripID]
        let task = Task { @MainActor in
            await previous?.value
            guard publishRequests[tripID] == requestID else { return }
            await performSync(tripID: tripID, requestID: requestID, modelContext: modelContext)
        }
        publishChains[tripID] = task
        await task.value
        if publishRequests[tripID] == requestID {
            publishChains[tripID] = nil
        }
    }

    nonisolated static func fetchMemberActivities(
        canonicalTripID: String,
        memberUIDs: [String],
        tripStart: Date,
        tripEnd: Date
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
                    await fetchOneMember(
                        ownerUID: uid,
                        canonicalTripID: tripID,
                        tripStart: tripStart,
                        tripEnd: tripEnd
                    )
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
        canonicalTripID: String,
        tripStart: Date,
        tripEnd: Date
    ) async -> MemberActivities? {
        let uid = ownerUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty else { return nil }
        let parent = activitiesParent(ownerUID: uid, canonicalTripID: canonicalTripID)
        do {
            let parentSnap = try await parent.getDocument()
            let parentData = parentSnap.data() ?? [:]
            let optedOut = TripActivitySharePresentation.memberOptedOutOfTripActivities(
                parentExists: parentSnap.exists,
                parentSchemaVersion: GoDiveDocumentSchemaCompatibility.schemaVersion(in: parentData),
                maxParentSchemaVersion: parentSchemaVersion,
                shareActivities: optionalBool(parentData[shareActivitiesField])
            )
            if optedOut {
                return MemberActivities(friendUID: uid, optedOut: true, dives: [])
            }
            let snap = try await parent.collection(activitiesSubcollection).getDocuments()
            var sawNewerSchema = false
            var tripScoped: [GoDiveSharedDiveProjectionMapping.FriendVisibleDive] = []
            tripScoped.reserveCapacity(snap.documents.count)
            for document in snap.documents {
                let data = document.data()
                let version = GoDiveDocumentSchemaCompatibility.schemaVersion(in: data)
                guard GoDiveDocumentSchemaCompatibility.isReadable(
                    schemaVersion: version,
                    maxSupported: GoDiveSharedDiveProjectionMapping.schemaVersion
                ) else {
                    sawNewerSchema = true
                    continue
                }
                tripScoped.append(
                    GoDiveSharedDiveProjectionMapping.parseFriendVisibleDive(
                        id: document.documentID,
                        data: data
                    )
                )
            }
            let legacy = tripScoped.isEmpty && !parentSnap.exists && !sawNewerSchema
                ? await GoDiveSharedDiveProjectionSync.fetchFriendSharedDives(friendUID: uid)
                : []
            let dives = TripDetailBuddyActivitiesPresentation.activitiesForSharedTrip(
                tripScoped: tripScoped,
                optedOut: false,
                parentExists: parentSnap.exists,
                legacyFriendFeed: legacy,
                tripStart: tripStart,
                tripEnd: tripEnd
            )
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
    private static func clearActivities(
        parent: DocumentReference,
        sharedTripOwnerUID: String
    ) async {
        do {
            let existing = try await parent.collection(activitiesSubcollection).getDocuments()
            for document in existing.documents {
                try await document.reference.delete()
            }
            try await parent.setData(
                [
                    shareActivitiesField: false,
                    sharedTripOwnerUIDField: sharedTripOwnerUID,
                    "schemaVersion": parentSchemaVersion,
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

    /// Shared trips whose published activities changed with this save (linked or in-window dives, in-window snorkels, their media and sightings).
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

        func considerLink(_ link: DiveTripActivityLink) {
            if let trip = link.trip {
                consider(trip)
                return
            }
            guard let tripID = link.tripID else { return }
            consider(trips.first { $0.id == tripID })
        }

        func considerOwnedDive(_ dive: DiveActivity) {
            guard dive.ownerProfileID == ownerProfileID else { return }
            let links = dive.tripActivityLinks
            if links.isEmpty {
                for trip in shared where DiveTripDateRange.contains(
                    dive.startTime,
                    start: trip.startDate,
                    end: trip.endDate,
                    calendar: calendar
                ) {
                    ids.insert(trip.id)
                }
            } else {
                for link in links {
                    considerLink(link)
                }
            }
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
                considerLink(link)
            case let dive as DiveActivity:
                considerOwnedDive(dive)
            case let snorkel as SnorkelActivity:
                considerSnorkel(snorkel)
            case let sighting as SightingInstance:
                if let dive = sighting.diveActivity {
                    considerOwnedDive(dive)
                }
                if let snorkel = sighting.snorkelActivity {
                    considerSnorkel(snorkel)
                }
            case let photo as DiveMediaPhoto:
                if let dive = photo.dive {
                    considerOwnedDive(dive)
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

    @MainActor
    private static var publishRequests: [UUID: UUID] = [:]
    @MainActor
    private static var publishChains: [UUID: Task<Void, Never>] = [:]

    @MainActor
    private static func performSync(
        tripID: UUID,
        requestID: UUID,
        modelContext: ModelContext
    ) async {
        func isLatest() -> Bool { publishRequests[tripID] == requestID }

        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty else { return }
        guard let trip = (try? modelContext.fetch(FetchDescriptor<DiveTrip>()))?.first(where: { $0.id == tripID }) else {
            return
        }
        guard let ownerID = trip.ownerProfileID else { return }
        guard isLatest() else { return }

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
        guard isLatest() else { return }

        let parent = activitiesParent(ownerUID: uid, canonicalTripID: canonicalID)
        let tripOwnerUID = TripActivitySharePresentation.sharedTripOwnerUID(
            currentUID: uid,
            sharedFromFirebaseUID: trip.sharedFromFirebaseUID
        )
        let publish = TripActivitySharePresentation.shouldPublish(
            isSharedTrip: shared,
            sharesActivities: trip.sharesActivitiesWithTripBuddies,
            preferenceConfigured: trip.hasTripActivitySharePreference
        )

        if !publish {
            await clearActivities(parent: parent, sharedTripOwnerUID: tripOwnerUID)
            if trip.didPublishTripActivities {
                trip.didPublishTripActivities = false
                try? modelContext.save()
            }
            return
        }

        if !trip.hasTripActivitySharePreference {
            trip.sharesActivitiesWithTripBuddies = true
            trip.hasTripActivitySharePreference = true
            try? modelContext.save()
        }

        let snorkels = snorkelsInWindow(for: trip, ownerID: ownerID, modelContext: modelContext)
        let dives = divesToPublish(for: trip, ownerID: ownerID, modelContext: modelContext)
        let keepIDs = Set(dives.map(\.id.uuidString) + snorkels.map(\.id.uuidString))

        do {
            let wrote = try await writeActivities(
                dives: dives,
                snorkels: snorkels,
                ownerUID: uid,
                parent: parent,
                modelContext: modelContext,
                uploadsMedia: false,
                isLatest: isLatest
            )
            guard wrote, isLatest() else { return }

            let existing = try await parent.collection(activitiesSubcollection).getDocuments()
            guard isLatest() else { return }
            for document in existing.documents where !keepIDs.contains(document.documentID) {
                try await document.reference.delete()
            }
            try await parent.setData(
                [
                    shareActivitiesField: true,
                    sharedTripOwnerUIDField: tripOwnerUID,
                    "schemaVersion": parentSchemaVersion,
                    "updatedAt": FieldValue.serverTimestamp(),
                ],
                merge: true
            )
            if !trip.didPublishTripActivities {
                trip.didPublishTripActivities = true
                try? modelContext.save()
            }
            guard isLatest() else { return }
            _ = try await writeActivities(
                dives: dives,
                snorkels: snorkels,
                ownerUID: uid,
                parent: parent,
                modelContext: modelContext,
                uploadsMedia: true,
                isLatest: isLatest
            )
        } catch {
            log.error("Trip activity share publish failed: \(String(describing: error), privacy: .private)")
        }
    }

    @MainActor
    private static func divesToPublish(
        for trip: DiveTrip,
        ownerID: UUID,
        modelContext: ModelContext
    ) -> [DiveActivity] {
        let owned = (try? DiveActivityOwnership.activities(
            forOwnerProfileID: ownerID,
            modelContext: modelContext
        )) ?? []
        let candidates = owned.map { dive in
            TripActivitySharePresentation.DivePublishCandidate(
                id: dive.id,
                start: dive.startTime,
                linkedTripIDs: dive.tripActivityLinks.compactMap(\.tripID)
            )
        }
        let allowed = Set(
            TripActivitySharePresentation.diveIDsToPublish(
                candidates,
                on: trip.id,
                tripStart: trip.startDate,
                tripEnd: trip.endDate
            )
        )
        return owned.filter { allowed.contains($0.id) }
    }

    @MainActor
    private static func writeActivities(
        dives: [DiveActivity],
        snorkels: [SnorkelActivity],
        ownerUID: String,
        parent: DocumentReference,
        modelContext: ModelContext,
        uploadsMedia: Bool,
        isLatest: @escaping () -> Bool
    ) async throws -> Bool {
        let collection = parent.collection(activitiesSubcollection)
        for dive in dives {
            guard isLatest() else { return false }
            let fields = await GoDiveSharedDiveProjectionSync.tripActivityShareFields(
                from: dive,
                ownerUID: ownerUID,
                modelContext: modelContext,
                uploadsMedia: uploadsMedia
            )
            guard isLatest() else { return false }
            try await collection.document(dive.id.uuidString).setData(fields, merge: true)
        }
        for snorkel in snorkels {
            guard isLatest() else { return false }
            let fields = await GoDiveSharedDiveProjectionSync.tripActivityShareFields(
                from: snorkel,
                ownerUID: ownerUID,
                modelContext: modelContext,
                uploadsMedia: uploadsMedia
            )
            guard isLatest() else { return false }
            try await collection.document(snorkel.id.uuidString).setData(fields, merge: true)
        }
        return isLatest()
    }

    nonisolated private static func optionalBool(_ value: Any?) -> Bool? {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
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
