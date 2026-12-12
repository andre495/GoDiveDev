import Foundation
import Testing
@testable import GoDiveMVP

@Suite
struct ActivityShareInvitePushTests {
    @Test func pushPresentation_parsesUserInfo() {
        let target = GoDiveActivityShareInvitePushPresentation.target(
            fromUserInfo: [
                "type": GoDiveActivityShareInvitePushPresentation.notificationType,
                "inviteId": "sharer_activity",
                "sharerUid": "sharer",
                "sourceActivityId": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
            ]
        )
        #expect(target?.inviteID == "sharer_activity")
        #expect(target?.sharerUID == "sharer")
        #expect(target?.sourceActivityID == "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")
        #expect(
            GoDiveActivityShareInvitePushPresentation.target(fromUserInfo: ["type": "other"]) == nil
        )
        #expect(
            GoDiveActivityShareInvitePushPresentation.target(
                fromUserInfo: [
                    "type": GoDiveActivityShareInvitePushPresentation.notificationType,
                    "inviteId": "only-id",
                ]
            ) == nil
        )
    }

    @Test func pushPresentation_bodyUsesNameAndKindOnly() {
        #expect(
            GoDiveActivityShareInvitePushPresentation.notificationBody(
                displayName: "Alex",
                kind: .scubaDive
            ) == "Alex shared a dive with you"
        )
        #expect(
            GoDiveActivityShareInvitePushPresentation.notificationBody(
                displayName: "  ",
                kind: .snorkel
            ) == "A buddy shared a snorkel with you"
        )
        #expect(GoDiveActivityShareInvitePushPresentation.pushTitle == "Shared with you")
    }

    @Test func banner_matchesPendingInviteForThatFriendActivity() {
        let activityID = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let pending = invite(id: "pending", sharer: "sharer", activityID: activityID, status: .pending)
        let otherActivity = invite(
            id: "other",
            sharer: "sharer",
            activityID: "BBBBBBBB-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
            status: .pending
        )
        let declined = invite(
            id: "declined",
            sharer: "sharer",
            activityID: activityID,
            status: .declined
        )
        let match = ActivityShareInviteBannerPresentation.pendingInvite(
            among: [otherActivity, declined, pending],
            friendUID: "sharer",
            activityID: activityID.lowercased()
        )
        #expect(match?.inviteID == "pending")
        #expect(
            ActivityShareInviteBannerPresentation.pendingInvite(
                among: [pending],
                friendUID: "someone-else",
                activityID: activityID
            ) == nil
        )
        #expect(
            ActivityShareInviteBannerPresentation.pendingInvite(
                among: [pending],
                friendUID: " ",
                activityID: activityID
            ) == nil
        )
    }

    @Test func acceptedNavigation_replacesFriendActivityWithLocalCopy() {
        let created = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let source = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let logbook = ActivityShareInviteAcceptedNavigation.logbookPath(
            current: [.buddySharedDive(friendUID: "sharer", diveDocumentID: source)],
            activityID: created,
            kind: .scubaDive
        )
        #expect(logbook == [.diveDetail(created)])

        let snorkel = ActivityShareInviteAcceptedNavigation.logbookPath(
            current: [.friends, .buddySharedDive(friendUID: "sharer", diveDocumentID: source)],
            activityID: created,
            kind: .snorkel
        )
        #expect(snorkel == [.friends, .snorkelDetail(created)])

        let kept = ActivityShareInviteAcceptedNavigation.logbookPath(
            current: [.friends],
            activityID: created,
            kind: .scubaDive
        )
        #expect(kept == [.friends, .diveDetail(created)])

        let home = ActivityShareInviteAcceptedNavigation.homePath(
            current: [.buddySharedActivity(sampleRow(id: source))],
            activityID: created,
            kind: .snorkel
        )
        #expect(home == [.ownedSharedActivity(activityID: created, activityKind: .snorkel)])
        #expect(
            ActivityShareInviteAcceptedNavigation.tripTarget(
                activityID: created,
                kind: .scubaDive
            ) == .linkedDive(created)
        )
        #expect(
            ActivityShareInviteAcceptedNavigation.tripTarget(
                activityID: created,
                kind: .snorkel
            ) == .linkedSnorkel(created)
        )
    }

    private func invite(
        id: String,
        sharer: String,
        activityID: String,
        status: ActivityShareInviteMapping.InviteStatus
    ) -> ActivityShareInviteMapping.InviteSnapshot {
        ActivityShareInviteMapping.InviteSnapshot(
            inviteID: id,
            sharerUID: sharer,
            sharerDisplayName: "Alex",
            status: status,
            payload: ActivityShareInviteMapping.Payload(
                activityKind: .scubaDive,
                sourceActivityID: activityID,
                startTime: Date(timeIntervalSince1970: 1_700_000_000),
                timeZoneOffsetSeconds: nil,
                durationMinutes: 40,
                maxDepthMeters: nil,
                averageDepthMeters: nil,
                bottomTimeSeconds: nil,
                siteName: "Reef",
                locationName: nil,
                entryLatitude: nil,
                entryLongitude: nil,
                waterTempAvgCelsius: nil,
                waterTempMinCelsius: nil,
                waterTempMaxCelsius: nil,
                diveVisibilityRaw: nil,
                diveCurrentStrengthRaw: nil,
                surfaceCondition: nil,
                entryType: nil,
                diveWaterTypeRaw: nil,
                swimDistanceMeters: nil,
                activityTagNames: [],
                sightings: [],
                notes: nil,
                media: [],
                shareNotes: false,
                shareMedia: false,
                profileTrackBase64: nil,
                swimTrackBase64: nil
            ),
            createdAt: Date(timeIntervalSince1970: 1_700_000_100),
            updatedAt: nil
        )
    }

    private func sampleRow(id: String) -> LogbookBuddyFeedPresentation.Row {
        LogbookBuddyFeedPresentation.Row(
            id: id,
            friendUID: "sharer",
            friendDisplayName: "Alex",
            friendPhotoURL: nil,
            dive: GoDiveSharedDiveProjectionMapping.FriendVisibleDive(
                id: id,
                startTime: Date(timeIntervalSince1970: 1_700_000_000),
                durationMinutes: 40,
                maxDepthMeters: 18,
                averageDepthMeters: nil,
                diveNumber: nil,
                siteName: "Reef",
                locationName: nil,
                entryLatitude: nil,
                entryLongitude: nil,
                notes: nil,
                activityTagNames: [],
                sightings: [],
                taggedBuddies: [],
                equipmentSummary: [],
                mediaPreviews: [],
                profileTrackBase64: nil,
                gasType: nil,
                oxygenMix: nil,
                tankVolumeDescription: nil,
                waterTempMinCelsius: nil,
                bottomTimeSeconds: nil
            )
        )
    }
}
