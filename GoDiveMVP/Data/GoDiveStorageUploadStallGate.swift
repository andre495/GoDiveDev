import FirebaseStorage
import Foundation

/// Breaks a Storage upload into resumable slices instead of one request for the whole file.
///
/// `GTMSessionUploadFetcher` sends the entire object as a single chunk unless
/// `uploadChunkSizeBytes` is set, and Firebase requires that size to be a multiple of 256 KiB.
/// Cloud Storage's resumable-upload guidance uses 8 MiB: a dropped connection retries that slice,
/// and each finished slice reports progress so the stall gate can see that bytes are still moving.
nonisolated enum GoDiveStorageUploadChunking: Sendable {
    nonisolated static let alignmentBytes: Int64 = 256 * 1024
    nonisolated static let chunkSizeBytes: Int64 = 8 * 1024 * 1024

    nonisolated static var isAlignedChunkSize: Bool {
        chunkSizeBytes >= alignmentBytes && chunkSizeBytes % alignmentBytes == 0
    }

    nonisolated static func applyToDefaultStorage() {
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        Storage.storage().uploadChunkSizeBytes = chunkSizeBytes
    }
}


/// Cancels a Firebase Storage upload only when the network is down and bytes have stopped.
///
/// Progress arrives when an 8 MiB slice finishes, so a slow but connected transfer can sit quiet
/// for several minutes and still be healthy. While the path is up, this gate leaves the upload
/// alone and lets Storage report a real failure. After the network drops, **3 minutes** with no
/// new bytes cancels it. Any increase in uploaded bytes resets that clock.
nonisolated enum GoDiveStorageUploadStallGate {
    nonisolated static let noProgressInterval: Duration = .seconds(180)
    /// How often to re-check the path while a connected upload is quiet.
    nonisolated static let connectedPollInterval: Duration = .seconds(5)

    nonisolated enum Failure: Error, Equatable {
        case noProgress
        case missingMetadata
    }

    nonisolated struct Sample: Equatable, Sendable {
        var uploadedBytes: Int64
        var lastAdvance: ContinuousClock.Instant
    }

    /// Byte count must increase to move `lastAdvance`. Equal or lower counts keep the previous clock.
    nonisolated static func noting(
        bytes: Int64,
        at now: ContinuousClock.Instant,
        previous: Sample?
    ) -> Sample {
        let uploaded = max(0, bytes)
        guard let previous else {
            return Sample(uploadedBytes: uploaded, lastAdvance: now)
        }
        guard uploaded > previous.uploadedBytes else { return previous }
        return Sample(uploadedBytes: uploaded, lastAdvance: now)
    }

    /// Quiet bytes are a stall only while the network is down. A connected transfer keeps going.
    nonisolated static func isStalled(
        sample: Sample,
        now: ContinuousClock.Instant,
        networkConnected: Bool,
        interval: Duration = noProgressInterval
    ) -> Bool {
        guard !networkConnected else { return false }
        return sample.lastAdvance.duration(to: now) >= interval
    }

    /// `uploadTask` must already be started (`putData` / `putFile`). Cancels it on stall or if this task is cancelled.
    nonisolated static func run(
        _ uploadTask: StorageUploadTask,
        onProgress: @escaping @Sendable (Int64) -> Void = { _ in }
    ) async throws -> StorageMetadata {
        let session = UploadSession(uploadTask: uploadTask, onProgress: onProgress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start(continuation: continuation)
            }
        } onCancel: {
            session.cancel()
        }
    }

    nonisolated static func waitUntilStalled(
        clock: GoDiveStorageUploadStallClockBox,
        interval: Duration = noProgressInterval,
        isNetworkConnected: @Sendable () -> Bool = {
            AppNetworkConnectivitySnapshot.shared.allowsCloudMediaFetch
        }
    ) async throws {
        let time = ContinuousClock()
        while true {
            try Task.checkCancellation()
            let now = time.now
            let sample = clock.snapshot()
            let connected = isNetworkConnected()
            if isStalled(sample: sample, now: now, networkConnected: connected, interval: interval) {
                return
            }
            let elapsed = sample.lastAdvance.duration(to: now)
            let remaining = interval - elapsed
            let pause: Duration
            if connected {
                pause = connectedPollInterval
            } else if remaining > .zero {
                pause = min(remaining, connectedPollInterval)
            } else {
                return
            }
            try await Task.sleep(for: pause)
        }
    }
}

nonisolated final class GoDiveStorageUploadStallClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var sample: GoDiveStorageUploadStallGate.Sample

    nonisolated init(at start: ContinuousClock.Instant) {
        sample = GoDiveStorageUploadStallGate.noting(bytes: 0, at: start, previous: nil)
    }

    nonisolated func note(bytes: Int64, at now: ContinuousClock.Instant) {
        lock.lock()
        sample = GoDiveStorageUploadStallGate.noting(bytes: bytes, at: now, previous: sample)
        lock.unlock()
    }

    nonisolated func snapshot() -> GoDiveStorageUploadStallGate.Sample {
        lock.lock()
        defer { lock.unlock() }
        return sample
    }
}

nonisolated private final class UploadSession: @unchecked Sendable {
    private let lock = NSLock()
    private let uploadTask: StorageUploadTask
    private let onProgress: @Sendable (Int64) -> Void
    private let clock: GoDiveStorageUploadStallClockBox
    private var continuation: CheckedContinuation<StorageMetadata, Error>?
    private var finished = false
    private var watch: Task<Void, Never>?
    private var observerHandles: [String] = []

    nonisolated init(
        uploadTask: StorageUploadTask,
        onProgress: @escaping @Sendable (Int64) -> Void
    ) {
        self.uploadTask = uploadTask
        self.onProgress = onProgress
        clock = GoDiveStorageUploadStallClockBox(at: ContinuousClock().now)
    }

    nonisolated func start(continuation: CheckedContinuation<StorageMetadata, Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()

        let progressHandle = uploadTask.observe(.progress) { [weak self] snapshot in
            guard let self else { return }
            let bytes = snapshot.progress?.completedUnitCount ?? 0
            self.clock.note(bytes: bytes, at: ContinuousClock().now)
            self.onProgress(bytes)
        }
        let successHandle = uploadTask.observe(.success) { [weak self] snapshot in
            guard let self else { return }
            guard let metadata = snapshot.metadata else {
                self.fail(GoDiveStorageUploadStallGate.Failure.missingMetadata)
                return
            }
            self.succeed(metadata)
        }
        let failureHandle = uploadTask.observe(.failure) { [weak self] snapshot in
            self?.fail(snapshot.error ?? CancellationError())
        }
        lock.lock()
        observerHandles = [progressHandle, successHandle, failureHandle]
        lock.unlock()

        let watch = Task.detached { [weak self] in
            guard let self else { return }
            do {
                try await GoDiveStorageUploadStallGate.waitUntilStalled(clock: self.clock)
            } catch {
                return
            }
            guard self.resume(.failure(GoDiveStorageUploadStallGate.Failure.noProgress)) else { return }
            self.uploadTask.cancel()
        }
        lock.lock()
        if finished {
            lock.unlock()
            watch.cancel()
        } else {
            self.watch = watch
            lock.unlock()
        }
    }

    nonisolated func cancel() {
        guard resume(.failure(CancellationError())) else { return }
        uploadTask.cancel()
    }

    nonisolated private func succeed(_ metadata: StorageMetadata) {
        _ = resume(.success(metadata))
    }

    nonisolated private func fail(_ error: Error) {
        _ = resume(.failure(error))
    }

    @discardableResult
    nonisolated private func resume(_ result: Result<StorageMetadata, Error>) -> Bool {
        lock.lock()
        guard !finished, let continuation else {
            lock.unlock()
            return false
        }
        finished = true
        let watch = self.watch
        let handles = observerHandles
        self.watch = nil
        self.continuation = nil
        observerHandles = []
        lock.unlock()

        watch?.cancel()
        for handle in handles {
            uploadTask.removeObserver(withHandle: handle)
        }
        continuation.resume(with: result)
        return true
    }
}
