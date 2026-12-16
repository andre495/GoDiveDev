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

    @Test func applyingSeveralEditsKeepsEachName() {
        let caption = PhotosSpeciesCaptionText.applying(
            [
                PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true),
                PhotosSpeciesCaptionEdit(commonName: "Queen Angelfish", adding: true),
            ],
            to: "Reef morning"
        )
        #expect(caption == "Reef morning\nFrench Angelfish\nQueen Angelfish")
    }

    @Test func catchUpAddBesideARemovalIsDropped() {
        let edits = PhotosSpeciesCaptionText.editsToApply(
            [
                PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: false),
                PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true, fromCatchUp: true),
                PhotosSpeciesCaptionEdit(commonName: "Queen Angelfish", adding: true, fromCatchUp: true),
            ],
            catchUpBlockedNames: ["french angelfish"]
        )
        #expect(edits.map(\.commonName) == ["French Angelfish", "Queen Angelfish"])
        #expect(edits.map(\.adding) == [false, true])
    }

    @Test func secondTagKeepsTheNameAlreadyWritten() async {
        let library = CaptionLibrarySpy(caption: nil, stickyRead: true)
        let queue = PhotosSpeciesCaptionQueue(client: library, retryDelay: .zero)
        let first = await queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true)]
        )
        let second = await queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "Queen Angelfish", adding: true)]
        )
        #expect(first == .applied)
        #expect(second == .applied)
        #expect(library.reads == 1)
        #expect(library.writtenCaptions == [
            "French Angelfish",
            "French Angelfish\nQueen Angelfish",
        ])
        #expect(library.writePriorities == [.userInitiated, .userInitiated])
    }

    @Test func tagArrivingDuringTheLibraryReadStillMerges() async {
        let gate = CaptionReadGate()
        let library = CaptionLibrarySpy(caption: nil, stickyRead: true, readGate: gate)
        let queue = PhotosSpeciesCaptionQueue(client: library, retryDelay: .zero)
        async let first = queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true)]
        )
        await gate.waitUntilBlocked()
        async let second = queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "Queen Angelfish", adding: true)]
        )
        await gate.release()
        let firstResult = await first
        let secondResult = await second
        #expect(firstResult == .applied)
        #expect(secondResult == .applied)
        #expect(library.reads == 1)
        #expect(library.writtenCaptions.last == "French Angelfish\nQueen Angelfish")
    }

    @Test func catchUpDoesNotPutBackASpeciesTheUserRemoved() async {
        let library = CaptionLibrarySpy(caption: "French Angelfish", stickyRead: false)
        let queue = PhotosSpeciesCaptionQueue(client: library, retryDelay: .zero)
        let removed = await queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: false)]
        )
        let catchUp = await queue.apply(
            localIdentifier: "A",
            edits: [
                PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true, fromCatchUp: true)
            ]
        )
        #expect(removed == .applied)
        #expect(catchUp == .applied)
        #expect(library.writtenCaptions == [nil])
        let again = await queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true)]
        )
        #expect(again == .applied)
        #expect(library.writtenCaptions == [nil, "French Angelfish"])
    }

    @Test func catchUpWriteStaysAtUtilityPriority() async {
        let library = CaptionLibrarySpy(caption: nil, stickyRead: false)
        let queue = PhotosSpeciesCaptionQueue(client: library, retryDelay: .zero)
        let result = await queue.apply(
            localIdentifier: "A",
            edits: [
                PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true, fromCatchUp: true)
            ]
        )
        #expect(result == .applied)
        #expect(library.writePriorities == [.utility])
    }

    @Test func failedCaptionWriteRetriesOnce() async {
        let library = CaptionLibrarySpy(caption: nil, stickyRead: false, failNextWrites: 1)
        let queue = PhotosSpeciesCaptionQueue(client: library, retryDelay: .zero)
        let result = await queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true)]
        )
        #expect(result == .applied)
        #expect(library.writeAttempts == 2)
        #expect(library.reads == 1)
        #expect(library.writtenCaptions == ["French Angelfish"])
    }

    @Test func captionWriteStopsAfterTheSecondFailure() async {
        let library = CaptionLibrarySpy(caption: nil, stickyRead: false, failNextWrites: 5)
        let queue = PhotosSpeciesCaptionQueue(client: library, retryDelay: .zero)
        let result = await queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true)]
        )
        #expect(result == .failed)
        #expect(library.writeAttempts == 2)
        #expect(library.writtenCaptions.isEmpty)
    }

    @Test func missingPhotoIsNotWritten() async {
        let library = CaptionLibrarySpy(
            caption: nil,
            stickyRead: false,
            forcedRead: .missingAsset
        )
        let queue = PhotosSpeciesCaptionQueue(client: library, retryDelay: .zero)
        let result = await queue.apply(
            localIdentifier: "A",
            edits: [PhotosSpeciesCaptionEdit(commonName: "French Angelfish", adding: true)]
        )
        #expect(result == .missingAsset)
        #expect(library.writeAttempts == 0)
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

private nonisolated final class CaptionLibrarySpy: PhotosSpeciesCaptionLibraryClient, @unchecked Sendable {
    private struct State {
        var caption: String?
        var reads = 0
        var writeAttempts = 0
        var failNextWrites: Int
        var writtenCaptions: [String?] = []
        var writePriorities: [TaskPriority] = []
    }

    private let state: OSAllocatedUnfairLock<State>
    private let stickyRead: Bool
    private let original: String?
    private let forcedRead: PhotosSpeciesCaptionLibraryRead?
    private let readGate: CaptionReadGate?

    init(
        caption: String?,
        stickyRead: Bool,
        failNextWrites: Int = 0,
        forcedRead: PhotosSpeciesCaptionLibraryRead? = nil,
        readGate: CaptionReadGate? = nil
    ) {
        self.stickyRead = stickyRead
        self.original = caption
        self.forcedRead = forcedRead
        self.readGate = readGate
        self.state = OSAllocatedUnfairLock(
            initialState: State(caption: caption, failNextWrites: failNextWrites)
        )
    }

    var reads: Int { state.withLock { $0.reads } }
    var writeAttempts: Int { state.withLock { $0.writeAttempts } }
    var writtenCaptions: [String?] { state.withLock { $0.writtenCaptions } }
    var writePriorities: [TaskPriority] { state.withLock { $0.writePriorities } }

    nonisolated func readCaption(
        localIdentifier: String,
        priority: TaskPriority
    ) async -> PhotosSpeciesCaptionLibraryRead {
        _ = (localIdentifier, priority)
        state.withLock { $0.reads += 1 }
        if let readGate {
            await readGate.block()
        }
        if let forcedRead { return forcedRead }
        if stickyRead { return .caption(original) }
        return .caption(state.withLock { $0.caption })
    }

    nonisolated func writeCaption(
        _ caption: String?,
        localIdentifier: String,
        priority: TaskPriority
    ) async -> PhotosSpeciesCaptionLibraryApplyResult {
        _ = localIdentifier
        let failed = state.withLock { state -> Bool in
            state.writeAttempts += 1
            state.writePriorities.append(priority)
            if state.failNextWrites > 0 {
                state.failNextWrites -= 1
                return true
            }
            state.caption = caption
            state.writtenCaptions.append(caption)
            return false
        }
        return failed ? .failed : .applied
    }
}

private actor CaptionReadGate {
    private var hold = true
    private var blocked = 0
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []

    func block() async {
        blocked += 1
        let entered = enteredWaiters
        enteredWaiters.removeAll()
        for waiter in entered {
            waiter.resume()
        }
        guard hold else { return }
        await withCheckedContinuation { continuation in
            releaseWaiters.append(continuation)
        }
    }

    func waitUntilBlocked() async {
        if blocked > 0 { return }
        await withCheckedContinuation { continuation in
            enteredWaiters.append(continuation)
        }
    }

    func release() {
        hold = false
        let pending = releaseWaiters
        releaseWaiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }
}
