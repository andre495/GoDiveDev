import Foundation
#if canImport(Photos)
import Photos
#endif

/// Saves a system-camera capture into Photos and returns the new asset's local identifier.
/// Activity media stores library pointers, so a capture has to land in Photos before it can be linked.
enum ActivityCapturedMediaLibrarySave: Sendable {

    struct SavedReference: Sendable, Equatable {
        var localIdentifier: String
        var mediaKind: DiveMediaKind
        var capturedAt: Date
    }

    enum Failure: Error, Equatable {
        case notAuthorized
        case saveFailed
    }

    static func save(_ capture: ActivityCameraCapture) async -> Result<SavedReference, Failure> {
        let fileURL = capture.fileURL
        defer { try? FileManager.default.removeItem(at: fileURL) }

        guard await DiveLibraryMediaAutoAttach.requestPhotoLibraryReadAccess() else {
            return .failure(.notAuthorized)
        }

        #if canImport(Photos)
        let capturedAt = capture.capturedAt
        let resourceType: PHAssetResourceType = capture.kind.resourceIsVideo ? .video : .photo
        let box = LocalIdentifierBox()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = capturedAt
                request.addResource(with: resourceType, fileURL: fileURL, options: nil)
                box.value = request.placeholderForCreatedAsset?.localIdentifier
            }
        } catch {
            return .failure(.saveFailed)
        }

        guard let localIdentifier = box.value,
              DiveActivityMediaStorage.shouldReferenceLibraryAsset(localIdentifier: localIdentifier) else {
            return .failure(.saveFailed)
        }
        return .success(
            SavedReference(
                localIdentifier: localIdentifier,
                mediaKind: capture.kind.diveMediaKind,
                capturedAt: capturedAt
            )
        )
        #else
        return .failure(.saveFailed)
        #endif
    }
}

#if canImport(Photos)
private final class LocalIdentifierBox: @unchecked Sendable {
    var value: String?
}
#endif
