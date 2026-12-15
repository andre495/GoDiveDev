import Foundation
import os
import SwiftData

struct PhotosSpeciesCaptionCatchUpTarget: Equatable, Sendable {
    var localIdentifier: String
    var commonName: String
}

struct PhotosSpeciesCaptionCatchUpJob: Equatable, Sendable {
    var localIdentifier: String
    var commonNames: [String]
}

enum PhotosSpeciesCaptionCatchUpLibraryAccess: Sendable {
    case ready
    case permissionMissing
    case unavailable
}

enum PhotosSpeciesCaptionCatchUpItemResult: Sendable {
    case applied
    case missingTarget
    case failed
}

nonisolated protocol PhotosSpeciesCaptionCatchUpWriting: Sendable {
    func libraryAccess() async -> PhotosSpeciesCaptionCatchUpLibraryAccess
    func apply(jobs: [PhotosSpeciesCaptionCatchUpJob]) async throws -> [String: PhotosSpeciesCaptionCatchUpItemResult]
}

/// Groups tagged species onto each Photos asset in a stable order.
enum PhotosSpeciesCaptionCatchUpPlan: Sendable {
    nonisolated static func jobs(
        from targets: [PhotosSpeciesCaptionCatchUpTarget]
    ) -> [PhotosSpeciesCaptionCatchUpJob] {
        var namesByAsset: [String: [String]] = [:]
        var seenFolded: [String: Set<String>] = [:]
        for target in targets {
            let identifier = target.localIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !identifier.isEmpty else { continue }
            guard let name = PhotosSpeciesCaptionText.captionSpeciesName(target.commonName) else { continue }
            var folded = seenFolded[identifier] ?? []
            guard folded.insert(name.lowercased()).inserted else { continue }
            seenFolded[identifier] = folded
            namesByAsset[identifier, default: []].append(name)
        }
        return namesByAsset.keys.sorted().map { identifier in
            PhotosSpeciesCaptionCatchUpJob(
                localIdentifier: identifier,
                commonNames: (namesByAsset[identifier] ?? []).sorted {
                    $0.localizedStandardCompare($1) == .orderedAscending
                }
            )
        }
    }
}

/// One-time write of species already tagged on photos and videos into those Photos captions.
///
/// The Photos library is on this device, so the completed flag is device-local. A pass that stops
/// early keeps the assets it finished and retries the rest. Missing Photos access, an older OS,
/// a missing asset, or a failed write leaves the flag unset.
enum PhotosSpeciesCaptionCatchUp: Sendable {
    nonisolated static let completedDefaultsKey = "goDivePhotosSpeciesCaptionCatchUpComplete"
    nonisolated static let cursorDefaultsKey = "goDivePhotosSpeciesCaptionCatchUpCursor"

    private nonisolated static let log = Logger(
        subsystem: "PrimoSoftware.GoDiveMVP",
        category: "PhotosSpeciesCaption"
    )

    /// Production entry. The unit-test host returns before PhotoKit.
    nonisolated static func backfillIfNeeded(
        modelContext: ModelContext,
        defaults: UserDefaults = .standard
    ) async {
        guard GoDiveReleaseFeatures.photosSpeciesCaptionsEnabled else { return }
        if GoDiveUnitTestHost.isActive() { return }
        let targets: [PhotosSpeciesCaptionCatchUpTarget]
        do {
            targets = try self.targets(modelContext: modelContext)
        } catch {
            log.error("Photos caption catch-up could not read tagged media")
            return
        }
        await run(
            targets: targets,
            defaults: defaults,
            writer: PhotosSpeciesCaptionCatchUpPhotoLibrary()
        )
    }

    nonisolated static func targets(modelContext: ModelContext) throws -> [PhotosSpeciesCaptionCatchUpTarget] {
        let sightings = try modelContext.fetch(FetchDescriptor<SightingInstance>())
        var pairs: [(uuid: String, localID: String)] = []
        pairs.reserveCapacity(sightings.count)
        for row in sightings {
            let raw = row.mediaPhoto?.photosLocalIdentifier
                ?? row.snorkelMediaPhoto?.photosLocalIdentifier
                ?? ""
            let localID = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !localID.isEmpty else { continue }
            let uuid = row.marineLifeUUID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uuid.isEmpty else { continue }
            pairs.append((uuid, localID))
        }
        let names = try commonNames(for: Set(pairs.map(\.uuid)), modelContext: modelContext)
        return pairs.compactMap { pair in
            guard let name = names[pair.uuid] else { return nil }
            return PhotosSpeciesCaptionCatchUpTarget(localIdentifier: pair.localID, commonName: name)
        }
    }

    nonisolated static func run(
        targets: [PhotosSpeciesCaptionCatchUpTarget],
        defaults: UserDefaults,
        writer: any PhotosSpeciesCaptionCatchUpWriting
    ) async {
        if defaults.bool(forKey: completedDefaultsKey) { return }
        let jobs = PhotosSpeciesCaptionCatchUpPlan.jobs(from: targets)
        if jobs.isEmpty {
            markComplete(defaults)
            return
        }
        switch await writer.libraryAccess() {
        case .ready:
            break
        case .permissionMissing, .unavailable:
            return
        }
        let finished = Set(defaults.stringArray(forKey: cursorDefaultsKey) ?? [])
        let remaining = jobs.filter { !finished.contains($0.localIdentifier) }
        if remaining.isEmpty {
            markComplete(defaults)
            return
        }
        let results: [String: PhotosSpeciesCaptionCatchUpItemResult]
        do {
            results = try await writer.apply(jobs: remaining)
        } catch {
            log.error("Photos caption catch-up stopped before it finished")
            return
        }
        var done = finished
        var blocked = false
        for job in remaining {
            switch results[job.localIdentifier] {
            case .applied:
                done.insert(job.localIdentifier)
            case .missingTarget, .failed, .none:
                blocked = true
            }
        }
        if blocked {
            if done.isEmpty {
                defaults.removeObject(forKey: cursorDefaultsKey)
            } else {
                defaults.set(done.sorted(), forKey: cursorDefaultsKey)
            }
            log.notice(
                "photos_caption_catch_up applied=\(done.count, privacy: .public) blocked=1"
            )
            return
        }
        markComplete(defaults)
        log.notice("photos_caption_catch_up applied=\(done.count, privacy: .public) blocked=0")
    }

    nonisolated private static func markComplete(_ defaults: UserDefaults) {
        defaults.set(true, forKey: completedDefaultsKey)
        defaults.removeObject(forKey: cursorDefaultsKey)
    }

    nonisolated private static func commonNames(
        for uuids: Set<String>,
        modelContext: ModelContext
    ) throws -> [String: String] {
        guard !uuids.isEmpty else { return [:] }
        let uuidList = Array(uuids)
        var map: [String: String] = [:]
        let catalog = FetchDescriptor<MarineLife>(
            predicate: #Predicate<MarineLife> { uuidList.contains($0.uuid) }
        )
        for row in try modelContext.fetch(catalog) {
            let name = row.commonName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !row.uuid.isEmpty, !name.isEmpty else { continue }
            map[row.uuid] = name
        }
        let missing = uuidList.filter { map[$0] == nil }
        guard !missing.isEmpty else { return map }
        let userSpecies = FetchDescriptor<UserMarineLife>(
            predicate: #Predicate<UserMarineLife> { missing.contains($0.uuid) }
        )
        for row in try modelContext.fetch(userSpecies) {
            let name = row.commonName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !row.uuid.isEmpty, !name.isEmpty else { continue }
            map[row.uuid] = name
        }
        return map
    }
}

private struct PhotosSpeciesCaptionCatchUpPhotoLibrary: PhotosSpeciesCaptionCatchUpWriting {
    nonisolated func libraryAccess() async -> PhotosSpeciesCaptionCatchUpLibraryAccess {
        #if canImport(Photos)
        PhotosSpeciesCaptionLibrary.libraryAccess()
        #else
        .unavailable
        #endif
    }

    nonisolated func apply(
        jobs: [PhotosSpeciesCaptionCatchUpJob]
    ) async throws -> [String: PhotosSpeciesCaptionCatchUpItemResult] {
        #if canImport(Photos)
        let libraryJobs = jobs.map {
            PhotosSpeciesCaptionLibraryJob(localIdentifier: $0.localIdentifier, commonNames: $0.commonNames)
        }
        let applied = await PhotosSpeciesCaptionLibrary.applyAdding(jobs: libraryJobs)
        var mapped: [String: PhotosSpeciesCaptionCatchUpItemResult] = [:]
        mapped.reserveCapacity(applied.count)
        for (identifier, result) in applied {
            switch result {
            case .applied:
                mapped[identifier] = .applied
            case .missingAsset:
                mapped[identifier] = .missingTarget
            case .failed:
                mapped[identifier] = .failed
            }
        }
        return mapped
        #else
        _ = jobs
        return [:]
        #endif
    }
}
