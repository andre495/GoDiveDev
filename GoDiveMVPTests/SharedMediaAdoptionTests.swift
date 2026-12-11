//
//  SharedMediaAdoptionTests.swift
//  GoDiveMVPTests
//

import Foundation
import SwiftData
import Testing
@testable import GoDiveMVP

struct SharedMediaAdoptionTests {

    @Test func destination_prefersOverlappingActivity() {
        let sharedStart = Date(timeIntervalSince1970: 1_000_000)
        let overlapping = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let closerButSeparate = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let match = SharedMediaAdoption.destinationActivityID(
            sharedStart: sharedStart,
            sharedDurationMinutes: 45,
            candidates: [
                .init(
                    id: closerButSeparate,
                    startTime: sharedStart.addingTimeInterval(-30 * 60),
                    durationMinutes: 20
                ),
                .init(
                    id: overlapping,
                    startTime: sharedStart.addingTimeInterval(20 * 60),
                    durationMinutes: 40
                ),
            ]
        )
        #expect(match == overlapping)
    }

    @Test func destination_usesClosestStartInsideTheMatchWindow() {
        let sharedStart = Date(timeIntervalSince1970: 2_000_000)
        let near = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let far = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
        let match = SharedMediaAdoption.destinationActivityID(
            sharedStart: sharedStart,
            sharedDurationMinutes: 0,
            candidates: [
                .init(id: far, startTime: sharedStart.addingTimeInterval(5 * 60 * 60), durationMinutes: 0),
                .init(id: near, startTime: sharedStart.addingTimeInterval(30 * 60), durationMinutes: 0),
            ]
        )
        #expect(match == near)
    }

    @Test func destination_returnsNilOutsideTheMatchWindow() {
        let sharedStart = Date(timeIntervalSince1970: 3_000_000)
        let match = SharedMediaAdoption.destinationActivityID(
            sharedStart: sharedStart,
            sharedDurationMinutes: 40,
            candidates: [
                .init(
                    id: UUID(),
                    startTime: sharedStart.addingTimeInterval(7 * 60 * 60),
                    durationMinutes: 30
                ),
            ]
        )
        #expect(match == nil)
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
            sharedDurationMinutes: 45,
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
            sharedDurationMinutes: 45,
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
            sharedDurationMinutes: 45,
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
            sharedDurationMinutes: 40,
            ownerProfileID: owner.id,
            owner: owner,
            modelContext: context
        )
        #expect(!added)
        #expect(dive.mediaPhotos.isEmpty)
    }
}
