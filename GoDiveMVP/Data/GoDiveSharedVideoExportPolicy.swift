import Foundation

/// Friend-share video encode order. Full HD first; 720p when that preset fails or exceeds Storage.
enum GoDiveSharedVideoExportTier: String, Sendable, Equatable {
    case fullHD
    case hd720

    nonisolated var width: Int {
        switch self {
        case .fullHD: return 1920
        case .hd720: return 1280
        }
    }

    nonisolated var height: Int {
        switch self {
        case .fullHD: return 1080
        case .hd720: return 720
        }
    }
}

enum GoDiveSharedVideoExportFailure: String, Sendable, Equatable {
    case assetUnavailable
    case transcodeFailed
    case oversize
}

enum GoDiveSharedVideoExportDecision: Sendable, Equatable {
    case upload(GoDiveSharedVideoExportTier)
    case retry(GoDiveSharedVideoExportTier, reason: GoDiveSharedVideoExportFailure)
    case giveUp(GoDiveSharedVideoExportFailure)
}

struct GoDiveSharedVideoExportPayload: Sendable {
    /// Encoded MP4 on disk. The caller deletes it after Storage accepts the upload.
    var fileURL: URL
    var byteCount: Int
    var width: Int
    var height: Int
    var tier: GoDiveSharedVideoExportTier
}

struct GoDiveSharedPhotoExportAttempt: Equatable, Sendable {
    var maxPixelEdge: Int
    var quality: CGFloat
}

/// Shrinks a share JPEG until it fits the content cap: quality first, then a smaller edge.
enum GoDiveSharedPhotoExportPolicy: Sendable {
    nonisolated static let qualities: [CGFloat] = [0.85, 0.75, 0.6, 0.45]
    nonisolated static let edgeScales: [CGFloat] = [1, 0.75, 0.5]

    nonisolated static func attempts(
        maxPixelEdge: Int = GoDiveSharedMediaLimits.photoContentMaxPixelEdge
    ) -> [GoDiveSharedPhotoExportAttempt] {
        var attempts: [GoDiveSharedPhotoExportAttempt] = []
        attempts.reserveCapacity(qualities.count * edgeScales.count)
        for scale in edgeScales {
            let edge = max(1, Int((CGFloat(maxPixelEdge) * scale).rounded()))
            for quality in qualities {
                attempts.append(GoDiveSharedPhotoExportAttempt(maxPixelEdge: edge, quality: quality))
            }
        }
        return attempts
    }
}

/// PhotoKit load for a friend-share video. Home playback keeps its own short timeouts.
enum GoDiveSharedVideoPhotoKitLoad: Sendable {
    /// Medium rendition, same idea as Home carousel. The 4K original is not what we upload.
    nonisolated static let usesMediumRendition = true
    /// A multi-minute iCloud download must not block Home playback on the shared PhotoKit gate.
    nonisolated static let usesHomeCarouselPhotoKitGate = false
    /// No byte progress yet. Longer than Home's 15s so a medium iCloud file can start.
    nonisolated static let softTimeoutSeconds: Double = 45
    /// Keep waiting while iCloud is still delivering bytes.
    nonisolated static let hardTimeoutSeconds: Double = 8 * 60

    nonisolated static func shouldFail(
        elapsedSeconds: Double,
        hasSeenProgress: Bool
    ) -> Bool {
        DiveMediaVideoLoad.shouldFailVideoRequest(
            elapsedSeconds: elapsedSeconds,
            hasSeenProgress: hasSeenProgress,
            softTimeoutSeconds: softTimeoutSeconds,
            hardTimeoutSeconds: hardTimeoutSeconds
        )
    }
}

/// Chooses whether a transcoded MP4 is uploaded, retried smaller, or abandoned.
enum GoDiveSharedVideoExportPolicy: Sendable {
    nonisolated static let attemptOrder: [GoDiveSharedVideoExportTier] = [.fullHD, .hd720]

    /// Encoder target under the Storage cap. AVFoundation may write slightly past `fileLengthLimit`.
    nonisolated static func exportFileLengthLimit(
        maxBytes: Int = GoDiveSharedMediaLimits.videoStorageMaxBytes
    ) -> Int64 {
        let margin = min(2_000_000, max(maxBytes / 10, 1))
        return Int64(max(maxBytes - margin, 1))
    }

    /// `exportedByteCount == nil` means the preset produced no file.
    nonisolated static func decision(
        tier: GoDiveSharedVideoExportTier,
        exportedByteCount: Int?,
        maxBytes: Int = GoDiveSharedMediaLimits.videoStorageMaxBytes
    ) -> GoDiveSharedVideoExportDecision {
        if let exportedByteCount, exportedByteCount > 0, exportedByteCount <= maxBytes {
            return .upload(tier)
        }
        let failure: GoDiveSharedVideoExportFailure
        if let exportedByteCount, exportedByteCount > maxBytes {
            failure = .oversize
        } else {
            failure = .transcodeFailed
        }
        if let next = nextTier(after: tier) {
            return .retry(next, reason: failure)
        }
        return .giveUp(failure)
    }

    nonisolated static func nextTier(after tier: GoDiveSharedVideoExportTier) -> GoDiveSharedVideoExportTier? {
        guard let index = attemptOrder.firstIndex(of: tier) else { return nil }
        let next = attemptOrder.index(after: index)
        guard next < attemptOrder.endIndex else { return nil }
        return attemptOrder[next]
    }
}
