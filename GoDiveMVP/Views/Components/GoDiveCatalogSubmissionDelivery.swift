import SwiftUI

/// Sends a catalog submission after the local row is saved, without opening Mail.
@MainActor
enum GoDiveCatalogSubmissionDelivery {

    static func deliverAfterSave(
        _ message: GoDiveCatalogSubmission.Message?,
        onSuccess: @escaping () -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        guard let message else {
            onSuccess()
            return
        }
        Task {
            do {
                try await GoDiveCatalogSubmissionUpload.deliver(message)
                onSuccess()
            } catch {
                onFailure(GoDiveCatalogSubmissionUpload.userMessage(for: error))
            }
        }
    }
}
