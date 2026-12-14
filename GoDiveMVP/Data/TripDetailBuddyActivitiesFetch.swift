import Foundation

/// Loads buddy-shared activities for trip detail (network fetch, one UI apply).
enum TripDetailBuddyActivitiesFetch: Sendable {

    @MainActor
    static func loadRows(
        for trip: DiveTrip
    ) async -> [LogbookBuddyFeedPresentation.Row] {
        let planned = DiveTripPlannedBuddyLinking.plannedBuddies(for: trip)
        let friendUIDs = TripDetailBuddyActivitiesPresentation.friendUIDsOnTrip(
            plannedBuddies: planned,
            sharedFromFirebaseUID: trip.sharedFromFirebaseUID
        )
        guard !friendUIDs.isEmpty else { return [] }

        let tripStart = trip.startDate
        let tripEnd = trip.endDate

        // Snapshot friend edges for display names / photos.
        let friends = ((try? await GoDiveFriendGraphService.listFriendEdges()) ?? [])
            .filter { friendUIDs.contains($0.friendUID) }
        var friendByUID = Dictionary(uniqueKeysWithValues: friends.map { ($0.friendUID, $0) })
        for buddy in planned {
            guard let uid = DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: buddy) else {
                continue
            }
            if friendByUID[uid] == nil {
                friendByUID[uid] = GoDiveFriendGraphService.friendEdge(
                    friendUID: uid,
                    displayName: buddy.displayName,
                    photoURL: buddy.linkedPhotoURL
                )
            }
        }
        // Ensure sharer appears even if not in planned roster yet.
        if let sharer = trip.sharedFromFirebaseUID?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !sharer.isEmpty,
           friendByUID[sharer] == nil {
            let profile = await GoDiveFriendGraphService.fetchPublicProfile(uid: sharer)
            friendByUID[sharer] = GoDiveFriendGraphService.friendEdge(
                friendUID: sharer,
                displayName: profile?.displayName ?? "Dive buddy",
                photoURL: profile?.photoURL
            )
        }

        let orderedFriends = friendUIDs.compactMap { friendByUID[$0] }
        guard !orderedFriends.isEmpty else { return [] }

        var divesByFriendUID: [String: [GoDiveSharedDiveProjectionMapping.FriendVisibleDive]] = [:]
        divesByFriendUID.reserveCapacity(orderedFriends.count)
        await withTaskGroup(of: (String, [GoDiveSharedDiveProjectionMapping.FriendVisibleDive]).self) { group in
            for friend in orderedFriends {
                let uid = friend.friendUID
                group.addTask {
                    let dives = await GoDiveSharedDiveProjectionSync.fetchFriendSharedDives(friendUID: uid)
                    return (uid, dives)
                }
            }
            for await (uid, dives) in group {
                divesByFriendUID[uid] = dives
            }
        }

        let baseRows = LogbookBuddyFeedPresentation.rows(
            friends: orderedFriends,
            divesByFriendUID: divesByFriendUID
        )
        return TripDetailBuddyActivitiesPresentation.rowsInTripWindow(
            baseRows,
            start: tripStart,
            end: tripEnd
        )
    }

    /// Activities members published for this shared trip. Opted-out members are omitted.
    @MainActor
    static func loadSharedTripRows(
        for trip: DiveTrip
    ) async -> [LogbookBuddyFeedPresentation.Row] {
        let planned = DiveTripPlannedBuddyLinking.plannedBuddies(for: trip)
        let plannedUIDs = planned.compactMap {
            DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: $0)
        }
        let publishedMemberUIDs = await publishedMemberUIDs(for: trip)
        let currentUID = GoDiveFirebaseAuthSession.currentFirebaseUID()
        let memberUIDs = TripActivitySharePresentation.memberUIDs(
            from: .init(
                plannedBuddyUIDs: plannedUIDs,
                sharedFromFirebaseUID: trip.sharedFromFirebaseUID,
                sharedWithFriendUIDs: trip.sharedWithFriendUIDs,
                acceptedFriendUIDs: trip.tripShareAcceptedFriendUIDs,
                publishedMemberUIDs: publishedMemberUIDs,
                currentUID: currentUID
            )
        )
        guard !memberUIDs.isEmpty else { return [] }

        let canonicalID = TripActivitySharePresentation.canonicalTripID(
            localTripID: trip.id,
            sharedTripSourceID: trip.sharedTripSourceID
        )
        let fetched = await GoDiveTripActivityShareSync.fetchMemberActivities(
            canonicalTripID: canonicalID,
            memberUIDs: memberUIDs,
            tripStart: trip.startDate,
            tripEnd: trip.endDate
        )
        let visible = fetched.filter { !$0.optedOut && !$0.dives.isEmpty }
        guard !visible.isEmpty else { return [] }

        let friends = ((try? await GoDiveFriendGraphService.listFriendEdges()) ?? [])
            .filter { edge in visible.contains(where: { $0.friendUID == edge.friendUID }) }
        var friendByUID: [String: GoDiveFriendGraphService.FriendEdge] = [:]
        for edge in friends where friendByUID[edge.friendUID] == nil {
            friendByUID[edge.friendUID] = edge
        }
        for buddy in planned {
            guard let uid = DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: buddy) else {
                continue
            }
            if friendByUID[uid] == nil {
                friendByUID[uid] = GoDiveFriendGraphService.friendEdge(
                    friendUID: uid,
                    displayName: buddy.displayName,
                    photoURL: buddy.linkedPhotoURL
                )
            }
        }
        for member in visible where friendByUID[member.friendUID] == nil {
            let profile = await GoDiveFriendGraphService.fetchPublicProfile(uid: member.friendUID)
            friendByUID[member.friendUID] = GoDiveFriendGraphService.friendEdge(
                friendUID: member.friendUID,
                displayName: profile?.displayName ?? "Dive buddy",
                photoURL: profile?.photoURL
            )
        }

        let orderedFriends = visible.compactMap { friendByUID[$0.friendUID] }
        var divesByFriendUID: [String: [GoDiveSharedDiveProjectionMapping.FriendVisibleDive]] = [:]
        for member in visible {
            divesByFriendUID[member.friendUID] = member.dives
        }
        let baseRows = LogbookBuddyFeedPresentation.rows(
            friends: orderedFriends,
            divesByFriendUID: divesByFriendUID
        )
        return TripDetailBuddyActivitiesPresentation.rowsForSharedTripPages(baseRows)
    }

    /// Co-members recorded on the canonical shared trip. Invitee copies do not store the full roster locally.
    @MainActor
    private static func publishedMemberUIDs(for trip: DiveTrip) async -> [String] {
        let sharer = trip.sharedFromFirebaseUID?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ownerUID = sharer.isEmpty
            ? (GoDiveFirebaseAuthSession.currentFirebaseUID() ?? "")
            : sharer
        guard !ownerUID.isEmpty else { return [] }
        let tripID = TripActivitySharePresentation.canonicalTripID(
            localTripID: trip.id,
            sharedTripSourceID: trip.sharedTripSourceID
        )
        return await GoDiveTripShareSync.fetchActivityMemberUIDs(
            sharerUID: ownerUID,
            tripID: tripID
        )
    }
}
