import Foundation
import SwiftData
import Testing
@testable import GoDiveMVP

struct TripActivitySharePresentationTests {

    @Test func tripPagesUseMeAndAllSegments() {
        #expect(TripActivitiesFeedScope.allCases.map(\.segmentTitle) == ["Me", "All"])
        #expect(TripMediaFeedScope.allCases.map(\.segmentTitle) == ["Me", "All"])
        #expect(TripMarineLifeFeedScope.allCases.map(\.segmentTitle) == ["Me", "All"])
        #expect(TripActivitiesFeedScope.me.systemImage == "book.closed.fill")
        #expect(TripActivitiesFeedScope.all.systemImage == "person.2.fill")
        #expect(TripMediaFeedScope.myMedia.systemImage == "book.closed.fill")
        #expect(TripMediaFeedScope.allMedia.systemImage == "person.2.fill")
        #expect(TripMarineLifeFeedScope.me.systemImage == "book.closed.fill")
        #expect(TripMarineLifeFeedScope.all.systemImage == "person.2.fill")
        #expect(TripActivitiesFeedScope.defaultScope == .me)
        #expect(TripMediaFeedScope.defaultScope == .myMedia)
        #expect(TripMarineLifeFeedScope.defaultScope == .me)
    }

    @Test func activityShareControlIsOnlyOnSharedTrips() {
        #expect(TripActivitySharePresentation.showsActivityShareControl(isSharedTrip: true))
        #expect(!TripActivitySharePresentation.showsActivityShareControl(isSharedTrip: false))
    }

    @Test func goDiveBuddyOnTheRosterMakesTheTripShared() {
        #expect(
            TripActivitySharePresentation.isSharedTrip(
                isAcceptedInvitee: false,
                sharedWithFriendCount: 0,
                goDiveBuddyCount: 1
            )
        )
        #expect(
            !TripActivitySharePresentation.isSharedTrip(
                isAcceptedInvitee: false,
                sharedWithFriendCount: 0,
                goDiveBuddyCount: 0
            )
        )
        #expect(TripActivitySharePresentation.goDiveBuddyCount(linkedUIDs: [nil, " ", "uid-a"]) == 1)
    }

    @Test func emptyBuddyContributionUsesThePagePlaceholder() {
        #expect(TripActivitySharePresentation.buddyActivitiesPlaceholder == "No Activities added by Buddies yet.")
        #expect(TripActivitySharePresentation.buddyMarineLifePlaceholder == "No Marine Life added by Buddies yet.")
        #expect(TripActivitySharePresentation.buddyMediaPlaceholder == "No Media added by Buddies yet.")
    }

    @Test func sharedTripWhenAcceptedOrOwnerHasInvitedFriends() {
        #expect(
            TripActivitySharePresentation.isSharedTrip(
                isAcceptedInvitee: true,
                sharedWithFriendCount: 0
            )
        )
        #expect(
            TripActivitySharePresentation.isSharedTrip(
                isAcceptedInvitee: false,
                sharedWithFriendCount: 1
            )
        )
        #expect(
            !TripActivitySharePresentation.isSharedTrip(
                isAcceptedInvitee: false,
                sharedWithFriendCount: 0
            )
        )
    }

    @Test func activitySharingPublishesOnlyWhileTheTripIsSharedAndTheMemberOptsIn() {
        #expect(
            TripActivitySharePresentation.shouldPublish(
                isSharedTrip: true,
                sharesActivities: true
            )
        )
        #expect(
            !TripActivitySharePresentation.shouldPublish(
                isSharedTrip: true,
                sharesActivities: false
            )
        )
        #expect(
            TripActivitySharePresentation.shouldSyncRemote(
                isSharedTrip: false,
                didPublishTripActivities: true
            )
        )
        #expect(
            !TripActivitySharePresentation.shouldSyncRemote(
                isSharedTrip: false,
                didPublishTripActivities: false
            )
        )
    }

    @Test func canonicalTripIDUsesTheSharerTripForInviteeCopies() {
        let local = UUID()
        #expect(
            TripActivitySharePresentation.canonicalTripID(
                localTripID: local,
                sharedTripSourceID: "  sharer-trip  "
            ) == "sharer-trip"
        )
        #expect(
            TripActivitySharePresentation.canonicalTripID(
                localTripID: local,
                sharedTripSourceID: nil
            ) == local.uuidString
        )
    }

    @Test func memberListExcludesTheSignedInUserAndDropsOptOuts() {
        let members = TripActivitySharePresentation.memberUIDs(
            from: .init(
                plannedBuddyUIDs: ["buddy-a", " me "],
                sharedFromFirebaseUID: "sharer",
                sharedWithFriendUIDs: ["buddy-a", "buddy-b"],
                acceptedFriendUIDs: ["buddy-c"],
                publishedMemberUIDs: ["buddy-c", "buddy-d"],
                currentUID: "me"
            )
        )
        #expect(members == ["buddy-a", "sharer", "buddy-b", "buddy-c", "buddy-d"])
        #expect(
            TripActivitySharePresentation.visibleMemberUIDs(
                memberUIDs: members,
                optedOutUIDs: ["buddy-b"]
            ) == ["buddy-a", "sharer", "buddy-c", "buddy-d"]
        )
    }

    @Test func tripShareIncludesMediaAndOmitsNotes() {
        let options = TripActivitySharePresentation.shareOptions()
        #expect(options.includeMedia)
        #expect(!options.includeNotes)
        #expect(!options.restrictsMediaToExplicitSelection)
    }

    @Test func snorkelsOutsideTheTripWindowAreLeftOffTheTrip() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 6, day: 3))!
        let inside = UUID()
        let outside = UUID()
        let rows = TripActivitySharePresentation.ownSnorkelRows(
            from: [
                .init(id: outside, start: calendar.date(from: DateComponents(year: 2026, month: 5, day: 1))!),
                .init(id: inside, start: calendar.date(from: DateComponents(year: 2026, month: 6, day: 2))!),
            ],
            siteNameByID: [inside: "House Reef"],
            tripStart: start,
            tripEnd: end,
            calendar: calendar
        )
        #expect(rows.map(\.id) == [inside])
        #expect(rows.first?.siteName == "House Reef")
    }

    @Test func allMediaGridKeepsOwnPhotosThenBuddyMediaWithSharerNames() {
        let ownID = UUID()
        let buddyDive = GoDiveSharedDiveProjectionMapping.parseFriendVisibleDive(
            id: "dive-1",
            data: [
                "activityKind": "snorkel",
                "siteName": "Reef",
                "mediaItems": [[
                    "mediaId": "photo-9",
                    "kind": "photo",
                    "thumbnailURL": "https://firebasestorage.googleapis.com/v0/b/godive-1cff8.appspot.com/o/a.jpg",
                ] as [String: Any]],
            ] as [String: Any]
        )
        let row = LogbookBuddyFeedPresentation.Row(
            id: "buddy_dive-1",
            friendUID: "buddy",
            friendDisplayName: "Ava",
            friendPhotoURL: "https://example.com/a.jpg",
            dive: buddyDive
        )
        let items = TripActivitySharePresentation.allMediaItems(
            ownMediaIDs: [ownID],
            ownDisplayName: "  ",
            buddyRows: [row]
        )
        #expect(items.count == 2)
        #expect(items[0].isOwnMedia)
        #expect(items[0].ownMediaID == ownID)
        #expect(items[0].sharerDisplayName == "You")
        #expect(!items[1].isOwnMedia)
        #expect(items[1].sharerDisplayName == "Ava")
        #expect(items[1].sharerPhotoURL == "https://example.com/a.jpg")
        #expect(items[1].buddyActivityID == "dive-1")
        #expect(items[1].id == "buddy-dive-1-photo-9")
        #expect(
            TripActivitySharePresentation.visibleMediaCount(
                scope: .myMedia,
                isSharedTrip: true,
                ownMediaCount: 1,
                buddyRows: [row]
            ) == 1
        )
        #expect(
            TripActivitySharePresentation.visibleMediaCount(
                scope: .allMedia,
                isSharedTrip: true,
                ownMediaCount: 1,
                buddyRows: [row]
            ) == items.count
        )
        #expect(
            TripActivitySharePresentation.visibleMediaCount(
                scope: .allMedia,
                isSharedTrip: false,
                ownMediaCount: 1,
                buddyRows: [row]
            ) == 1
        )
    }

    @Test func sharedTripPagesKeepActivitiesTheBuddyAlreadyPublished() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let tripStart = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let tripEnd = calendar.date(from: DateComponents(year: 2026, month: 6, day: 3))!
        let inside = calendar.date(from: DateComponents(year: 2026, month: 6, day: 2, hour: 9))!
        let outside = calendar.date(from: DateComponents(year: 2026, month: 7, day: 1, hour: 9))!

        func row(id: String, start: Date?) -> LogbookBuddyFeedPresentation.Row {
            LogbookBuddyFeedPresentation.Row(
                id: id,
                friendUID: "buddy",
                friendDisplayName: "Ava",
                friendPhotoURL: nil,
                dive: GoDiveSharedDiveProjectionMapping.FriendVisibleDive(
                    id: id,
                    startTime: start,
                    durationMinutes: nil,
                    maxDepthMeters: nil,
                    siteName: "Reef",
                    locationName: nil,
                    activityTagNames: [],
                    sightings: [],
                    taggedBuddies: [],
                    equipmentSummary: [],
                    mediaPreviews: [],
                    profileTrackBase64: nil
                )
            )
        }

        let kept = TripDetailBuddyActivitiesPresentation.rowsForSharedTripPages([
            row(id: "in", start: inside),
            row(id: "linked-outside-window", start: outside),
            row(id: "linked-without-start", start: nil),
            row(id: " ", start: inside),
        ])
        #expect(kept.map(\.id) == ["in", "linked-outside-window", "linked-without-start"])
        let windowOnly = TripDetailBuddyActivitiesPresentation.rowsInTripWindow(
            kept,
            start: tripStart,
            end: tripEnd,
            calendar: calendar
        )
        #expect(windowOnly.map(\.id) == ["in"])
    }

    @Test func activityMemberListIncludesTheOwnerAndEachInvitedFriend() {
        #expect(
            GoDiveTripShareMapping.activityMemberUIDs(
                ownerUID: " owner ",
                sharedWithFriendUIDs: ["buddy-a", " ", "buddy-a", "buddy-b"]
            ) == ["owner", "buddy-a", "buddy-b"]
        )
        #expect(
            GoDiveTripShareMapping.activityMemberUIDs(
                from: [GoDiveTripShareMapping.activityMemberUIDsField: ["owner", "buddy-a", "buddy-a", " "]]
            ) == ["owner", "buddy-a"]
        )
        #expect(GoDiveTripShareMapping.activityMemberUIDs(from: [:]).isEmpty)
    }

    @Test @MainActor func linkedDiveAndInWindowSnorkelSelectTheSharedTrip() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let profile = UserProfile(appleUserIdentifier: "trip-activity-affect", displayName: "Diver")
        context.insert(profile)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 6, day: 5))!
        let shared = DiveTrip(startDate: start, endDate: end, title: "Shared", owner: profile)
        shared.sharedWithFriendUIDs = ["buddy-a"]
        let personal = DiveTrip(startDate: start, endDate: end, title: "Personal", owner: profile)
        context.insert(shared)
        context.insert(personal)

        let dive = DiveActivity(
            source: .manual,
            startTime: calendar.date(from: DateComponents(year: 2026, month: 6, day: 2, hour: 10))!,
            durationMinutes: 40,
            maxDepthMeters: 12
        )
        dive.ownerProfileID = profile.id
        context.insert(dive)
        _ = DiveTripActivityLinking.link(dive, to: shared, modelContext: context)

        let inWindow = SnorkelActivity(
            startTime: calendar.date(from: DateComponents(year: 2026, month: 6, day: 3, hour: 8))!
        )
        inWindow.ownerProfileID = profile.id
        let outside = SnorkelActivity(
            startTime: calendar.date(from: DateComponents(year: 2026, month: 7, day: 1, hour: 8))!
        )
        outside.ownerProfileID = profile.id
        context.insert(inWindow)
        context.insert(outside)
        try context.save()

        #expect(
            GoDiveTripActivityShareSync.affectedTripIDs(
                from: [dive],
                ownerProfileID: profile.id,
                trips: [shared, personal],
                calendar: calendar
            ) == [shared.id]
        )
        #expect(
            GoDiveTripActivityShareSync.affectedTripIDs(
                from: [inWindow],
                ownerProfileID: profile.id,
                trips: [shared, personal],
                calendar: calendar
            ) == [shared.id]
        )
        #expect(
            GoDiveTripActivityShareSync.affectedTripIDs(
                from: [outside],
                ownerProfileID: profile.id,
                trips: [shared, personal],
                calendar: calendar
            ).isEmpty
        )
    }

    @Test func visibleActivityCountFollowsMeAndAll() {
        #expect(
            TripActivitySharePresentation.visibleActivityCount(
                scope: .me,
                isSharedTrip: true,
                ownDiveCount: 2,
                ownSnorkelCount: 1,
                buddyActivityCount: 4
            ) == 3
        )
        #expect(
            TripActivitySharePresentation.visibleActivityCount(
                scope: .all,
                isSharedTrip: true,
                ownDiveCount: 2,
                ownSnorkelCount: 1,
                buddyActivityCount: 4
            ) == 7
        )
        #expect(
            TripActivitySharePresentation.visibleActivityCount(
                scope: .all,
                isSharedTrip: false,
                ownDiveCount: 2,
                ownSnorkelCount: 1,
                buddyActivityCount: 4
            ) == 3
        )
    }
}
