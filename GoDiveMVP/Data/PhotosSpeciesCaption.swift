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

    nonisolated static func applying(
        _ edits: [PhotosSpeciesCaptionEdit],
        to caption: String?
    ) -> String? {
        var current = caption
        for edit in edits {
            current = edit.adding
                ? adding(edit.commonName, to: current)
                : removing(edit.commonName, from: current)
        }
        return current
    }

    /// Drops catch-up adds that would put back a name this session already removed.
    nonisolated static func editsToApply(
        _ edits: [PhotosSpeciesCaptionEdit],
        catchUpBlockedNames: Set<String>
    ) -> [PhotosSpeciesCaptionEdit] {
        var blocked = catchUpBlockedNames
        for edit in edits where !edit.adding && !edit.fromCatchUp {
            if let name = captionSpeciesName(edit.commonName)?.lowercased() {
                blocked.insert(name)
            }
        }
        return edits.filter { edit in
            guard edit.fromCatchUp, edit.adding else { return true }
            guard let name = captionSpeciesName(edit.commonName)?.lowercased() else { return false }
            return !blocked.contains(name)
        }
    }

    nonisolated static func isSame(_ lhs: String?, _ rhs: String?) -> Bool {
        let left = lhs?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let right = rhs?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return left == right
    }

    nonisolated private static func lines(in caption: String?) -> [String] {
        guard let caption else { return [] }
        return caption
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

struct PhotosSpeciesCaptionEdit: Equatable, Sendable {
    var commonName: String
    var adding: Bool
    var fromCatchUp: Bool = false
}

/// Writes a tagged species common name into the Apple Photos caption for that media asset.
///
/// Caption read/write is available on iOS 27. On earlier systems, or when Photos access is
/// missing, this returns without changing the library. A tag the user just made runs at
/// user-initiated priority so the system does not defer it the way it defers utility work.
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
        let edit = PhotosSpeciesCaptionEdit(commonName: commonName, adding: adding)
        Task.detached(priority: .userInitiated) {
            _ = await PhotosSpeciesCaptionQueue.shared.apply(
                localIdentifier: identifier,
                edits: [edit]
            )
        }
        #endif
    }
}

enum PhotosSpeciesCaptionLibraryRead: Sendable {
    case caption(String?)
    case missingAsset
    case unavailable
}

enum PhotosSpeciesCaptionMemory: Equatable, Sendable {
    /// Photos has not been read yet, or the last read failed.
    case unknown
    /// The caption we last read or successfully wrote. The library copy can lag behind this.
    case value(String?)
}

nonisolated protocol PhotosSpeciesCaptionLibraryClient: Sendable {
    func readCaption(
        localIdentifier: String,
        priority: TaskPriority
    ) async -> PhotosSpeciesCaptionLibraryRead

    func writeCaption(
        _ caption: String?,
        localIdentifier: String,
        priority: TaskPriority
    ) async -> PhotosSpeciesCaptionLibraryApplyResult
}

/// Serializes caption edits for one Photos asset and keeps the caption just written.
///
/// A second tag used to read Photos again before the first change was visible, then save a
/// caption that dropped the name from the first tag. Follow-up edits apply on top of the
/// in-memory caption and become one library write when they land before that write starts.
actor PhotosSpeciesCaptionQueue {
    static let shared = PhotosSpeciesCaptionQueue(client: PhotosSpeciesCaptionPhotoLibraryClient())

    private struct PendingEdit {
        var edit: PhotosSpeciesCaptionEdit
        var waiter: UUID?
    }

    private struct AssetState {
        var pending: [PendingEdit] = []
        var memory: PhotosSpeciesCaptionMemory = .unknown
        var drain: Task<Void, Never>?
    }

    private let client: any PhotosSpeciesCaptionLibraryClient
    private let retryDelay: Duration
    private var assets: [String: AssetState] = [:]
    private var catchUpSuppressed: [String: Set<String>] = [:]
    private var waiters: [UUID: CheckedContinuation<PhotosSpeciesCaptionLibraryApplyResult, Never>] = [:]
    private var finished: [UUID: PhotosSpeciesCaptionLibraryApplyResult] = [:]

    init(client: any PhotosSpeciesCaptionLibraryClient, retryDelay: Duration = .milliseconds(200)) {
        self.client = client
        self.retryDelay = retryDelay
    }

    func apply(
        localIdentifier: String,
        edits: [PhotosSpeciesCaptionEdit]
    ) async -> PhotosSpeciesCaptionLibraryApplyResult {
        let identifier = localIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty, !edits.isEmpty else { return .applied }
        let waiter = UUID()
        var asset = assets[identifier] ?? AssetState()
        asset.pending.append(contentsOf: edits.map { PendingEdit(edit: $0, waiter: waiter) })
        let interactive = edits.contains { !$0.fromCatchUp }
        if asset.drain == nil {
            asset.drain = Task.detached(priority: interactive ? .userInitiated : .utility) {
                await self.drain(identifier)
            }
        }
        assets[identifier] = asset
        return await withCheckedContinuation { continuation in
            if let result = self.finished.removeValue(forKey: waiter) {
                continuation.resume(returning: result)
            } else {
                self.waiters[waiter] = continuation
            }
        }
    }

    private func drain(_ localIdentifier: String) async {
        var readAttempts = 0
        var writeAttempts = 0
        while true {
            guard var asset = assets[localIdentifier] else { return }
            let batch = asset.pending
            if batch.isEmpty {
                asset.drain = nil
                assets[localIdentifier] = asset
                return
            }
            asset.pending.removeAll()
            assets[localIdentifier] = asset

            let prepared = PhotosSpeciesCaptionText.editsToApply(
                batch.map(\.edit),
                catchUpBlockedNames: catchUpSuppressed[localIdentifier] ?? []
            )
            if prepared.isEmpty {
                resume(waitersIn: batch, result: .applied)
                readAttempts = 0
                writeAttempts = 0
                continue
            }

            let interactive = prepared.contains { !$0.fromCatchUp }
            let priority: TaskPriority = interactive ? .userInitiated : .utility
            let resolution = await resolveBase(
                localIdentifier: localIdentifier,
                priority: priority,
                batch: batch,
                readAttempts: readAttempts
            )
            let base: String?
            switch resolution {
            case .ready(let caption, readAttempts: let attempts):
                base = caption
                readAttempts = attempts
            case .retry(readAttempts: let attempts):
                readAttempts = attempts
                continue
            case .stop:
                readAttempts = 0
                writeAttempts = 0
                continue
            }

            let updated = PhotosSpeciesCaptionText.applying(prepared, to: base)
            if PhotosSpeciesCaptionText.isSame(base, updated) {
                assets[localIdentifier]?.memory = .value(updated)
                noteLiveEdits(prepared, localIdentifier: localIdentifier)
                resume(waitersIn: batch, result: .applied)
                writeAttempts = 0
                continue
            }

            switch await client.writeCaption(updated, localIdentifier: localIdentifier, priority: priority) {
            case .applied:
                assets[localIdentifier]?.memory = .value(updated)
                noteLiveEdits(prepared, localIdentifier: localIdentifier)
                resume(waitersIn: batch, result: .applied)
                writeAttempts = 0
            case .missingAsset:
                assets[localIdentifier]?.memory = .unknown
                resume(waitersIn: batch, result: .missingAsset)
                writeAttempts = 0
            case .failed:
                writeAttempts += 1
                if writeAttempts < 2, await pauseBeforeRetry() {
                    prepend(batch, to: localIdentifier)
                    continue
                }
                resume(waitersIn: batch, result: .failed)
                writeAttempts = 0
            }
        }
    }

    private enum BaseResolution {
        case ready(String?, readAttempts: Int)
        case retry(readAttempts: Int)
        case stop
    }

    private func resolveBase(
        localIdentifier: String,
        priority: TaskPriority,
        batch: [PendingEdit],
        readAttempts: Int
    ) async -> BaseResolution {
        switch assets[localIdentifier]?.memory ?? .unknown {
        case .value(let caption):
            return .ready(caption, readAttempts: readAttempts)
        case .unknown:
            break
        }
        switch await client.readCaption(localIdentifier: localIdentifier, priority: priority) {
        case .caption(let caption):
            assets[localIdentifier]?.memory = .value(caption)
            return .ready(caption, readAttempts: 0)
        case .missingAsset:
            resume(waitersIn: batch, result: .missingAsset)
            return .stop
        case .unavailable:
            let attempts = readAttempts + 1
            if attempts < 2, await pauseBeforeRetry() {
                prepend(batch, to: localIdentifier)
                return .retry(readAttempts: attempts)
            }
            resume(waitersIn: batch, result: .failed)
            return .stop
        }
    }

    private func prepend(_ batch: [PendingEdit], to localIdentifier: String) {
        guard var asset = assets[localIdentifier] else { return }
        asset.pending = batch + asset.pending
        assets[localIdentifier] = asset
    }

    private func noteLiveEdits(_ edits: [PhotosSpeciesCaptionEdit], localIdentifier: String) {
        var blocked = catchUpSuppressed[localIdentifier] ?? []
        for edit in edits where !edit.fromCatchUp {
            guard let name = PhotosSpeciesCaptionText.captionSpeciesName(edit.commonName)?.lowercased() else {
                continue
            }
            if edit.adding {
                blocked.remove(name)
            } else {
                blocked.insert(name)
            }
        }
        catchUpSuppressed[localIdentifier] = blocked.isEmpty ? nil : blocked
    }

    private func resume(
        waitersIn batch: [PendingEdit],
        result: PhotosSpeciesCaptionLibraryApplyResult
    ) {
        for id in Set(batch.compactMap(\.waiter)) {
            if let continuation = waiters.removeValue(forKey: id) {
                continuation.resume(returning: result)
            } else {
                finished[id] = result
            }
        }
    }

    private func pauseBeforeRetry() async -> Bool {
        guard !Task.isCancelled else { return false }
        guard retryDelay > .zero else { return true }
        do {
            try await Task.sleep(for: retryDelay)
        } catch {
            return false
        }
        return !Task.isCancelled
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

#if canImport(Photos)
private nonisolated struct PhotosSpeciesCaptionPhotoLibraryClient: PhotosSpeciesCaptionLibraryClient, Sendable {
    nonisolated private static let log = Logger(
        subsystem: "PrimoSoftware.GoDiveMVP",
        category: "PhotosSpeciesCaption"
    )

    nonisolated func readCaption(
        localIdentifier: String,
        priority: TaskPriority
    ) async -> PhotosSpeciesCaptionLibraryRead {
        guard #available(iOS 27, *) else { return .unavailable }
        return await Task.detached(priority: priority) {
            Self.readNow(localIdentifier)
        }.value
    }

    nonisolated func writeCaption(
        _ caption: String?,
        localIdentifier: String,
        priority: TaskPriority
    ) async -> PhotosSpeciesCaptionLibraryApplyResult {
        guard #available(iOS 27, *) else { return .failed }
        return await Task.detached(priority: priority) {
            await Self.writeNow(caption, localIdentifier: localIdentifier)
        }.value
    }

    @available(iOS 27, *)
    nonisolated private static func readNow(
        _ localIdentifier: String
    ) -> PhotosSpeciesCaptionLibraryRead {
        guard libraryIsWritable() else { return .unavailable }
        let options = PHFetchOptions()
        options.prefetchAssetExtendedMetadata = true
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: options)
        guard let asset = assets.firstObject else { return .missingAsset }
        guard asset.canPerform(.properties) else { return .unavailable }
        return .caption(asset.extendedMetadata.caption)
    }

    @available(iOS 27, *)
    nonisolated private static func writeNow(
        _ caption: String?,
        localIdentifier: String
    ) async -> PhotosSpeciesCaptionLibraryApplyResult {
        guard libraryIsWritable() else { return .failed }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = assets.firstObject else { return .missingAsset }
        guard asset.canPerform(.properties) else { return .failed }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest(for: asset)
                request.caption = caption
            }
            return .applied
        } catch {
            log.error("Photos caption update failed")
            return .failed
        }
    }

    @available(iOS 27, *)
    nonisolated private static func libraryIsWritable() -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            return true
        default:
            return false
        }
    }
}

enum PhotosSpeciesCaptionLibrary {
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

    /// Writes every species name for each asset through the shared caption queue.
    ///
    /// One asset at a time, with a yield between them, so a tag the user just made can
    /// start its own Photos update instead of waiting out the whole catch-up.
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
        var results: [String: PhotosSpeciesCaptionLibraryApplyResult] = [:]
        results.reserveCapacity(jobs.count)
        for job in jobs {
            let edits = job.commonNames.map {
                PhotosSpeciesCaptionEdit(commonName: $0, adding: true, fromCatchUp: true)
            }
            results[job.localIdentifier] = await PhotosSpeciesCaptionQueue.shared.apply(
                localIdentifier: job.localIdentifier,
                edits: edits
            )
            await Task.yield()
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
}
#else
private nonisolated struct PhotosSpeciesCaptionPhotoLibraryClient: PhotosSpeciesCaptionLibraryClient, Sendable {
    nonisolated func readCaption(
        localIdentifier: String,
        priority: TaskPriority
    ) async -> PhotosSpeciesCaptionLibraryRead {
        _ = (localIdentifier, priority)
        return .unavailable
    }

    nonisolated func writeCaption(
        _ caption: String?,
        localIdentifier: String,
        priority: TaskPriority
    ) async -> PhotosSpeciesCaptionLibraryApplyResult {
        _ = (caption, localIdentifier, priority)
        return .failed
    }
}
#endif
