import Foundation
import SwiftData
import Testing
@testable import GoDiveMVP

struct CatalogSubmissionCatchUpTests {

    @Test func shouldPresentOnlyForAnExistingInstallWithRows() {
        #expect(CatalogSubmissionCatchUp.shouldPresent(
            isCompleted: false,
            isNewAccountSetup: false,
            itemCount: 2
        ))
        #expect(!CatalogSubmissionCatchUp.shouldPresent(
            isCompleted: true,
            isNewAccountSetup: false,
            itemCount: 2
        ))
        #expect(!CatalogSubmissionCatchUp.shouldPresent(
            isCompleted: false,
            isNewAccountSetup: true,
            itemCount: 2
        ))
        #expect(!CatalogSubmissionCatchUp.shouldPresent(
            isCompleted: false,
            isNewAccountSetup: false,
            itemCount: 0
        ))
    }

    @Test func completedFlagStaysOnThisDefaultsSuite() {
        let defaults = UserDefaults(suiteName: "CatalogSubmissionCatchUpTests.flag")!
        defaults.removePersistentDomain(forName: "CatalogSubmissionCatchUpTests.flag")
        #expect(!CatalogSubmissionCatchUp.isCompleted(defaults: defaults))
        CatalogSubmissionCatchUp.markCompleted(defaults: defaults)
        #expect(CatalogSubmissionCatchUp.isCompleted(defaults: defaults))
    }

    @Test func selectAllTouchesOnlyRowsThatCanBeEmailed() throws {
        let species = CatalogSubmissionCatchUp.marineCandidate(
            uuid: FieldGuideMarineLifeAddPresentation.makeUserCreatedUUID(),
            form: FieldGuideMarineLifeAddPresentation.FormValues(
                commonName: "Blue tang",
                categoryID: "fishes",
                aboutText: "A blue reef fish."
            )
        )
        let incomplete = CatalogSubmissionCatchUp.marineCandidate(
            uuid: FieldGuideMarineLifeAddPresentation.makeUserCreatedUUID(),
            form: FieldGuideMarineLifeAddPresentation.FormValues(
                commonName: "Mystery fish",
                categoryID: "fishes",
                aboutText: " "
            )
        )
        let ready = try #require(species)
        let blocked = try #require(incomplete)
        #expect(ready.canSubmit)
        #expect(!blocked.canSubmit)
        #expect(blocked.subtitle.contains("description"))

        let items = [ready, blocked]
        let selected = CatalogSubmissionCatchUp.selectionAfterSelectAllToggle(selection: [], items: items)
        #expect(selected == [ready.id])
        #expect(CatalogSubmissionCatchUp.isSelectAllOn(selection: selected, items: items))
        let cleared = CatalogSubmissionCatchUp.selectionAfterSelectAllToggle(selection: selected, items: items)
        #expect(cleared.isEmpty)
        let unchanged = CatalogSubmissionCatchUp.selectionAfterToggle(
            selection: [],
            id: blocked.id,
            items: items
        )
        #expect(unchanged.isEmpty)
    }

    @Test func batchMessageListsEachAppReferenceAndNoAccount() throws {
        let speciesID = FieldGuideMarineLifeAddPresentation.makeUserCreatedUUID()
        let siteID = UUID()
        let species = try #require(CatalogSubmissionCatchUp.marineCandidate(
            uuid: speciesID,
            form: FieldGuideMarineLifeAddPresentation.FormValues(
                commonName: "Blue tang",
                scientificName: "Acanthurus coeruleus",
                categoryID: "fishes",
                subcategoryID: "surgeonfishes",
                aboutText: "A blue reef fish."
            )
        ))
        let site = try #require(CatalogSubmissionCatchUp.siteCandidate(
            id: siteID,
            draft: DiveSiteFormDraft(
                siteName: "Alice Reef",
                country: "Bonaire",
                region: "",
                bodyOfWater: "Caribbean Sea",
                latitudeText: "12.15000",
                longitudeText: "-68.28000"
            )
        ))
        let messages = CatalogSubmissionCatchUp.selectedMessages(
            selectedIDs: [species.id, site.id],
            items: [species, site]
        )
        #expect(messages.count == 2)
        #expect(messages.allSatisfy { $0.recipient == GoDiveCatalogSubmission.reviewInbox })
        #expect(messages.contains { $0.body.contains("App reference: \(speciesID)") })
        #expect(messages.contains { $0.body.contains("App reference: \(siteID.uuidString.lowercased())") })
        #expect(messages.contains { $0.kind == .marineLife })
        #expect(messages.contains { $0.kind == .diveSite })
        #expect(messages.allSatisfy { !$0.body.localizedCaseInsensitiveContains("account id") })
        #expect(messages.allSatisfy { $0.attachment == nil })
    }

    @Test @MainActor func loadKeepsCustomRowsAndSkipsCatalogCopies() async throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let ownerID = UUID()
        let otherOwnerID = UUID()

        let species = UserMarineLife(
            commonName: "Blue tang",
            scientificName: "Acanthurus coeruleus",
            category: "fishes",
            subcategory: "surgeonfishes",
            aboutText: "A blue reef fish."
        )
        species.ownerProfileID = ownerID
        let undescribed = UserMarineLife(commonName: "Mystery fish", category: "fishes")
        undescribed.ownerProfileID = ownerID
        context.insert(species)
        context.insert(undescribed)
        context.insert(MarineLife(uuid: "marine-life-official-tang", commonName: "Official Tang"))
        context.insert(MarineLife(
            uuid: FieldGuideMarineLifeAddPresentation.makeUserCreatedUUID(),
            commonName: "Legacy tang",
            category: "fishes",
            aboutText: "Saved before the user store."
        ))

        let customSite = UserDiveSite(
            siteName: "Alice Reef",
            country: "Bonaire",
            latCoords: 12.15,
            longCoords: -68.28
        )
        customSite.ownerProfileID = ownerID
        let snapshot = UserDiveSite(
            siteName: "Catalog Pier",
            latCoords: 12.1,
            longCoords: -68.2,
            catalogDiveSiteID: UUID()
        )
        snapshot.ownerProfileID = ownerID
        let someoneElses = UserDiveSite(
            siteName: "Private Pier",
            latCoords: 10,
            longCoords: -60
        )
        someoneElses.ownerProfileID = otherOwnerID
        let unlocated = UserDiveSite(siteName: "No GPS Reef")
        unlocated.ownerProfileID = ownerID
        context.insert(customSite)
        context.insert(snapshot)
        context.insert(someoneElses)
        context.insert(unlocated)
        context.insert(DiveSite(
            siteName: "OpenDiveMap Pier",
            latCoords: 12,
            longCoords: -68,
            siteTags: [DiveSiteCatalogMatcher.openDiveMapSiteTag(referenceID: "pier")]
        ))
        let legacySite = DiveSite(
            siteName: "Old Custom Pier",
            country: "Bonaire",
            latCoords: 12.2,
            longCoords: -68.3
        )
        context.insert(legacySite)
        try context.save()

        let items = await CatalogSubmissionCatchUp.load(container: container, ownerProfileID: ownerID)
        let titles = items.map(\.title)
        #expect(titles.contains("Blue Tang"))
        #expect(titles.contains("Mystery Fish"))
        #expect(titles.contains("Legacy Tang"))
        #expect(titles.contains("Alice Reef"))
        #expect(titles.contains("No GPS Reef"))
        #expect(titles.contains("Old Custom Pier"))
        #expect(!titles.contains("Official Tang"))
        #expect(!titles.contains("Catalog Pier"))
        #expect(!titles.contains("Private Pier"))
        #expect(!titles.contains("OpenDiveMap Pier"))

        let mystery = try #require(items.first { $0.title == "Mystery Fish" })
        #expect(!mystery.canSubmit)
        let alice = try #require(items.first { $0.title == "Alice Reef" })
        #expect(alice.canSubmit)
        #expect(alice.subtitle.contains("Bonaire"))
        #expect(items.first?.kind == .marineLife)
    }
}
