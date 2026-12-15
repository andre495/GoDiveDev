import Foundation
import os
#if canImport(Photos)
import Photos
#endif

/// Merges a species common name into a Photos caption as its own line.
///
/// Existing caption text is kept. A line already equal to the common name (ignoring case)
/// is not duplicated. Removing that tag drops only a line that matches the common name.
enum PhotosSpeciesCaptionText: Sendable {
    nonisolated static func adding(_ commonName: String, to caption: String?) -> String? {
        guard let name = captionSpeciesName(commonName) else { return caption }
        let existing = lines(in: caption)
        if existing.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return caption
        }
        if existing.isEmpty { return name }
        return existing.joined(separator: "\n") + "\n" + name
    }

    nonisolated static func removing(_ commonName: String, from caption: String?) -> String? {
        guard let name = captionSpeciesName(commonName) else { return caption }
        let existing = lines(in: caption)
        let kept = existing.filter { $0.caseInsensitiveCompare(name) != .orderedSame }
        guard kept.count != existing.count else { return caption }
        guard !kept.isEmpty else { return nil }
        return kept.joined(separator: "\n")
    }

    nonisolated static func captionSpeciesName(_ raw: String) -> String? {
        let singleLine = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return GoDiveInputSanitization.sanitizedOptionalText(
            singleLine,
            maxLength: GoDiveInputSanitization.maxUserLogShortTextLength
        )
    }

    nonisolated private static func lines(in caption: String?) -> [String] {
        guard let caption else { return [] }
        return caption
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Writes a tagged species common name into the Apple Photos caption for that media asset.
///
/// Caption read/write is available on iOS 27. On earlier systems, or when Photos access is
/// missing, this returns without changing the library. Work runs off the main actor, and
/// updates for one asset are serialized so several tags append in turn.
enum PhotosSpeciesCaptionSync: Sendable {
    nonisolated static func schedule(
        commonName: String,
        photosLocalIdentifier: String,
        adding: Bool
    ) {
        guard GoDiveReleaseFeatures.photosSpeciesCaptionsEnabled else { return }
        let identifier = photosLocalIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty else { return }
        guard PhotosSpeciesCaptionText.captionSpeciesName(commonName) != nil else { return }
        if GoDiveUnitTestHost.isActive() { return }
        #if canImport(Photos)
        Task.detached(priority: .utility) {
            await PhotosSpeciesCaptionQueue.shared.enqueue(
                localIdentifier: identifier,
                commonName: commonName,
                adding: adding
            )
        }
        #endif
    }
}

#if canImport(Photos)
private actor PhotosSpeciesCaptionQueue {
    static let shared = PhotosSpeciesCaptionQueue()

    private struct Tail {
        var token: UUID
        var task: Task<Void, Never>
    }

    private var tails: [String: Tail] = [:]

    func enqueue(localIdentifier: String, commonName: String, adding: Bool) {
        let token = UUID()
        let previous = tails[localIdentifier]?.task
        let task = Task.detached(priority: .utility) {
            await previous?.value
            await PhotosSpeciesCaptionLibrary.write(
                localIdentifier: localIdentifier,
                commonName: commonName,
                adding: adding
            )
        }
        tails[localIdentifier] = Tail(token: token, task: task)
        Task.detached(priority: .utility) {
            await task.value
            await self.finish(localIdentifier: localIdentifier, token: token)
        }
    }

    private func finish(localIdentifier: String, token: UUID) {
        guard tails[localIdentifier]?.token == token else { return }
        tails[localIdentifier] = nil
    }
}

struct PhotosSpeciesCaptionLibraryJob: Sendable {
    var localIdentifier: String
    var commonNames: [String]
}

enum PhotosSpeciesCaptionLibraryApplyResult: Sendable {
    case applied
    case missingAsset
    case failed
}

enum PhotosSpeciesCaptionLibrary {
    nonisolated private static let log = Logger(
        subsystem: "PrimoSoftware.GoDiveMVP",
        category: "PhotosSpeciesCaption"
    )

    nonisolated static func write(
        localIdentifier: String,
        commonName: String,
        adding: Bool
    ) async {
        guard #available(iOS 27, *) else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }

        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = assets.firstObject, asset.canPerform(.properties) else { return }

        let existing = asset.extendedMetadata.caption
        let updated = adding
            ? PhotosSpeciesCaptionText.adding(commonName, to: existing)
            : PhotosSpeciesCaptionText.removing(commonName, from: existing)
        guard !sameCaption(existing, updated) else { return }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest(for: asset)
                request.caption = updated
            }
        } catch {
            log.error("Photos caption update failed")
        }
    }

    /// Photos caption edits need iOS 27 and an existing read-write grant. This does not prompt.
    nonisolated static func libraryAccess() -> PhotosSpeciesCaptionCatchUpLibraryAccess {
        if GoDiveUnitTestHost.isActive() { return .unavailable }
        guard #available(iOS 27, *) else { return .unavailable }
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            return .ready
        default:
            return .permissionMissing
        }
    }

    /// Writes every species name for each asset. One library fetch covers the whole batch.
    nonisolated static func applyAdding(
        jobs: [PhotosSpeciesCaptionLibraryJob]
    ) async -> [String: PhotosSpeciesCaptionLibraryApplyResult] {
        guard !jobs.isEmpty else { return [:] }
        if GoDiveUnitTestHost.isActive() {
            return failedResults(for: jobs)
        }
        guard #available(iOS 27, *) else {
            return failedResults(for: jobs)
        }
        let fetched = PHAsset.fetchAssets(
            withLocalIdentifiers: jobs.map(\.localIdentifier),
            options: nil
        )
        var byID: [String: PHAsset] = [:]
        byID.reserveCapacity(jobs.count)
        fetched.enumerateObjects { asset, _, _ in
            byID[asset.localIdentifier] = asset
        }
        var results: [String: PhotosSpeciesCaptionLibraryApplyResult] = [:]
        results.reserveCapacity(jobs.count)
        for job in jobs {
            results[job.localIdentifier] = await applyAdding(job: job, asset: byID[job.localIdentifier])
        }
        return results
    }

    nonisolated private static func failedResults(
        for jobs: [PhotosSpeciesCaptionLibraryJob]
    ) -> [String: PhotosSpeciesCaptionLibraryApplyResult] {
        var blocked: [String: PhotosSpeciesCaptionLibraryApplyResult] = [:]
        blocked.reserveCapacity(jobs.count)
        for job in jobs {
            blocked[job.localIdentifier] = .failed
        }
        return blocked
    }

    nonisolated private static func applyAdding(
        job: PhotosSpeciesCaptionLibraryJob,
        asset: PHAsset?
    ) async -> PhotosSpeciesCaptionLibraryApplyResult {
        guard #available(iOS 27, *) else { return .failed }
        guard let asset else { return .missingAsset }
        guard asset.canPerform(.properties) else { return .failed }
        let existing = asset.extendedMetadata.caption
        var updated = existing
        for name in job.commonNames {
            updated = PhotosSpeciesCaptionText.adding(name, to: updated)
        }
        guard !sameCaption(existing, updated) else { return .applied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest(for: asset)
                request.caption = updated
            }
            return .applied
        } catch {
            log.error("Photos caption update failed")
            return .failed
        }
    }

    nonisolated private static func sameCaption(_ lhs: String?, _ rhs: String?) -> Bool {
        let left = lhs?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let right = rhs?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return left == right
    }
}
#endif
