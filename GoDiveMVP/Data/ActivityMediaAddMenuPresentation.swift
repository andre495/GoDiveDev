import Foundation
import UniformTypeIdentifiers

/// Copy and decisions for the activity Media **Add** menu (camera, Photos, time-window scan).
enum ActivityMediaAddMenuPresentation: Sendable {
    static let menuTitle = "Add Media"
    static let openCameraTitle = "Open Camera"
    static let selectPhotosTitle = "Select Photos"
    static let autoScanTitle = "Auto Scan for media"
    static let optionTitles = [openCameraTitle, selectPhotosTitle, autoScanTitle]

    static let accessibilityLabel = "Add photos or videos"
    static let accessibilityHint = "Shows camera, Photos, and auto scan"
    static let addButtonIdentifier = "DiveOverview.MediaAdd"
    static let openCameraIdentifier = "DiveOverview.MediaAdd.OpenCamera"
    static let selectPhotosIdentifier = "DiveOverview.MediaAdd.SelectPhotos"
    static let autoScanIdentifier = "DiveOverview.MediaAdd.AutoScan"

    static let cameraUnavailableTitle = "Camera unavailable"
    static let cameraUnavailableMessage = "This device doesn't have a camera GoDive can open."
    static let scanningStage = "Scanning Photos…"
    static let savingCaptureStage = "Saving capture…"
    static let scanCompleteStage = "Complete"
    static let noNewMediaStage = "No new photos or videos in this activity's time"
    /// Indeterminate scan. A positive total would draw a fake "0 of 1" count before any items are known.
    static let scanningProgressTotal = -1
    static let photosAccessFailureMessage = "GoDive needs Photos access to add media."
    static let cameraSaveFailureMessage = "Could not save the capture. Try again."
    static let missingOwnerFailureMessage = "Could not add media to this activity."

    static let noNewMediaVisibleDuration: Duration = .milliseconds(1200)
    static let addedMediaVisibleDuration: Duration = .milliseconds(450)
    /// Long enough to read "13 items added" after a scan. Camera saves keep the shorter duration.
    static let autoScanAddedVisibleDuration: Duration = .milliseconds(1500)

    /// Photos picker / camera UTI → capture kind. Unknown types are ignored.
    static func captureKind(forMediaTypeIdentifier identifier: String?) -> ActivityCameraCapture.Kind? {
        switch identifier {
        case UTType.image.identifier:
            return .photo
        case UTType.movie.identifier, UTType.video.identifier:
            return .video
        default:
            return nil
        }
    }

    /// "13 items added" / "1 item added". Counts newly linked library items, not ones already on the activity.
    static func addedItemsMessage(count: Int) -> String {
        let count = max(0, count)
        let noun = count == 1 ? "item" : "items"
        return "\(count) \(noun) added."
    }

    /// Shown while Photos is being searched. No item fraction — the match count is not known yet.
    static var scanningOverlayState: DiveMediaImportOverlayState {
        .importing(completed: 0, total: scanningProgressTotal, stage: scanningStage)
    }

    /// Overlay after a time-window rescan. A count of zero is a notice (no progress fraction).
    /// The scan only inserts new library links; it does not remove media already on the activity.
    static func overlayState(forAutoScan outcome: DiveLibraryMediaAutoAttach.Outcome) -> DiveMediaImportOverlayState {
        if outcome.authorizationDenied {
            return .failed(photosAccessFailureMessage)
        }
        if outcome.attachedCount == 0 {
            return .importing(completed: 0, total: 0, stage: noNewMediaStage)
        }
        return .importing(
            completed: outcome.attachedCount,
            total: 0,
            stage: addedItemsMessage(count: outcome.attachedCount)
        )
    }

    static func autoScanResultVisibleDuration(attachedCount: Int) -> Duration {
        attachedCount == 0 ? noNewMediaVisibleDuration : autoScanAddedVisibleDuration
    }

    /// Failed scans stay up until the user dismisses them. Notices and completions hide on their own.
    static func autoScanOverlayDismissesAutomatically(_ state: DiveMediaImportOverlayState) -> Bool {
        if case .importing = state { return true }
        return false
    }

    static func message(for failure: ActivityCapturedMediaLibrarySave.Failure) -> String {
        switch failure {
        case .notAuthorized:
            photosAccessFailureMessage
        case .saveFailed:
            cameraSaveFailureMessage
        }
    }
}

/// One still or video captured by the system camera, already copied to a temp file.
struct ActivityCameraCapture: Sendable, Equatable {
    enum Kind: String, Sendable, Equatable {
        case photo
        case video

        var diveMediaKind: DiveMediaKind {
            switch self {
            case .photo: .image
            case .video: .video
            }
        }

        var resourceIsVideo: Bool { self == .video }
    }

    var kind: Kind
    var fileURL: URL
    var capturedAt: Date
}
