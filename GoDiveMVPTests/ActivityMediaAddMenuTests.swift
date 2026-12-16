import Foundation
import Testing
import UniformTypeIdentifiers
@testable import GoDiveMVP

@Suite
struct ActivityMediaAddMenuTests {

    @Test
    func menuListsCameraPhotosAndAutoScanInOrder() {
        #expect(
            ActivityMediaAddMenuPresentation.optionTitles == [
                "Open Camera",
                "Select Photos",
                "Auto Scan for media",
            ]
        )
    }

    @Test
    func captureKindMapsImageAndMovieTypes() {
        #expect(
            ActivityMediaAddMenuPresentation.captureKind(
                forMediaTypeIdentifier: UTType.image.identifier
            ) == .photo
        )
        #expect(
            ActivityMediaAddMenuPresentation.captureKind(
                forMediaTypeIdentifier: UTType.movie.identifier
            ) == .video
        )
        #expect(
            ActivityMediaAddMenuPresentation.captureKind(
                forMediaTypeIdentifier: UTType.video.identifier
            ) == .video
        )
        #expect(
            ActivityMediaAddMenuPresentation.captureKind(forMediaTypeIdentifier: UTType.pdf.identifier) == nil
        )
        #expect(ActivityMediaAddMenuPresentation.captureKind(forMediaTypeIdentifier: nil) == nil)
        #expect(ActivityCameraCapture.Kind.photo.diveMediaKind == .image)
        #expect(ActivityCameraCapture.Kind.video.diveMediaKind == .video)
    }

    @Test
    func autoScanNoticeDoesNotClaimItemsWereAdded() {
        let denied = ActivityMediaAddMenuPresentation.overlayState(
            forAutoScan: DiveLibraryMediaAutoAttach.Outcome(
                attachedCount: 0,
                skippedAlreadyLinked: 0,
                skippedNoCaptureDate: 0,
                authorizationDenied: true
            )
        )
        #expect(denied == .failed(ActivityMediaAddMenuPresentation.photosAccessFailureMessage))
        #expect(!ActivityMediaAddMenuPresentation.autoScanOverlayDismissesAutomatically(denied))

        let none = ActivityMediaAddMenuPresentation.overlayState(
            forAutoScan: DiveLibraryMediaAutoAttach.Outcome(
                attachedCount: 0,
                skippedAlreadyLinked: 2,
                skippedNoCaptureDate: 0,
                authorizationDenied: false
            )
        )
        #expect(
            none == .importing(
                completed: 0,
                total: 0,
                stage: ActivityMediaAddMenuPresentation.noNewMediaStage
            )
        )
        #expect(ActivityMediaAddMenuPresentation.autoScanOverlayDismissesAutomatically(none))
        #expect(!DiveMediaImportProgressPresentation.showsDeterminateProgress(total: 0))

        let added = ActivityMediaAddMenuPresentation.overlayState(
            forAutoScan: DiveLibraryMediaAutoAttach.Outcome(
                attachedCount: 13,
                skippedAlreadyLinked: 1,
                skippedNoCaptureDate: 0,
                authorizationDenied: false
            )
        )
        #expect(
            added == .importing(
                completed: 13,
                total: 0,
                stage: "13 items added."
            )
        )
        #expect(
            ActivityMediaAddMenuPresentation.addedItemsMessage(count: 1) == "1 item added."
        )
        #expect(!DiveMediaImportProgressPresentation.showsDeterminateProgress(total: 0))
        #expect(
            DiveMediaImportProgressPresentation.noticeIsPrimaryMessage(completed: 13, total: 0)
        )
        #expect(DiveMediaImportProgressPresentation.overlayTitle(total: 0) == "Media scan")

        let scanning = ActivityMediaAddMenuPresentation.scanningOverlayState
        #expect(
            scanning == .importing(
                completed: 0,
                total: ActivityMediaAddMenuPresentation.scanningProgressTotal,
                stage: ActivityMediaAddMenuPresentation.scanningStage
            )
        )
        #expect(
            DiveMediaImportProgressPresentation.showsIndeterminateProgress(
                total: ActivityMediaAddMenuPresentation.scanningProgressTotal
            )
        )
        #expect(
            !DiveMediaImportProgressPresentation.showsDeterminateProgress(
                total: ActivityMediaAddMenuPresentation.scanningProgressTotal
            )
        )
        #expect(DiveMediaImportProgressPresentation.showsDeterminateProgress(total: 3))
        #expect(DiveMediaImportProgressPresentation.overlayTitle(total: 3) == "Adding media")
    }

    @Test
    func cameraSaveFailureMessagesStayGeneric() {
        #expect(
            ActivityMediaAddMenuPresentation.message(for: .notAuthorized)
                == ActivityMediaAddMenuPresentation.photosAccessFailureMessage
        )
        #expect(
            ActivityMediaAddMenuPresentation.message(for: .saveFailed)
                == ActivityMediaAddMenuPresentation.cameraSaveFailureMessage
        )
    }
}
