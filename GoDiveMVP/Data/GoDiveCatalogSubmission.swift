import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Opt-in catalog review written to a private Firestore document.
///
/// The phone uploads an optional photo or video to Storage, then writes the
/// catalog fields and that storage path. A Cloud Function files a GitHub review issue.
/// The document has no account id.
nonisolated enum GoDiveCatalogSubmission: Sendable {

    nonisolated static let reviewInbox = "andre@godiveios.com"
    nonisolated static let maxAttachmentBytes = 8 * 1024 * 1024
    nonisolated static let maxBodyCharacters = 8_000
    nonisolated static let maxSubjectCharacters = 120

    nonisolated static let marineLifeToggleIdentifier = "CatalogSubmission.MarineLife.Toggle"
    nonisolated static let diveSiteToggleIdentifier = "CatalogSubmission.DiveSite.Toggle"

    nonisolated enum Kind: String, Equatable, Sendable {
        case marineLife
        case diveSite
    }

    nonisolated enum AttachmentKind: Equatable, Sendable {
        case image
        case video
    }

    nonisolated struct Attachment: Equatable, Sendable {
        var filename: String
        var mimeType: String
        var data: Data
        var kind: AttachmentKind
    }

    nonisolated struct Message: Equatable, Sendable {
        var recipient: String
        var kind: Kind
        var subject: String
        var body: String
        var attachment: Attachment?
        var appReference: String?
    }

    /// Firestore fields for one submission. `createdAt` is added as a server timestamp at upload.
    nonisolated struct Document: Equatable, Sendable {
        var id: String
        var kind: String
        var subject: String
        var body: String
        var appReference: String?
        var storagePath: String?
        var contentType: String?
        var byteCount: Int?
        var filename: String?

        var persistedKeys: Set<String> {
            var keys: Set<String> = ["kind", "subject", "body", "createdAt"]
            if appReference != nil { keys.insert("appReference") }
            if storagePath != nil {
                keys.formUnion(["storagePath", "contentType", "byteCount", "filename"])
            }
            return keys
        }
    }

    nonisolated enum AttachmentError: Error, Equatable {
        case tooLarge
        case unreadable
    }

    nonisolated static var attachmentMegabyteLimit: Int {
        maxAttachmentBytes / (1024 * 1024)
    }

    nonisolated static var attachmentTooLargeMessage: String {
        "That file is over \(attachmentMegabyteLimit) MB, so it cannot be sent. Try a smaller photo or a shorter video."
    }

    nonisolated static let unreadableAttachmentMessage = "That photo or video could not be attached."

    nonisolated static func fits(byteCount: Int) -> Bool {
        byteCount > 0 && byteCount <= maxAttachmentBytes
    }

    nonisolated static func footnote(
        kind: Kind,
        isOn: Bool,
        isReady: Bool,
        canReachGoDive: Bool
    ) -> String {
        if isOn && !isReady {
            switch kind {
            case .marineLife:
                return "Add a description to submit. Turn this off to save only on this iPhone."
            case .diveSite:
                return "Add a location on the map to submit. Turn this off to save only on this iPhone."
            }
        }
        if isOn && isReady && !canReachGoDive {
            return "Sign in to submit this to GoDive. Turn this off to save only on this iPhone."
        }
        if isOn && isReady {
            return "Optional photo or short video, under \(attachmentMegabyteLimit) MB. GoDive receives it for catalog review. Your account is not included."
        }
        return "Sends this to GoDive for catalog review. Your account is not included."
    }

    /// User-owned sites copied from the catalog or OpenDiveMap are already in the catalog.
    nonisolated static func offersSubmission(
        catalogDiveSiteID: UUID?,
        openDiveMapReferenceID: String?
    ) -> Bool {
        guard catalogDiveSiteID == nil else { return false }
        let reference = openDiveMapReferenceID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return reference.isEmpty
    }

    nonisolated static func offersSubmission(siteTags: [String]) -> Bool {
        DiveSiteCatalogMatcher.isUserEditableCatalogSite(siteTags: siteTags)
    }

    nonisolated static func canSubmitMarineLife(
        form: FieldGuideMarineLifeAddPresentation.FormValues
    ) -> Bool {
        marineLifeMessage(form: form, attachment: nil, reference: nil) != nil
    }

    nonisolated static func canSubmitDiveSite(draft: DiveSiteFormDraft) -> Bool {
        diveSiteMessage(draft: draft, attachment: nil, reference: nil) != nil
    }

    nonisolated static func marineLifeMessage(
        form: FieldGuideMarineLifeAddPresentation.FormValues,
        attachment: Attachment?,
        reference: String?
    ) -> Message? {
        guard FieldGuideMarineLifeAddPresentation.canSave(form) else { return nil }
        let commonName = cappedSingleLine(
            MarineLifeCommonNameFormatting.normalized(
                FieldGuideMarineLifeAddPresentation.trimmedCommonName(form.commonName)
            ),
            maxLength: GoDiveInputSanitization.maxSiteNameLength
        )
        guard let commonName else { return nil }
        guard let description = GoDiveInputSanitization.sanitizedNotes(form.aboutText) else { return nil }
        guard let allowedAttachment = validated(attachment) else { return nil }

        var lines = [
            "GoDive catalog submission",
            "Kind: Marine life",
            "",
            "Common name: \(commonName)",
            "Description:",
            description,
        ]

        if let scientific = cappedSingleLine(form.scientificName) {
            lines.append("Scientific name: \(scientific)")
        }
        if let category = FieldGuideTaxonomy.category(id: form.categoryID) {
            lines.append("Category: \(category.title)")
            let subcategoryID = FieldGuideMarineLifeAddPresentation.normalizedSubcategoryID(
                categoryID: form.categoryID,
                subcategoryID: form.subcategoryID
            )
            if let subcategory = category.subcategories.first(where: { $0.id == subcategoryID }) {
                lines.append("Group: \(subcategory.title)")
            }
        }
        if let family = cappedSingleLine(form.familyName) {
            lines.append("Family: \(family)")
        }

        let appReference = sanitizedReference(reference)
        lines.append("")
        lines.append(contentsOf: mediaLines(attachment: allowedAttachment))
        if let appReference {
            lines.append("")
            lines.append("App reference: \(appReference)")
        }
        lines.append("")
        lines.append("Sent from the GoDive app for catalog review. No account is included.")

        return Message(
            recipient: reviewInbox,
            kind: .marineLife,
            subject: subject(name: commonName),
            body: lines.joined(separator: "\n"),
            attachment: allowedAttachment,
            appReference: appReference
        )
    }

    nonisolated static func diveSiteMessage(
        draft: DiveSiteFormDraft,
        attachment: Attachment?,
        reference: String?
    ) -> Message? {
        guard DiveSiteFormValidation.canSave(draft: draft) else { return nil }
        guard let siteName = DiveSiteFormValidation.sanitizedSiteName(draft.siteName) else { return nil }
        guard let coordinate = DiveSiteFormValidation.parsedCoordinate(
            latitudeText: draft.latitudeText,
            longitudeText: draft.longitudeText
        ) else { return nil }
        guard let allowedAttachment = validated(attachment) else { return nil }

        var lines = [
            "GoDive catalog submission",
            "Kind: Dive site",
            "",
            "Name: \(siteName)",
            "Latitude: \(coordinateText(coordinate.latitude))",
            "Longitude: \(coordinateText(coordinate.longitude))",
        ]

        let country = DiveSiteCountryPresentation.canonicalDisplayName(
            for: DiveSiteFormValidation.sanitizedPlaceField(draft.country)
        )
        if let countryLine = cappedSingleLine(country, maxLength: GoDiveInputSanitization.maxPlaceFieldLength) {
            lines.append("Country: \(countryLine)")
        }
        if let region = placeLine(draft.region) {
            lines.append("Region: \(region)")
        }
        if let bodyOfWater = placeLine(draft.bodyOfWater) {
            lines.append("Body of water: \(bodyOfWater)")
        }
        lines.append("Water type: \(draft.waterType.displayTitle)")
        if let entry = placeLine(draft.entry) {
            lines.append("Entry: \(entry)")
        }
        if let environment = placeLine(draft.environment) {
            lines.append("Environment: \(environment)")
        }
        if case .value(let meters) = DiveSiteFormValidation.parsedOptionalMaxDepthMeters(draft.maxDepthMetersText) {
            lines.append("Max depth (m): \(meters)")
        }

        let appReference = sanitizedReference(reference)
        lines.append("")
        lines.append(contentsOf: mediaLines(attachment: allowedAttachment))
        if let appReference {
            lines.append("")
            lines.append("App reference: \(appReference)")
        }
        lines.append("")
        lines.append("Sent from the GoDive app for catalog review. No account is included.")

        return Message(
            recipient: reviewInbox,
            kind: .diveSite,
            subject: subject(name: siteName),
            body: lines.joined(separator: "\n"),
            attachment: allowedAttachment,
            appReference: appReference
        )
    }

    nonisolated static func imageAttachment(data: Data) throws -> Attachment {
        guard fits(byteCount: data.count) else { throw AttachmentError.tooLarge }
        guard let sniffed = sniffedImage(data) else { throw AttachmentError.unreadable }
        return Attachment(
            filename: sniffed.filename,
            mimeType: sniffed.mimeType,
            data: data,
            kind: .image
        )
    }

    nonisolated static func videoAttachment(data: Data, fileExtension: String) throws -> Attachment {
        guard fits(byteCount: data.count) else { throw AttachmentError.tooLarge }
        switch fileExtension.lowercased() {
        case "mp4", "m4v", "":
            return Attachment(
                filename: "catalog-video.mp4",
                mimeType: "video/mp4",
                data: data,
                kind: .video
            )
        case "mov", "qt":
            return Attachment(
                filename: "catalog-video.mov",
                mimeType: "video/quicktime",
                data: data,
                kind: .video
            )
        default:
            throw AttachmentError.unreadable
        }
    }

    nonisolated static func isAllowedAttachment(_ attachment: Attachment) -> Bool {
        guard fits(byteCount: attachment.data.count) else { return false }
        switch (attachment.kind, attachment.mimeType, attachment.filename) {
        case (.image, "image/jpeg", "catalog-photo.jpg"),
             (.image, "image/png", "catalog-photo.png"),
             (.image, "image/heic", "catalog-photo.heic"),
             (.video, "video/mp4", "catalog-video.mp4"),
             (.video, "video/quicktime", "catalog-video.mov"):
            return true
        default:
            return false
        }
    }

    nonisolated static func isSubmissionID(_ id: String) -> Bool {
        guard id == id.lowercased(), let uuid = UUID(uuidString: id) else { return false }
        return uuid.uuidString.lowercased() == id
    }

    nonisolated static func storageObjectPath(submissionID: String, filename: String) -> String? {
        guard isSubmissionID(submissionID) else { return nil }
        switch filename {
        case "catalog-photo.jpg", "catalog-photo.png", "catalog-photo.heic",
             "catalog-video.mp4", "catalog-video.mov":
            return "catalogSubmissions/\(submissionID)/\(filename)"
        default:
            return nil
        }
    }

    /// `nil` when the id, subject, body, or attachment cannot be stored under the catalog-submission rules.
    nonisolated static func document(from message: Message, id: String) -> Document? {
        guard message.recipient == reviewInbox else { return nil }
        guard isSubmissionID(id) else { return nil }
        guard isSingleLine(message.subject), message.subject.count <= maxSubjectCharacters else { return nil }
        guard !message.body.isEmpty, message.body.count <= maxBodyCharacters else { return nil }
        if let appReference = message.appReference, sanitizedReference(appReference) != appReference {
            return nil
        }

        var storagePath: String?
        var contentType: String?
        var byteCount: Int?
        var filename: String?
        if let attachment = message.attachment {
            guard isAllowedAttachment(attachment) else { return nil }
            guard let path = storageObjectPath(submissionID: id, filename: attachment.filename) else { return nil }
            storagePath = path
            contentType = attachment.mimeType
            byteCount = attachment.data.count
            filename = attachment.filename
        }

        return Document(
            id: id,
            kind: message.kind.rawValue,
            subject: message.subject,
            body: message.body,
            appReference: message.appReference,
            storagePath: storagePath,
            contentType: contentType,
            byteCount: byteCount,
            filename: filename
        )
    }
}

nonisolated struct CatalogSubmissionPickedFile: Transferable, Sendable {
    let attachment: GoDiveCatalogSubmission.Attachment

    nonisolated static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            CatalogSubmissionPickedFile(
                attachment: try GoDiveCatalogSubmission.imageAttachment(data: data)
            )
        }
        FileRepresentation(importedContentType: .movie) { received in
            let size = try received.file.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, GoDiveCatalogSubmission.fits(byteCount: size) else {
                throw GoDiveCatalogSubmission.AttachmentError.tooLarge
            }
            let data = try Data(contentsOf: received.file, options: [.mappedIfSafe])
            return CatalogSubmissionPickedFile(
                attachment: try GoDiveCatalogSubmission.videoAttachment(
                    data: data,
                    fileExtension: received.file.pathExtension
                )
            )
        }
    }
}

private extension GoDiveCatalogSubmission {

    nonisolated static func isSingleLine(_ text: String) -> Bool {
        !text.isEmpty && !text.contains { $0.isNewline }
    }

    /// Outer `nil` rejects the message. Inner `nil` means no attachment.
    nonisolated static func validated(_ attachment: Attachment?) -> Attachment?? {
        guard let attachment else {
            return Optional(Optional<Attachment>.none)
        }
        if isAllowedAttachment(attachment) {
            return Optional(Optional(attachment))
        }
        return nil
    }

    nonisolated static func subject(name: String) -> String {
        let cleaned = GoDiveInputSanitization.trimmedAndCapped(name, maxLength: 80)
        return "GoDive catalog submission: \(cleaned)"
    }

    nonisolated static func cappedSingleLine(_ raw: String, maxLength: Int = GoDiveInputSanitization.maxUserLogShortTextLength) -> String? {
        GoDiveInputSanitization.sanitizedOptionalText(raw, maxLength: maxLength)
    }

    nonisolated static func placeLine(_ raw: String) -> String? {
        cappedSingleLine(
            DiveSiteFormValidation.sanitizedPlaceField(raw),
            maxLength: GoDiveInputSanitization.maxPlaceFieldLength
        )
    }

    nonisolated static func coordinateText(_ value: Double) -> String {
        String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    nonisolated static func mediaLines(attachment: Attachment?) -> [String] {
        switch attachment?.kind {
        case .image:
            let filename = attachment?.filename ?? "catalog-photo.jpg"
            return ["Image: attached (\(filename))", "Video: not included"]
        case .video:
            let filename = attachment?.filename ?? "catalog-video.mp4"
            return ["Image: not included", "Video: attached (\(filename))"]
        case nil:
            return ["Image: not included", "Video: not included"]
        }
    }

    nonisolated static func sanitizedReference(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty, cleaned.count <= 80 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard cleaned.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return cleaned
    }

    nonisolated static func sniffedImage(_ data: Data) -> (mimeType: String, filename: String)? {
        if data.starts(with: [0xFF, 0xD8]) {
            return ("image/jpeg", "catalog-photo.jpg")
        }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return ("image/png", "catalog-photo.png")
        }
        if isHEIC(data) {
            return ("image/heic", "catalog-photo.heic")
        }
        return nil
    }

    nonisolated static func isHEIC(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        guard data.subdata(in: 4..<8) == Data("ftyp".utf8) else { return false }
        let brand = String(data: data.subdata(in: 8..<12), encoding: .ascii) ?? ""
        return ["heic", "heix", "hevc", "heif", "mif1", "msf1"].contains(brand)
    }
}
