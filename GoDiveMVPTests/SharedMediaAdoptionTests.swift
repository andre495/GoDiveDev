//
//  SharedMediaAdoptionTests.swift
//  GoDiveMVPTests
//

import Foundation
import SwiftData
import Testing
@testable import GoDiveMVP

struct SharedMediaAdoptionTests {

    @Test func destination_matchesATaggedBuddysOwnLogAtTheSameSite() {
        let sharedStart = Date(timeIntervalSince1970: 1_000_000)
        let own = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let otherSite = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let match = SharedMediaAdoption.destinationActivityID(
            sharedStart: sharedStart,
            siteName: "Blue Corner",
            activityKind: .scubaDive,
            sourceActivityID: "poster-dive",
            candidates: [
                .init(id: otherSite, startTime: sharedStart, siteName: "Reef"),
                .init(id: own, startTime: sharedStart.addingTimeInterval(4 * 60), siteName: "Blue Corner"),
            ]
        )
        #expect(match == own)
    }

    @Test func destination_returnsNilWhenStartsAreOutsideTheMatchWindow() {
        let sharedStart = Date(timeIntervalSince1970: 2_000_000)
        let match = SharedMediaAdoption.destinationActivityID(
            sharedStart: sharedStart,
            siteName: "Blue Corner",
            activityKind: .scubaDive,
            sourceActivityID: "poster-dive",
            candidates: [
                .init(
                    id: UUID(),
                    startTime: sharedStart.addingTimeInterval(20 * 60),
                    siteName: "Blue Corner"
                ),
            ]
        )
        #expect(match == nil)
    }

    @Test func destination_ignoresTheDidNotRecordCopyOfTheSameActivity() {
        let sharedStart = Date(timeIntervalSince1970: 3_000_000)
        let copy = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let match = SharedMediaAdoption.destinationActivityID(
            sharedStart: sharedStart,
            siteName: nil,
            activityKind: .scubaDive,
            sourceActivityID: "poster-dive",
            candidates: [
                .init(id: copy, startTime: sharedStart, siteName: nil, isSharedCopyOfSource: true),
            ]
        )
        #expect(match == nil)
    }

    @Test func showsAddControl_requiresATagAndAMatchedLog() {
        #expect(SharedMediaAdoption.showsAddControl(isTaggedOnActivity: true, hasMatchedOwnActivity: true))
        #expect(!SharedMediaAdoption.showsAddControl(isTaggedOnActivity: false, hasMatchedOwnActivity: true))
        #expect(!SharedMediaAdoption.showsAddControl(isTaggedOnActivity: true, hasMatchedOwnActivity: false))
    }

    @Test @MainActor func displayItem_readsTheOriginalPostersSharedMedia() {
        let owned = DiveMediaPhoto(photosLocalIdentifier: "local-photo")
        #expect(SharedMediaAdoption.displayItem(for: owned) == nil)

        let adopted = DiveMediaPhoto(
            mediaKind: .video,
            sourceOwnerFirebaseUID: " poster ",
            sourceActivityID: " activity ",
            sourceMediaID: " media-1 ",
            sourceThumbnailURL: " https://thumb ",
            sourceContentURL: " https://content "
        )
        let item = SharedMediaAdoption.displayItem(for: adopted)
        #expect(item?.mediaID == "media-1")
        #expect(item?.kind == .video)
        #expect(item?.thumbnailURL == "https://thumb")
        #expect(item?.contentURL == "https://content")
        #expect(adopted.photosLocalIdentifier.isEmpty)
    }

    @Test @MainActor func filteredForShare_leavesAdoptedPointersOffTheUpload() {
        let owned = DiveMediaPhoto(photosLocalIdentifier: "local-owned")
        let adopted = DiveMediaPhoto(
            sourceOwnerFirebaseUID: "friend",
            sourceActivityID: "activity",
            sourceMediaID: "media-1",
            sourceThumbnailURL: "https://thumb"
        )
        let selected = GoDiveSharedMediaSelection.filteredForShare([adopted, owned])
        #expect(selected.map(\.id) == [owned.id])
    }

    @Test @MainActor func setAdopted_addsAPointerOnTheMatchingDiveAndRemovesOnlyThatPointer() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let owner = UserProfile(appleUserIdentifier: "buddy", displayName: "Buddy")
        let start = Date(timeIntervalSince1970: 4_000_000)
        let dive = DiveActivity(
            source: .manual,
            startTime: start,
            durationMinutes: 45,
            maxDepthMeters: 18
        )
        dive.owner = owner
        dive.ownerProfileID = owner.id
        context.insert(owner)
        context.insert(dive)
        try context.save()

        let source = SharedMediaAdoption.Source(
            ownerFirebaseUID: "poster",
            activityID: "poster-dive",
            mediaID: "clip-1",
            kind: .video,
            thumbnailURL: "https://thumb.example/clip.jpg",
            contentURL: "https://content.example/clip.mp4",
            capturedAt: start
        )
        let added = try SharedMediaAdoptionStore.setAdopted(
            true,
            source: source,
            activityKind: .scubaDive,
            sharedStart: start,
            siteName: nil,
            ownerProfileID: owner.id,
            owner: owner,
            modelContext: context
        )
        #expect(added)
        let again = try SharedMediaAdoptionStore.setAdopted(
            true,
            source: source,
            activityKind: .scubaDive,
            sharedStart: start,
            siteName: nil,
            ownerProfileID: owner.id,
            owner: owner,
            modelContext: context
        )
        #expect(again)
        #expect(dive.mediaPhotos.count == 1)
        let pointer = try #require(dive.mediaPhotos.first)
        #expect(pointer.photosLocalIdentifier.isEmpty)
        #expect(pointer.photosCloudIdentifier.isEmpty)
        #expect(pointer.sourceOwnerFirebaseUID == "poster")
        #expect(pointer.sourceActivityID == "poster-dive")
        #expect(pointer.sourceMediaID == "clip-1")
        #expect(pointer.resolvedMediaKind == .video)
        #expect(
            SharedMediaAdoptionStore.adoptedMediaIDs(
                sourceOwnerFirebaseUID: "poster",
                sourceActivityID: "poster-dive",
                ownerProfileID: owner.id,
                modelContext: context
            ) == ["clip-1"]
        )

        let removed = try SharedMediaAdoptionStore.setAdopted(
            false,
            source: source,
            activityKind: .scubaDive,
            sharedStart: start,
            siteName: nil,
            ownerProfileID: owner.id,
            owner: owner,
            modelContext: context
        )
        #expect(removed)
        #expect(dive.mediaPhotos.isEmpty)
        #expect(
            SharedMediaAdoptionStore.adoptedMediaIDs(
                sourceOwnerFirebaseUID: "poster",
                sourceActivityID: "poster-dive",
                ownerProfileID: owner.id,
                modelContext: context
            ).isEmpty
        )
    }

    @Test @MainActor func setAdopted_doesNotCreateADiveWhenNoneMatches() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let owner = UserProfile(appleUserIdentifier: "buddy-none", displayName: "Buddy")
        let start = Date(timeIntervalSince1970: 5_000_000)
        let dive = DiveActivity(
            source: .manual,
            startTime: start.addingTimeInterval(9 * 60 * 60),
            durationMinutes: 30,
            maxDepthMeters: 12
        )
        dive.owner = owner
        dive.ownerProfileID = owner.id
        context.insert(owner)
        context.insert(dive)
        try context.save()

        let added = try SharedMediaAdoptionStore.setAdopted(
            true,
            source: SharedMediaAdoption.Source(
                ownerFirebaseUID: "poster",
                activityID: "poster-dive",
                mediaID: "still-1",
                kind: .image,
                thumbnailURL: "https://thumb.example/still.jpg",
                contentURL: "",
                capturedAt: start
            ),
            activityKind: .scubaDive,
            sharedStart: start,
            siteName: nil,
            ownerProfileID: owner.id,
            owner: owner,
            modelContext: context
        )
        #expect(!added)
        #expect(dive.mediaPhotos.isEmpty)
    }

    @Test @MainActor func accept_attachesSharedMediaWhenTheShareIncludesIt() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let owner = UserProfile(appleUserIdentifier: "recipient", displayName: "Recipient")
        context.insert(owner)
        try context.save()

        let start = Date(timeIntervalSince1970: 6_000_000)
        let payload = ActivityShareInviteMapping.Payload(
            activityKind: .scubaDive,
            sourceActivityID: "poster-dive",
            startTime: start,
            timeZoneOffsetSeconds: 0,
            durationMinutes: 40,
            maxDepthMeters: 18,
            averageDepthMeters: nil,
            bottomTimeSeconds: nil,
            siteName: "Blue Corner",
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
            media: [
                ActivityShareInviteMapping.MediaRef(
                    mediaID: "clip-9",
                    kind: "video",
                    thumbnailURL: "https://thumb.example/clip.jpg",
                    contentURL: "https://content.example/clip.mp4"
                ),
            ],
            shareNotes: false,
            shareMedia: true,
            profileTrackBase64: nil,
            swimTrackBase64: nil
        )
        let invite = ActivityShareInviteMapping.InviteSnapshot(
            inviteID: "invite-1",
            sharerUID: "poster",
            sharerDisplayName: "Alex",
            status: .pending,
            payload: payload,
            createdAt: start,
            updatedAt: nil
        )
        let createdID = try ActivityShareInviteMaterializer.accept(
            invite: invite,
            owner: owner,
            modelContext: context
        )
        let dives = try context.fetch(FetchDescriptor<DiveActivity>())
        let dive = try #require(dives.first { $0.id == createdID })
        #expect(dive.mediaPhotos.count == 1)
        let pointer = try #require(dive.mediaPhotos.first)
        #expect(pointer.photosLocalIdentifier.isEmpty)
        #expect(pointer.sourceOwnerFirebaseUID == "poster")
        #expect(pointer.sourceActivityID == "poster-dive")
        #expect(pointer.sourceMediaID == "clip-9")
        #expect(pointer.resolvedMediaKind == .video)
    }
}
