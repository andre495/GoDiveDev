import Foundation

/// Runs camera-save and time-window rescan, then reports overlay states for the activity Media tab.
enum ActivityMediaManualAddCoordinator: Sendable {

    /// Re-checks Photos for items inside the activity window and adds new links.
    /// Existing media on the activity is left in place (the attach path only inserts).
    @MainActor
    static func runAutoScan(
        apply: @escaping (DiveMediaImportOverlayState) -> Void,
        scan: () async -> DiveLibraryMediaAutoAttach.Outcome
    ) async {
        apply(
            .importing(
                completed: 0,
                total: 1,
                stage: ActivityMediaAddMenuPresentation.scanningStage
            )
        )
        await Task.yield()
        let outcome = await scan()
        let next = ActivityMediaAddMenuPresentation.overlayState(forAutoScan: outcome)
        apply(next)
        guard ActivityMediaAddMenuPresentation.autoScanOverlayDismissesAutomatically(next) else { return }
        try? await Task.sleep(
            for: ActivityMediaAddMenuPresentation.autoScanResultVisibleDuration(
                attachedCount: outcome.attachedCount
            )
        )
        apply(.hidden)
    }

    /// Saves a camera capture into Photos, then links that asset. Returns the new media id.
    @MainActor
    static func runCameraAttach(
        capture: ActivityCameraCapture,
        apply: @escaping (DiveMediaImportOverlayState) -> Void,
        addReference: (ActivityCapturedMediaLibrarySave.SavedReference) throws -> UUID
    ) async -> UUID? {
        apply(
            .importing(
                completed: 0,
                total: 1,
                stage: ActivityMediaAddMenuPresentation.savingCaptureStage
            )
        )
        await Task.yield()
        switch await ActivityCapturedMediaLibrarySave.save(capture) {
        case .failure(let failure):
            apply(.failed(ActivityMediaAddMenuPresentation.message(for: failure)))
            return nil
        case .success(let saved):
            do {
                let mediaID = try addReference(saved)
                apply(
                    .importing(
                        completed: 1,
                        total: 1,
                        stage: ActivityMediaAddMenuPresentation.scanCompleteStage
                    )
                )
                try? await Task.sleep(for: ActivityMediaAddMenuPresentation.addedMediaVisibleDuration)
                apply(.hidden)
                return mediaID
            } catch {
                apply(.failed(ActivityMediaAddMenuPresentation.cameraSaveFailureMessage))
                return nil
            }
        }
    }
}
