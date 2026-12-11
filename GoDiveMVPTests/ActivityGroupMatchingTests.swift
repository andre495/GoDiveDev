import Foundation
import Testing
@testable import GoDiveMVP

struct ActivityGroupMatchingTests {
    private let morning = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func chainedStartsAtOneSiteAreOneGroup() {
        let participants = [
            person("a", "Alex", start: 0, site: "Blue Corner"),
            person("b", "Jordan", start: 9, site: "Blue Corner"),
            person("c", "Sam", start: 18, site: "Blue Corner"),
        ]
        let groups = ActivityGroupMatching.matchedGroups(from: participants)
        #expect(groups.count == 1)
        #expect(groups[0].participants.map(\.ownerKey) == ["a", "b", "c"])
        #expect(groups[0].headerLine == "Alex and 2 others recorded a dive")
    }

    @Test func missingSiteDoesNotBridgeTwoNamedSites() {
        let participants = [
            person("a", "Alex", start: 0, site: "Reef One"),
            person("b", "Jordan", start: 9, site: nil),
            person("c", "Sam", start: 18, site: "Reef Two"),
        ]
        let groups = ActivityGroupMatching.matchedGroups(from: participants)
        #expect(groups.count == 1)
        #expect(Set(groups[0].participants.map(\.ownerKey)) == ["a", "b"])
        #expect(groups[0].siteName == "Reef One")
    }

    @Test func blankSitesGroupWithEachOther() {
        let participants = [
            person("a", "Alex", start: 0, site: nil),
            person("b", "Jordan", start: 8, site: nil),
        ]
        let groups = ActivityGroupMatching.matchedGroups(from: participants)
        #expect(groups.count == 1)
        #expect(groups[0].headerLine == "Alex and Jordan recorded a dive")
        #expect(groups[0].siteName == nil)
    }

    @Test func diveDoesNotMatchSnorkel() {
        var snorkel = person("b", "Jordan", start: 2, site: "Blue Corner")
        snorkel.kind = .snorkel
        let groups = ActivityGroupMatching.matchedGroups(from: [
            person("a", "Alex", start: 0, site: "Blue Corner"),
            snorkel,
        ])
        #expect(groups.isEmpty)
    }

    @Test func onePersonDoesNotGroupWithThemselves() {
        let groups = ActivityGroupMatching.matchedGroups(from: [
            person("a", "Alex", start: 0, site: "Blue Corner"),
            person("a", "Alex", start: 5, site: "Blue Corner", documentID: "second"),
        ])
        #expect(groups.isEmpty)
    }

    @Test func viewerIsNamedFirst() {
        var viewer = person("viewer", "You", start: 18, site: "Blue Corner")
        viewer.isViewer = true
        viewer.ownerKey = ActivityGroupMatching.viewerOwnerKey
        let groups = ActivityGroupMatching.matchedGroups(from: [
            person("a", "Alex", start: 0, site: "Blue Corner"),
            person("b", "Jordan", start: 9, site: "Blue Corner"),
            viewer,
        ])
        #expect(groups.count == 1)
        #expect(groups[0].headerLine == "You and 2 others recorded a dive")
        let feed = ActivityGroupMatching.feed(participants: [viewer])
        #expect(feed.isEmpty)
    }

    @Test func buddyFeedGroupsOnlyWhenMultipleFriendsMatch() {
        var viewer = person("viewer", "You", start: 0, site: "Blue Corner")
        viewer.isViewer = true
        viewer.ownerKey = ActivityGroupMatching.viewerOwnerKey
        let alex = person("a", "Alex", start: 2, site: "Blue Corner")
        let jordan = person("b", "Jordan", start: 4, site: "Blue Corner")

        let youAndOneFriend = ActivityGroupMatching.feed(
            participants: [viewer, alex],
            groupsRequireMultipleFriends: true
        )
        #expect(youAndOneFriend == [.single(alex.id)])

        let twoFriends = ActivityGroupMatching.feed(
            participants: [alex, jordan],
            groupsRequireMultipleFriends: true
        )
        guard case .group(let friendsOnly) = twoFriends.first else {
            Issue.record("Expected a friend group")
            return
        }
        #expect(friendsOnly.participants.map(\.ownerKey) == ["a", "b"])
        #expect(friendsOnly.headerLine == "Alex and Jordan recorded a dive")
        #expect(!friendsOnly.includesViewer)

        let youAndTwoFriends = ActivityGroupMatching.feed(
            participants: [viewer, alex, jordan],
            groupsRequireMultipleFriends: true
        )
        guard case .group(let withoutViewer) = youAndTwoFriends.first else {
            Issue.record("Expected a friend group")
            return
        }
        #expect(youAndTwoFriends.count == 1)
        #expect(withoutViewer.participants.map(\.ownerKey) == ["a", "b"])
        #expect(!withoutViewer.includesViewer)
    }

    @Test func optedOutPersonDropsOutAndDoesNotBridge() {
        var middle = person("b", "Jordan", start: 9, site: "Blue Corner")
        middle.optedOut = true
        let groups = ActivityGroupMatching.matchedGroups(from: [
            person("a", "Alex", start: 0, site: "Blue Corner"),
            middle,
            person("c", "Sam", start: 18, site: "Blue Corner"),
        ])
        #expect(groups.isEmpty)
    }

    @Test func inviteConflictsWhenRecipientAlreadyMatches() {
        let existing = ActivityGroupMatching.Participant(
            id: "viewer-dive-1",
            activityDocumentID: "1",
            ownerKey: ActivityGroupMatching.viewerOwnerKey,
            displayName: "You",
            isViewer: true,
            kind: .dive,
            start: morning,
            siteName: "Blue Corner",
            locationName: nil,
            optedOut: false
        )
        let incoming = ActivityGroupMatching.Participant(
            id: "incoming",
            activityDocumentID: "other",
            ownerKey: "incoming",
            displayName: "Alex",
            isViewer: false,
            kind: .dive,
            start: morning.addingTimeInterval(5 * 60),
            siteName: "Blue Corner",
            locationName: nil,
            optedOut: false
        )
        #expect(ActivityGroupMatching.conflictsWithExistingLog(
            incoming: incoming,
            existingViewerActivities: [existing]
        ))
        var later = incoming
        later.start = morning.addingTimeInterval(40 * 60)
        #expect(!ActivityGroupMatching.conflictsWithExistingLog(
            incoming: later,
            existingViewerActivities: [existing]
        ))
    }

    @Test func sharePayloadOmitsAirHeartRateAndUnsharedNotes() {
        let payload = ActivityShareInviteMapping.Payload(
            activityKind: .scubaDive,
            sourceActivityID: "dive-1",
            startTime: morning,
            timeZoneOffsetSeconds: 0,
            durationMinutes: 42,
            maxDepthMeters: 18,
            averageDepthMeters: 12,
            bottomTimeSeconds: nil,
            siteName: "Blue Corner",
            locationName: "Palau",
            entryLatitude: nil,
            entryLongitude: nil,
            waterTempAvgCelsius: 28,
            waterTempMinCelsius: nil,
            waterTempMaxCelsius: nil,
            diveVisibilityRaw: nil,
            diveCurrentStrengthRaw: nil,
            surfaceCondition: nil,
            entryType: nil,
            diveWaterTypeRaw: nil,
            swimDistanceMeters: nil,
            activityTagNames: ["Night"],
            sightings: [],
            notes: "Private note",
            media: [ActivityShareInviteMapping.MediaRef(kind: "photo", thumbnailURL: "https://example.com/a.jpg", contentURL: nil)],
            shareNotes: false,
            shareMedia: false,
            profileTrackBase64: nil,
            swimTrackBase64: nil
        )
        let invite = ActivityShareInviteMapping.InviteSnapshot(
            inviteID: "invite",
            sharerUID: "sharer",
            sharerDisplayName: "Alex",
            status: .pending,
            payload: payload,
            createdAt: morning,
            updatedAt: nil
        )
        let fields = ActivityShareInviteMapping.firestoreData(for: invite, includeCreatedAt: false)
        #expect(!ActivityShareInviteMapping.containsPersonalMetrics(fields))
        #expect(fields["notes"] == nil)
        #expect(fields["media"] == nil)
        #expect(fields["shareNotes"] as? Bool == false)
        #expect(fields["maxDepthMeters"] as? Double == 18)
        #expect(ActivityShareInviteMapping.sharedFromLine(displayName: "Alex") == "Shared from Alex")
        #expect(ActivityShareInviteMapping.buddyTagCaption(for: .pending) == "invited")
        #expect(ActivityShareInviteMapping.buddyTagCaption(for: .accepted) == "shared")
        #expect(ActivityShareInviteMapping.buddyTagCaption(for: .declined) == nil)
        #expect(ActivityShareInviteMapping.buddyTagCaption(for: nil) == nil)
        #expect(!ActivityShareCommunityContribution.shouldContribute(sharedFromFirebaseUID: "sharer"))
        #expect(ActivityShareCommunityContribution.shouldContribute(sharedFromFirebaseUID: nil))
    }

    @Test func sanitizedDiveTrackDropsTankPressureAndHeartRate() throws {
        let sample = DiveProfileTrackSample(
            timestamp: morning,
            depthMeters: 12,
            temperatureCelsius: 27,
            tankPressurePSI: 2800,
            heartRateBPM: 110,
            po2Bars: 0.4
        )
        let encoded = try DiveProfileTrackCodec.encode(samples: [sample], diveStartTime: morning)
        let sanitized = try #require(ActivityShareTrackSanitizer.sanitizedDiveTrack(encoded, diveStartTime: morning))
        let decoded = try DiveProfileTrackCodec.decode(sanitized, diveStartTime: morning)
        #expect(decoded.count == 1)
        #expect(decoded[0].depthMeters == 12)
        #expect(decoded[0].temperatureCelsius == 27)
        #expect(decoded[0].tankPressurePSI == nil)
        #expect(decoded[0].heartRateBPM == nil)
        #expect(decoded[0].po2Bars == nil)
    }

    private func person(
        _ owner: String,
        _ name: String,
        start minutes: Double,
        site: String?,
        documentID: String? = nil
    ) -> ActivityGroupMatching.Participant {
        let id = documentID ?? owner
        return ActivityGroupMatching.Participant(
            id: id,
            activityDocumentID: id,
            ownerKey: owner,
            displayName: name,
            isViewer: false,
            kind: .dive,
            start: morning.addingTimeInterval(minutes * 60),
            siteName: site,
            locationName: nil,
            optedOut: false
        )
    }
}
