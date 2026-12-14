import Foundation
import os
#if canImport(Photos)
import Photos
#endif
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(ImageIO)
import ImageIO
#endif

/// Builds tiered upload bytes for friend-visible shared activity media (dives + snorkels).
///
/// Phase one of a publish only needs **`exportThumbnailJPEG`** (stored 256 px preview bytes when
/// available — no PhotoKit). The expensive content tiers (**4096 px JPEG**, **1080p MP4**, **720p**
/// fallback) are exported lazily by the background upload queue via the `photosLocalIdentifier` variants.
///
/// Encode / PhotoKit / transcode work is **nonisolated** so friend-share publish does not monopolize
/// the main actor after imports and edits.
enum GoDiveSharedMediaExport: Sendable {
    nonisolated private static let log = Logger(
        subsystem: "PrimoSoftware.GoDiveMVP",
        category: "FriendShareMediaExport"
    )

    @MainActor
    static func exportThumbnailJPEG<T: ActivityOverviewGalleryMedia>(for media: T) async -> Data? {
        await exportThumbnailJPEG(
            previewJPEGData: media.previewJPEGData,
            photosLocalIdentifier: media.libraryAssetLocalIdentifier
        )
    }

    /// Thumbnail export from Sendable inputs — safe to call off the main actor.
    nonisolated static func exportThumbnailJPEG(
        previewJPEGData: Data?,
        photosLocalIdentifier: String?
    ) async -> Data? {
        await Task.detached(priority: .utility) {
            if let preview = previewJPEGData, !preview.isEmpty {
                if preview.count <= GoDiveSharedMediaLimits.thumbMaxBytes {
                    return preview
                }
                #if canImport(UIKit)
                if let image = UIImage(data: preview) {
                    return DiveMediaPreviewPersistence.encodePreviewJPEG(image)
                }
                #endif
            }
            let localID = photosLocalIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !localID.isEmpty else { return nil }
            #if canImport(Photos) && canImport(UIKit)
            let edge = DiveMediaPreviewPersistence.storedPreviewEdge
            guard let image = await DiveMediaReferenceLoader.imageForBackgroundExport(
                localIdentifier: localID,
                targetSize: CGSize(width: edge, height: edge),
                contentMode: .aspectFill,
                deliveryMode: .highQualityFormat
            ) else { return nil }
            return DiveMediaPreviewPersistence.encodePreviewJPEG(image)
            #else
            return nil
            #endif
        }.value
    }

    /// Full-quality share JPEG for the content tier (background queue).
    nonisolated static func exportPhotoContentJPEG(photosLocalIdentifier: String) async -> Data? {
        let localID = photosLocalIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !localID.isEmpty else { return nil }
        return await Task.detached(priority: .utility) {
            #if canImport(Photos) && canImport(UIKit)
            let edge = CGFloat(GoDiveSharedMediaLimits.photoContentMaxPixelEdge)
            guard let image = await DiveMediaReferenceLoader.imageForBackgroundExport(
                localIdentifier: localID,
                targetSize: CGSize(width: edge, height: edge),
                contentMode: .aspectFill,
                deliveryMode: .highQualityFormat
            ) else { return nil }
            return sharePhotoJPEG(from: image)
            #else
            return nil
            #endif
        }.value
    }

    /// 1080p / 30 s MP4 for the content tier, falling back to 720p (background queue).
    ///
    /// The Photos load uses a medium rendition and does not take the Home carousel PhotoKit gate.
    nonisolated static func exportSharedVideoMP4(
        photosLocalIdentifier: String,
        mediaID: UUID
    ) async -> GoDiveSharedVideoExportPayload? {
        let localID = photosLocalIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !localID.isEmpty else {
            logExportFailure(.assetUnavailable, mediaID: mediaID)
            return nil
        }
        #if canImport(Photos) && canImport(AVFoundation)
        let asset: AVAsset?
        if GoDiveSharedVideoPhotoKitLoad.usesHomeCarouselPhotoKitGate {
            asset = await DiveMediaVideoPhotoKitGate.withExclusiveAccess {
                await DiveMediaReferenceLoader.loadVideoAssetForBackgroundExport(
                    localIdentifier: localID
                )
            }
        } else {
            asset = await DiveMediaReferenceLoader.loadVideoAssetForBackgroundExport(
                localIdentifier: localID
            )
        }
        guard !Task.isCancelled else { return nil }
        guard let asset else {
            logExportFailure(.assetUnavailable, mediaID: mediaID)
            return nil
        }

        return await Task.detached(priority: .utility) {
            await encodeSharedVideo(asset: asset, mediaID: mediaID)
        }.value
        #else
        logExportFailure(.assetUnavailable, mediaID: mediaID)
        return nil
        #endif
    }

    nonisolated static func logExportFailure(
        _ failure: GoDiveSharedVideoExportFailure,
        mediaID: UUID
    ) {
        log.error(
            "Shared video export \(failure.rawValue, privacy: .public) media=\(mediaID.uuidString, privacy: .private)"
        )
    }

    #if canImport(UIKit)
    nonisolated static func sharePhotoJPEG(from image: UIImage) -> Data? {
        for attempt in GoDiveSharedPhotoExportPolicy.attempts() {
            let normalized = normalizedSharePhotoImage(
                from: image,
                maxPixelEdge: attempt.maxPixelEdge
            )
            guard let data = normalized.jpegData(compressionQuality: attempt.quality),
                  !data.isEmpty,
                  data.count <= GoDiveSharedMediaLimits.photoContentMaxBytes
            else { continue }
            return data
        }
        return nil
    }

    /// Re-encodes through a bitmap context so location / EXIF metadata is not copied into shared JPEGs.
    nonisolated static func normalizedSharePhotoImage(
        from image: UIImage,
        maxPixelEdge: Int = GoDiveSharedMediaLimits.photoContentMaxPixelEdge
    ) -> UIImage {
        let scaled = DiveMediaPreviewPersistence.scaledImage(
            image,
            maxPixelEdge: CGFloat(maxPixelEdge)
        )
        let pixelWidth = max(scaled.size.width * scaled.scale, 1)
        let pixelHeight = max(scaled.size.height * scaled.scale, 1)
        let targetSize = CGSize(width: pixelWidth, height: pixelHeight)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            scaled.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    nonisolated static func jpegDimensions(_ data: Data) -> (width: Int, height: Int)? {
        guard let image = UIImage(data: data) else { return nil }
        let width = Int((image.size.width * image.scale).rounded())
        let height = Int((image.size.height * image.scale).rounded())
        guard width > 0, height > 0 else { return nil }
        return (width, height)
    }

    #if canImport(ImageIO)
    nonisolated static func jpegContainsGPSMetadata(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return false }
        return properties[kCGImagePropertyGPSDictionary] != nil
    }
    #endif
    #endif

    nonisolated static func cappedVideoExportDurationSeconds(_ sourceSeconds: Double) -> Double {
        guard sourceSeconds.isFinite, sourceSeconds > 0 else { return 0 }
        return min(sourceSeconds, GoDiveSharedMediaLimits.maxSharedVideoDurationSeconds)
    }

    #if canImport(AVFoundation)
    nonisolated private static func encodeSharedVideo(
        asset: AVAsset,
        mediaID: UUID
    ) async -> GoDiveSharedVideoExportPayload? {
        var tier = GoDiveSharedVideoExportTier.fullHD
        while true {
            let file = await writeSharedMP4(asset: asset, presetName: presetName(for: tier))
            switch GoDiveSharedVideoExportPolicy.decision(
                tier: tier,
                exportedByteCount: file?.byteCount
            ) {
            case .upload:
                guard let fileURL = file?.fileURL else {
                    logExportFailure(.transcodeFailed, mediaID: mediaID)
                    return nil
                }
                return GoDiveSharedVideoExportPayload(
                    fileURL: fileURL,
                    byteCount: file?.byteCount ?? 0,
                    width: tier.width,
                    height: tier.height,
                    tier: tier
                )
            case .retry(let next, let reason):
                if let fileURL = file?.fileURL {
                    try? FileManager.default.removeItem(at: fileURL)
                }
                logExportFailure(reason, mediaID: mediaID)
                tier = next
            case .giveUp(let reason):
                if let fileURL = file?.fileURL {
                    try? FileManager.default.removeItem(at: fileURL)
                }
                logExportFailure(reason, mediaID: mediaID)
                return nil
            }
        }
    }

    nonisolated private static func presetName(for tier: GoDiveSharedVideoExportTier) -> String {
        switch tier {
        case .fullHD: return AVAssetExportPreset1920x1080
        case .hd720: return AVAssetExportPreset1280x720
        }
    }

    nonisolated private struct SharedMP4File: Sendable {
        var byteCount: Int
        /// Set only when the file is small enough to upload. Oversized encodes are deleted first.
        var fileURL: URL?
    }

    nonisolated private static func writeSharedMP4(
        asset: AVAsset,
        presetName: String
    ) async -> SharedMP4File? {
        let composition = AVMutableComposition()
        guard let sourceVideo = try? await asset.loadTracks(withMediaType: .video).first else {
            return nil
        }

        let duration = (try? await asset.load(.duration)) ?? .zero
        let cappedSeconds = cappedVideoExportDurationSeconds(duration.seconds)
        guard cappedSeconds > 0.25 else { return nil }
        let timeRange = CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: cappedSeconds, preferredTimescale: 600)
        )

        guard let videoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { return nil }
        try? videoTrack.insertTimeRange(timeRange, of: sourceVideo, at: .zero)

        if let sourceAudio = try? await asset.loadTracks(withMediaType: .audio).first,
           let audioTrack = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            try? audioTrack.insertTimeRange(timeRange, of: sourceAudio, at: .zero)
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("godive-shared-media-\(UUID().uuidString).mp4")

        guard let export = AVAssetExportSession(
            asset: composition,
            presetName: presetName
        ) else { return nil }
        export.outputURL = outputURL
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        // Bitrate follows the cap during the encode, so an oversize 1080p file is not finished and discarded.
        export.fileLengthLimit = GoDiveSharedVideoExportPolicy.exportFileLengthLimit()

        if #available(iOS 18.0, *) {
            do {
                try await export.export(to: outputURL, as: .mp4)
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                return nil
            }
        } else {
            await export.export()
            guard export.status == .completed else {
                try? FileManager.default.removeItem(at: outputURL)
                return nil
            }
        }

        let byteCount = (try? outputURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        guard let byteCount, byteCount > 0 else {
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
        if byteCount > GoDiveSharedMediaLimits.videoStorageMaxBytes {
            try? FileManager.default.removeItem(at: outputURL)
            return SharedMP4File(byteCount: byteCount, fileURL: nil)
        }
        return SharedMP4File(byteCount: byteCount, fileURL: outputURL)
    }
    #endif
}
