import Foundation
import os
import SwiftData
import Testing
@testable import GoDiveMVP

struct PhotosSpeciesCaptionTests {
    @Test func photosSpeciesCaptionsAreOnForThisRelease() {
        #expect(GoDiveReleaseFeatures.photosSpeciesCaptionsEnabled == true)
    }

    @Test func addingWritesTheCommonNameOnItsOwnLine() {
        #expect(PhotosSpeciesCaptionText.adding("French Angelfish", to: nil) == "French Angelfish")
        #expect(
            PhotosSpeciesCaptionText.adding("Queen Angelfish", to: "Reef morning")
                == "Reef morning\nQueen Angelfish"
        )
        #expect(
            PhotosSpeciesCaptionText.adding("  French Angelfish  ", to: "Reef morning")
                == "Reef morning\nFrench Angelfish"
        )
    }

    @Test func addingSkipsALineThatAlreadyMatches() {
        #expect(
            PhotosSpeciesCaptionText.adding("French Angelfish", to: "french angelfish")
                == "french angelfish"
        )
        #expect(
            PhotosSpeciesCaptionText.adding("French Angelfish", to: "Notes\nFrench Angelfish")
                == "Notes\nFrench Angelfish"
        )
    }

    @Test func addingIgnoresABlankNameAndCollapsesLineBreaks() {
        #expect(PhotosSpeciesCaptionText.adding("   ", to: "Keep me") == "Keep me")
        #expect(PhotosSpeciesCaptionText.adding("\n", to: nil) == nil)
        #expect(PhotosSpeciesCaptionText.adding("French\nAngelfish", to: nil) == "French Angelfish")
    }

    @Test func removingDropsOnlyTheMatchingLine() {
        #expect(
            PhotosSpeciesCaptionText.removing("French Angelfish", from: "Reef morning\nFrench Angelfish")
                == "Reef morning"
        )
        #expect(
            PhotosSpeciesCaptionText.removing("french angelfish", from: "French Angelfish")
                == nil
        )
        #expect(
            PhotosSpeciesCaptionText.removing("Queen Angelfish", from: "Reef morning\nFrench Angelfish")
                == "Reef morning\nFrench Angelfish"
        )
        #expect(PhotosSpeciesCaptionText.removing("   ", from: "Reef morning") == "Reef morning")
    }

    @Test func captionSpeciesNameCapsLength() {
        let longName = String(repeating: "A", count: GoDiveInputSanitization.maxUserLogShortTextLength + 40)
        let capped = PhotosSpeciesCaptionText.captionSpeciesName(longName)
        #expect(capped?.count == GoDiveInputSanitization.maxUserLogShortTextLength)
    }

    @Test func catchUpGroupsNamesOntoEachAsset() {
        let jobs = PhotosSpeciesCaptionCatchUpPlan.jobs(from: [
            PhotosSpeciesCaptionCatchUpTarget(localIdentifier: " B ", commonName: "Queen Angelfish"),
            PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "A", commonName: "  French Angelfish  "),
            PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "A", commonName: "french angelfish"),
            PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "A", commonName: "   "),
            PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "  ", commonName: "Sergeant Major"),
        ])
        #expect(jobs == [
            PhotosSpeciesCaptionCatchUpJob(localIdentifier: "A", commonNames: ["French Angelfish"]),
            PhotosSpeciesCaptionCatchUpJob(localIdentifier: "B", commonNames: ["Queen Angelfish"]),
        ])
    }

    @Test func catchUpEmptyPassCompletesAndASecondCallDoesNotWrite() async {
        let defaults = captionCatchUpDefaults(named: "empty")
        let writer = CaptionCatchUpRecorder(access: .ready, outcome: .results([:]))
        await PhotosSpeciesCaptionCatchUp.run(targets: [], defaults: defaults, writer: writer)
        #expect(defaults.bool(forKey: PhotosSpeciesCaptionCatchUp.completedDefaultsKey) == true)
        #expect(writer.accessCount == 0)
        #expect(writer.appliedJobs.isEmpty)
        await PhotosSpeciesCaptionCatchUp.run(targets: [], defaults: defaults, writer: writer)
        #expect(writer.accessCount == 0)
        #expect(writer.appliedJobs.isEmpty)
    }

    @Test func catchUpSecondCallAfterSuccessDoesNotWriteAgain() async {
        let defaults = captionCatchUpDefaults(named: "second")
        let writer = CaptionCatchUpRecorder(
            access: .ready,
            outcome: .results(["ASSET": .applied])
        )
        let targets = [
            PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "ASSET", commonName: "French Angelfish")
        ]
        await PhotosSpeciesCaptionCatchUp.run(targets: targets, defaults: defaults, writer: writer)
        #expect(defaults.bool(forKey: PhotosSpeciesCaptionCatchUp.completedDefaultsKey) == true)
        #expect(defaults.stringArray(forKey: PhotosSpeciesCaptionCatchUp.cursorDefaultsKey) == nil)
        #expect(writer.appliedJobs.map(\.localIdentifier) == ["ASSET"])
        let again = CaptionCatchUpRecorder(access: .ready, outcome: .results(["ASSET": .applied]))
        await PhotosSpeciesCaptionCatchUp.run(targets: targets, defaults: defaults, writer: again)
        #expect(again.accessCount == 0)
        #expect(again.appliedJobs.isEmpty)
    }

    @Test func catchUpResumesAfterAPartialPass() async {
        let defaults = captionCatchUpDefaults(named: "resume")
        let first = CaptionCatchUpRecorder(
            access: .ready,
            outcome: .results(["A": .applied, "B": .failed, "C": .applied])
        )
        await PhotosSpeciesCaptionCatchUp.run(
            targets: [
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "A", commonName: "French Angelfish"),
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "B", commonName: "Queen Angelfish"),
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "C", commonName: "Stoplight Parrotfish"),
            ],
            defaults: defaults,
            writer: first
        )
        #expect(defaults.bool(forKey: PhotosSpeciesCaptionCatchUp.completedDefaultsKey) == false)
        #expect(defaults.stringArray(forKey: PhotosSpeciesCaptionCatchUp.cursorDefaultsKey) == ["A", "C"])
        let second = CaptionCatchUpRecorder(access: .ready, outcome: .results(["B": .applied]))
        await PhotosSpeciesCaptionCatchUp.run(
            targets: [
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "A", commonName: "French Angelfish"),
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "B", commonName: "Queen Angelfish"),
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "C", commonName: "Stoplight Parrotfish"),
            ],
            defaults: defaults,
            writer: second
        )
        #expect(second.appliedJobs.map(\.localIdentifier) == ["B"])
        #expect(defaults.bool(forKey: PhotosSpeciesCaptionCatchUp.completedDefaultsKey) == true)
    }

    @Test func catchUpMissingPermissionDoesNotComplete() async {
        let defaults = captionCatchUpDefaults(named: "permission")
        let writer = CaptionCatchUpRecorder(access: .permissionMissing, outcome: .results([:]))
        await PhotosSpeciesCaptionCatchUp.run(
            targets: [
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "ASSET", commonName: "French Angelfish")
            ],
            defaults: defaults,
            writer: writer
        )
        #expect(defaults.bool(forKey: PhotosSpeciesCaptionCatchUp.completedDefaultsKey) == false)
        #expect(writer.appliedJobs.isEmpty)
    }

    @Test func catchUpMissingTargetDoesNotComplete() async {
        let defaults = captionCatchUpDefaults(named: "missing")
        let writer = CaptionCatchUpRecorder(access: .ready, outcome: .results(["ASSET": .missingTarget]))
        await PhotosSpeciesCaptionCatchUp.run(
            targets: [
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "ASSET", commonName: "French Angelfish")
            ],
            defaults: defaults,
            writer: writer
        )
        #expect(defaults.bool(forKey: PhotosSpeciesCaptionCatchUp.completedDefaultsKey) == false)
        #expect(defaults.stringArray(forKey: PhotosSpeciesCaptionCatchUp.cursorDefaultsKey) == nil)
    }

    @Test func catchUpThrownErrorDoesNotComplete() async {
        let defaults = captionCatchUpDefaults(named: "thrown")
        let writer = CaptionCatchUpRecorder(access: .ready, outcome: .throwError)
        await PhotosSpeciesCaptionCatchUp.run(
            targets: [
                PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "ASSET", commonName: "French Angelfish")
            ],
            defaults: defaults,
            writer: writer
        )
        #expect(defaults.bool(forKey: PhotosSpeciesCaptionCatchUp.completedDefaultsKey) == false)
        #expect(defaults.stringArray(forKey: PhotosSpeciesCaptionCatchUp.cursorDefaultsKey) == nil)
    }

    @Test func unitTestHostDoesNotRunTheCaptionCatchUp() async throws {
        let defaults = captionCatchUpDefaults(named: "host")
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        await PhotosSpeciesCaptionCatchUp.backfillIfNeeded(modelContext: context, defaults: defaults)
        #expect(defaults.bool(forKey: PhotosSpeciesCaptionCatchUp.completedDefaultsKey) == false)
    }

    @Test func targetsReadDiveSnorkelAndUserSpecies() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let catalog = MarineLife(uuid: "marine-life-french-angelfish", commonName: "French Angelfish")
        let userSpecies = UserMarineLife(
            uuid: "user-marine-life-local-goby",
            commonName: "Local Goby"
        )
        context.insert(catalog)
        context.insert(userSpecies)
        let diveMedia = DiveMediaPhoto(photosLocalIdentifier: "DIVE-ASSET")
        let snorkelMedia = SnorkelMediaPhoto(photosLocalIdentifier: "SNORKEL-ASSET")
        context.insert(diveMedia)
        context.insert(snorkelMedia)
        context.insert(
            SightingInstance(
                marineLifeUUID: catalog.uuid,
                sightingDateTime: Date(),
                mediaPhoto: diveMedia
            )
        )
        context.insert(
            SightingInstance(
                marineLifeUUID: userSpecies.uuid,
                sightingDateTime: Date(),
                snorkelMediaPhoto: snorkelMedia
            )
        )
        context.insert(
            SightingInstance(marineLifeUUID: catalog.uuid, sightingDateTime: Date())
        )
        try context.save()
        let targets = try PhotosSpeciesCaptionCatchUp.targets(modelContext: context)
        #expect(targets.contains(PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "DIVE-ASSET", commonName: "French Angelfish")))
        #expect(targets.contains(PhotosSpeciesCaptionCatchUpTarget(localIdentifier: "SNORKEL-ASSET", commonName: "Local Goby")))
        #expect(targets.count == 2)
    }
}

private func captionCatchUpDefaults(named name: String) -> UserDefaults {
    let suite = "PhotosSpeciesCaptionTests.\(name)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

private enum CaptionCatchUpTestError: Error {
    case failed
}

private nonisolated struct CaptionCatchUpRecorder: PhotosSpeciesCaptionCatchUpWriting {
    enum Outcome: Sendable {
        case results([String: PhotosSpeciesCaptionCatchUpItemResult])
        case throwError
    }

    let access: PhotosSpeciesCaptionCatchUpLibraryAccess
    let outcome: Outcome
    let accessCounter: OSAllocatedUnfairLock<Int>
    let applied: OSAllocatedUnfairLock<[PhotosSpeciesCaptionCatchUpJob]>

    init(access: PhotosSpeciesCaptionCatchUpLibraryAccess, outcome: Outcome) {
        self.access = access
        self.outcome = outcome
        self.accessCounter = OSAllocatedUnfairLock(initialState: 0)
        self.applied = OSAllocatedUnfairLock(initialState: [])
    }

    var accessCount: Int { accessCounter.withLock { $0 } }
    var appliedJobs: [PhotosSpeciesCaptionCatchUpJob] { applied.withLock { $0 } }

    nonisolated func libraryAccess() async -> PhotosSpeciesCaptionCatchUpLibraryAccess {
        accessCounter.withLock { $0 += 1 }
        return access
    }

    nonisolated func apply(
        jobs: [PhotosSpeciesCaptionCatchUpJob]
    ) async throws -> [String: PhotosSpeciesCaptionCatchUpItemResult] {
        applied.withLock { $0.append(contentsOf: jobs) }
        switch outcome {
        case .throwError:
            throw CaptionCatchUpTestError.failed
        case .results(let results):
            return results
        }
    }
}
