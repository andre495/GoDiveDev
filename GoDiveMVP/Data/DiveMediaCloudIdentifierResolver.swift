import Foundation
#if canImport(Photos)
import Photos
#endif

/// Protocol for resolving Photos library cloud identifiers, enabling dependency injection in tests.
protocol CloudIdentifierResolving: Sendable {
    /// Best-effort local → cloud string for persistence at attach time.
    func cloudIdentifierString(forLocalIdentifier localIdentifier: String) -> String?
    /// Cloud → local mapping for Device B after CloudKit imports a media pointer.
    func localIdentifier(forCloudIdentifierString raw: String) -> DiveMediaCloudResolveOutcome
}

/// PhotoKit **`PHCloudIdentifier`** encode / decode for **`DiveMediaPhoto.photosCloudIdentifier`**.
enum DiveMediaCloudIdentifierCodec: Sendable {
    #if canImport(Photos)
    nonisolated static func encode(_ identifier: PHCloudIdentifier) -> String {
        DiveMediaCloudIdentifierStorage.normalized(identifier.stringValue)
    }

    nonisolated static func decode(_ raw: String) -> PHCloudIdentifier? {
        let trimmed = DiveMediaCloudIdentifierStorage.normalized(raw)
        guard !trimmed.isEmpty else { return nil }
        return PHCloudIdentifier(stringValue: trimmed)
    }
    #endif
}

/// Production implementation of **`CloudIdentifierResolving`** using **`PHPhotoLibrary`**.
struct PhotoKitCloudIdentifierResolver: CloudIdentifierResolving {
    nonisolated static let shared = PhotoKitCloudIdentifierResolver()

    /// Best-effort local → cloud string for persistence at attach time.
    ///
    /// PhotoKit's mapping calls block until the library answers. With access still
    /// undetermined they wait on a system prompt that never appears in unit tests,
    /// so this returns nil unless Photos access is already granted.
    nonisolated func cloudIdentifierString(forLocalIdentifier localIdentifier: String) -> String? {
        #if canImport(Photos)
        let trimmed = DiveMediaCloudIdentifierStorage.normalized(localIdentifier)
        guard !trimmed.isEmpty, Self.hasReadablePhotoLibrary else { return nil }
        let map = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: [trimmed])
        guard let result = map[trimmed] else { return nil }
        switch result {
        case .success(let cloud):
            let encoded = DiveMediaCloudIdentifierCodec.encode(cloud)
            return encoded.isEmpty ? nil : encoded
        case .failure:
            return nil
        }
        #else
        return nil
        #endif
    }

    nonisolated func localIdentifier(forCloudIdentifierString raw: String) -> DiveMediaCloudResolveOutcome {
        #if canImport(Photos)
        guard let cloud = DiveMediaCloudIdentifierCodec.decode(raw) else {
            return DiveMediaCloudIdentifierStorage.isPresent(raw) ? .unavailable : .emptyInput
        }
        guard Self.hasReadablePhotoLibrary else { return .unavailable }
        let map = PHPhotoLibrary.shared().localIdentifierMappings(for: [cloud])
        guard let result = map[cloud] else { return .unavailable }
        switch result {
        case .success(let localID):
            let trimmed = DiveMediaCloudIdentifierStorage.normalized(localID)
            return trimmed.isEmpty ? .notFound : .resolved(localIdentifier: trimmed)
        case .failure(let error):
            return Self.outcome(forPhotoKitError: error)
        }
        #else
        return .unavailable
        #endif
    }

    #if canImport(Photos)
    /// `cloudIdentifierMappings` / `localIdentifierMappings` wait on the photo library.
    /// Skip them until the user has already granted access.
    nonisolated private static var hasReadablePhotoLibrary: Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited:
            return true
        case .notDetermined, .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    nonisolated static func outcome(forPhotoKitError error: Error) -> DiveMediaCloudResolveOutcome {
        let nsError = error as NSError
        if nsError.domain == PHPhotosErrorDomain {
            switch PHPhotosError.Code(rawValue: nsError.code) {
            case .identifierNotFound:
                return .notFound
            case .multipleIdentifiersFound:
                if let identifiers = nsError.userInfo[PHLocalIdentifiersErrorKey] as? [String] {
                    let trimmed = identifiers
                        .map(DiveMediaCloudIdentifierStorage.normalized)
                        .filter { !$0.isEmpty }
                    if trimmed.count == 1 {
                        return .resolved(localIdentifier: trimmed[0])
                    }
                    if !trimmed.isEmpty {
                        return .ambiguous(localIdentifiers: trimmed)
                    }
                }
                return .ambiguous(localIdentifiers: [])
            default:
                return .unavailable
            }
        }
        return .unavailable
    }
    #endif
}

/// Static façade preserving existing call sites; uses **`PhotoKitCloudIdentifierResolver`** by default.
enum DiveMediaCloudIdentifierResolver: Sendable {
    nonisolated static func cloudIdentifierString(forLocalIdentifier localIdentifier: String) -> String? {
        PhotoKitCloudIdentifierResolver.shared.cloudIdentifierString(forLocalIdentifier: localIdentifier)
    }

    nonisolated static func localIdentifier(forCloudIdentifierString raw: String) -> DiveMediaCloudResolveOutcome {
        PhotoKitCloudIdentifierResolver.shared.localIdentifier(forCloudIdentifierString: raw)
    }
}
