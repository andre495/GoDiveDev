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
    var data: Data
    var width: Int
    var height: Int
    var tier: GoDiveSharedVideoExportTier
}

/// Chooses whether a transcoded MP4 is uploaded, retried smaller, or abandoned.
enum GoDiveSharedVideoExportPolicy: Sendable {
    nonisolated static let attemptOrder: [GoDiveSharedVideoExportTier] = [.fullHD, .hd720]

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
