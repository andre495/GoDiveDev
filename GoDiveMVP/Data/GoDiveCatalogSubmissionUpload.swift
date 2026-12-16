import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage
import Foundation
import os

/// Writes one catalog submission: Storage object first, then a private Firestore document.
enum GoDiveCatalogSubmissionUpload {

    nonisolated private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "CatalogSubmission")
    private static let collectionName = "catalogSubmissions"

    enum Failure: Error, Equatable {
        case unavailable
        case notSignedIn
        case rejected
    }

    static var isSignedIn: Bool {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return false }
        return Auth.auth().currentUser != nil
    }

    static func allowsSubmit(isReady: Bool) -> Bool {
        isReady && isSignedIn
    }

    static func userMessage(for error: Error) -> String {
        if let failure = error as? Failure, failure == .notSignedIn {
            return "Sign in to submit this to GoDive. It is still saved on this iPhone."
        }
        return "GoDive could not receive this submission. It is still saved on this iPhone."
    }

    nonisolated static func deliver(_ message: GoDiveCatalogSubmission.Message) async throws {
        let id = UUID().uuidString.lowercased()
        guard let document = GoDiveCatalogSubmission.document(from: message, id: id) else {
            throw Failure.rejected
        }
        try await deliver(document, attachment: message.attachment)
    }

    nonisolated static func deliver(
        _ document: GoDiveCatalogSubmission.Document,
        attachment: GoDiveCatalogSubmission.Attachment?
    ) async throws {
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { throw Failure.unavailable }
        guard Auth.auth().currentUser != nil else { throw Failure.notSignedIn }
        if let attachment {
            guard let path = document.storagePath else { throw Failure.rejected }
            try await upload(attachment, path: path)
        }
        do {
            try await write(document)
        } catch {
            log.error("Catalog submission write failed: \(String(describing: error), privacy: .private)")
            throw Failure.rejected
        }
    }

    nonisolated private static func upload(
        _ attachment: GoDiveCatalogSubmission.Attachment,
        path: String
    ) async throws {
        guard GoDiveCatalogSubmission.isAllowedAttachment(attachment) else { throw Failure.rejected }
        let ref = Storage.storage().reference().child(path)
        let metadata = StorageMetadata()
        metadata.contentType = attachment.mimeType
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                ref.putData(attachment.data, metadata: metadata) { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
        } catch {
            log.error("Catalog submission upload failed: \(String(describing: error), privacy: .private)")
            throw Failure.rejected
        }
    }

    nonisolated private static func write(_ document: GoDiveCatalogSubmission.Document) async throws {
        var fields: [String: Any] = [
            "kind": document.kind,
            "subject": document.subject,
            "body": document.body,
            "createdAt": FieldValue.serverTimestamp(),
        ]
        if let appReference = document.appReference {
            fields["appReference"] = appReference
        }
        if let storagePath = document.storagePath,
           let contentType = document.contentType,
           let byteCount = document.byteCount,
           let filename = document.filename {
            fields["storagePath"] = storagePath
            fields["contentType"] = contentType
            fields["byteCount"] = byteCount
            fields["filename"] = filename
        }
        guard Set(fields.keys) == document.persistedKeys else { throw Failure.rejected }
        try await Firestore.firestore()
            .collection(collectionName)
            .document(document.id)
            .setData(fields)
    }
}
