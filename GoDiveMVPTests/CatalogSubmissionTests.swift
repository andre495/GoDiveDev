//
//  CatalogSubmissionTests.swift
//  GoDiveMVPTests
//

import Foundation
import SwiftData
import Testing
@testable import GoDiveMVP

struct CatalogSubmissionTests {

    @Test func marineLife_requiresCommonNameAndDescription() {
        var form = marineForm()
        #expect(GoDiveCatalogSubmission.canSubmitMarineLife(form: form))

        form.aboutText = "   \n"
        #expect(!GoDiveCatalogSubmission.canSubmitMarineLife(form: form))

        form.aboutText = "A blue reef fish."
        form.commonName = "   "
        #expect(!GoDiveCatalogSubmission.canSubmitMarineLife(form: form))
    }

    @Test func marineLifeMessage_includesCatalogFieldsAndOmitsAccount() throws {
        let form = marineForm(name: "  blue tang  ")
        let message = try #require(
            GoDiveCatalogSubmission.marineLifeMessage(
                form: form,
                attachment: nil,
                reference: "user-marine-life-abc"
            )
        )

        #expect(message.recipient == GoDiveCatalogSubmission.reviewInbox)
        #expect(message.subject == "GoDive catalog submission: Blue Tang")
        #expect(message.attachment == nil)
        #expect(message.body.contains("Kind: Marine life"))
        #expect(message.body.contains("Common name: Blue Tang"))
        #expect(message.body.contains("Description:\nA blue reef fish."))
        #expect(message.body.contains("Scientific name: Acanthurus coeruleus"))
        #expect(message.body.contains("Category: Fishes"))
        #expect(message.body.contains("Group: Surgeonfishes"))
        #expect(message.body.contains("Family: Acanthuridae"))
        #expect(message.body.contains("Image: not included"))
        #expect(message.body.contains("Video: not included"))
        #expect(message.body.contains("App reference: user-marine-life-abc"))
        #expect(!message.body.contains(GoDiveCatalogSubmission.reviewInbox))
        #expect(!message.body.contains("ownerProfile"))
        #expect(!message.body.contains("\nBcc"))
    }

    @Test func marineLifeMessage_stripsControlCharactersAndRejectsUnsafeReference() throws {
        var form = marineForm(about: "Line1\u{0001}Line2")
        form.commonName = "blue\ntang"
        let message = try #require(
            GoDiveCatalogSubmission.marineLifeMessage(
                form: form,
                attachment: nil,
                reference: "user-marine-life-abc\nBcc: x"
            )
        )
        #expect(message.subject == "GoDive catalog submission: Blue Tang")
        #expect(!message.subject.contains("\n"))
        #expect(message.body.contains("Line1Line2"))
        #expect(!message.body.contains("\u{0001}"))
        #expect(!message.body.contains("App reference:"))
        #expect(!message.body.contains("Bcc"))
    }

    @Test func marineLifeMessage_rejectsDisallowedAttachmentAndDescribesAllowedPhoto() throws {
        let form = marineForm(family: "")
        let bad = GoDiveCatalogSubmission.Attachment(
            filename: "notes.txt",
            mimeType: "text/plain",
            data: Data([0xFF, 0xD8]),
            kind: .image
        )
        #expect(
            GoDiveCatalogSubmission.marineLifeMessage(
                form: form,
                attachment: bad,
                reference: nil
            ) == nil
        )

        let photo = try GoDiveCatalogSubmission.imageAttachment(data: Data([0xFF, 0xD8, 0xFF]))
        let message = try #require(
            GoDiveCatalogSubmission.marineLifeMessage(
                form: form,
                attachment: photo,
                reference: nil
            )
        )
        #expect(message.body.contains("Image: attached (catalog-photo.jpg)"))
        #expect(message.body.contains("Video: not included"))
        #expect(!message.body.contains("Family:"))
        #expect(message.attachment == photo)
        let submissionID = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let document = try #require(GoDiveCatalogSubmission.document(from: message, id: submissionID))
        #expect(document.storagePath == "catalogSubmissions/\(submissionID)/catalog-photo.jpg")
        #expect(document.contentType == "image/jpeg")
        #expect(document.byteCount == photo.data.count)
        #expect(document.persistedKeys.isDisjoint(with: ["uid", "userId", "email", "ownerProfileID"]))
        #expect(!message.body.contains("was not attached"))
    }

    @Test func diveSite_requiresNameAndCoordinate() {
        var draft = siteDraft()
        #expect(GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft))

        draft.latitudeText = ""
        #expect(!GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft))

        draft = siteDraft()
        draft.latitudeText = "0"
        draft.longitudeText = "0"
        #expect(!GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft))

        draft = siteDraft()
        draft.maxDepthMetersText = "nope"
        #expect(!GoDiveCatalogSubmission.canSubmitDiveSite(draft: draft))
    }

    @Test func diveSiteMessage_includesLocationAndOptionalPlaceFields() throws {
        var draft = siteDraft()
        draft.entry = "boat"
        draft.maxDepthMetersText = "18"
        let message = try #require(
            GoDiveCatalogSubmission.diveSiteMessage(
                draft: draft,
                attachment: nil,
                reference: "550E8400-E29B-41D4-A716-446655440000"
            )
        )

        #expect(message.recipient == GoDiveCatalogSubmission.reviewInbox)
        #expect(message.subject == "GoDive catalog submission: Alice Reef")
        #expect(message.body.contains("Kind: Dive site"))
        #expect(message.body.contains("Name: Alice Reef"))
        #expect(message.body.contains("Latitude: 12.50000"))
        #expect(message.body.contains("Longitude: -61.25000"))
        #expect(message.body.contains("Country: Caribbean Netherlands"))
        #expect(message.body.contains("Body of water: Caribbean Sea"))
        #expect(message.body.contains("Water type: Salt water"))
        #expect(message.body.contains("Entry: boat"))
        #expect(message.body.contains("Max depth (m): 18"))
        #expect(!message.body.contains("Region:"))
        #expect(!message.body.contains("Environment:"))
        #expect(message.body.contains("App reference: 550e8400-e29b-41d4-a716-446655440000"))
        #expect(!message.body.contains(GoDiveCatalogSubmission.reviewInbox))
        #expect(!message.body.contains("ownerProfile"))
    }

    @Test func diveSiteSubmission_isOfferedOnlyForNewSites() {
        #expect(
            GoDiveCatalogSubmission.offersSubmission(
                catalogDiveSiteID: nil,
                openDiveMapReferenceID: nil
            )
        )
        #expect(
            !GoDiveCatalogSubmission.offersSubmission(
                catalogDiveSiteID: UUID(),
                openDiveMapReferenceID: nil
            )
        )
        #expect(
            !GoDiveCatalogSubmission.offersSubmission(
                catalogDiveSiteID: nil,
                openDiveMapReferenceID: "odm-1"
            )
        )
        #expect(GoDiveCatalogSubmission.offersSubmission(siteTags: ["shore"]))
        #expect(
            !GoDiveCatalogSubmission.offersSubmission(
                siteTags: [DiveSiteCatalogMatcher.openDiveMapSiteTag(referenceID: "odm-1")]
            )
        )
    }

    @Test func attachmentSniffing_acceptsPhotoAndVideoWithinLimit() throws {
        #expect(GoDiveCatalogSubmission.fits(byteCount: GoDiveCatalogSubmission.maxAttachmentBytes))
        #expect(!GoDiveCatalogSubmission.fits(byteCount: 0))
        #expect(!GoDiveCatalogSubmission.fits(byteCount: GoDiveCatalogSubmission.maxAttachmentBytes + 1))

        let jpeg = try GoDiveCatalogSubmission.imageAttachment(data: Data([0xFF, 0xD8, 0xFF]))
        #expect(jpeg.mimeType == "image/jpeg")
        #expect(jpeg.filename == "catalog-photo.jpg")

        let png = try GoDiveCatalogSubmission.imageAttachment(
            data: Data([0x89, 0x50, 0x4E, 0x47, 0x0D])
        )
        #expect(png.mimeType == "image/png")

        var heic = Data(count: 12)
        heic.replaceSubrange(4..<8, with: Data("ftyp".utf8))
        heic.replaceSubrange(8..<12, with: Data("heic".utf8))
        let heicAttachment = try GoDiveCatalogSubmission.imageAttachment(data: heic)
        #expect(heicAttachment.mimeType == "image/heic")
        #expect(heicAttachment.filename == "catalog-photo.heic")

        #expect(throws: GoDiveCatalogSubmission.AttachmentError.unreadable) {
            try GoDiveCatalogSubmission.imageAttachment(data: Data([0x00, 0x01]))
        }

        let video = try GoDiveCatalogSubmission.videoAttachment(data: Data([0x01, 0x02]), fileExtension: "MP4")
        #expect(video.mimeType == "video/mp4")
        #expect(video.filename == "catalog-video.mp4")
        #expect(throws: GoDiveCatalogSubmission.AttachmentError.unreadable) {
            try GoDiveCatalogSubmission.videoAttachment(data: Data([0x01]), fileExtension: "exe")
        }
    }

    @Test func document_storesTheAppReferenceAndRejectsABadID() throws {
        let message = try #require(
            GoDiveCatalogSubmission.marineLifeMessage(
                form: marineForm(about: "Reef & wreck"),
                attachment: nil,
                reference: "user-marine-life-abc"
            )
        )
        let submissionID = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let document = try #require(GoDiveCatalogSubmission.document(from: message, id: submissionID))
        #expect(document.kind == "marineLife")
        #expect(document.appReference == "user-marine-life-abc")
        #expect(document.storagePath == nil)
        #expect(document.subject == "GoDive catalog submission: Blue Tang")
        #expect(!document.persistedKeys.contains("storagePath"))
        #expect(GoDiveCatalogSubmission.document(from: message, id: "NOT-A-UUID") == nil)
        #expect(GoDiveCatalogSubmission.storageObjectPath(submissionID: submissionID, filename: "notes.txt") == nil)

        var redirected = message
        redirected.recipient = "someone@example.com"
        #expect(GoDiveCatalogSubmission.document(from: redirected, id: submissionID) == nil)
    }

    @Test func uploadFailure_usesGenericCopy() {
        let signedOut = GoDiveCatalogSubmissionUpload.userMessage(
            for: GoDiveCatalogSubmissionUpload.Failure.notSignedIn
        )
        #expect(signedOut.contains("Sign in"))
        #expect(signedOut.contains("this iPhone"))
        let rejected = GoDiveCatalogSubmissionUpload.userMessage(
            for: GoDiveCatalogSubmissionUpload.Failure.rejected
        )
        #expect(rejected.contains("could not receive"))
        #expect(!rejected.contains("uid"))
    }

    @Test func footnote_explainsTheMissingFieldAndSignIn() {
        let marineMissing = GoDiveCatalogSubmission.footnote(
            kind: .marineLife,
            isOn: true,
            isReady: false,
            canReachGoDive: true
        )
        #expect(marineMissing.contains("description"))

        let siteMissing = GoDiveCatalogSubmission.footnote(
            kind: .diveSite,
            isOn: true,
            isReady: false,
            canReachGoDive: true
        )
        #expect(siteMissing.contains("location"))

        let off = GoDiveCatalogSubmission.footnote(
            kind: .marineLife,
            isOn: false,
            isReady: false,
            canReachGoDive: true
        )
        #expect(off.contains("catalog review"))
        #expect(off.contains("account"))

        let signedOut = GoDiveCatalogSubmission.footnote(
            kind: .marineLife,
            isOn: true,
            isReady: true,
            canReachGoDive: false
        )
        #expect(signedOut.contains("Sign in"))
    }

    @Test func savedSiteDraft_keepsTheEmailedReference() {
        let siteID = UUID()
        var draft = siteDraft()
        draft.catalogSubmissionSiteID = siteID
        let selection = ManualSnorkelSiteMatching.confirmedSelection(
            savedNewSite: draft,
            query: draft.siteName,
            selectedSiteID: nil,
            sites: []
        )
        guard case .newSite(let kept) = selection else {
            Issue.record("Expected the saved site")
            return
        }
        #expect(kept.catalogSubmissionSiteID == siteID)
    }

    @Test @MainActor func newSite_usesTheEmailedReferenceAsItsID() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let siteID = UUID()
        var draft = siteDraft()
        draft.catalogSubmissionSiteID = siteID
        let dive = DiveActivityManualCreation.makeBlankActivity()
        context.insert(dive)
        try ActivitySiteEdit.apply(
            .replace(.newSite(draft)),
            to: dive,
            modelContext: context
        )
        let sites = try context.fetch(FetchDescriptor<UserDiveSite>())
        #expect(sites.map(\.id) == [siteID])
        #expect(dive.diveSiteID == siteID)
    }

    private func marineForm(
        name: String = "blue tang",
        about: String = "A blue reef fish.",
        family: String = "Acanthuridae"
    ) -> FieldGuideMarineLifeAddPresentation.FormValues {
        FieldGuideMarineLifeAddPresentation.FormValues(
            commonName: name,
            scientificName: "Acanthurus coeruleus",
            categoryID: "fishes",
            subcategoryID: "surgeonfishes",
            familyName: family,
            aboutText: about
        )
    }

    private func siteDraft() -> DiveSiteFormDraft {
        DiveSiteFormDraft(
            siteName: "Alice Reef",
            country: "dutch caribbean",
            region: " ",
            bodyOfWater: "Caribbean Sea",
            latitudeText: "12.5",
            longitudeText: "-61.25"
        )
    }
}
