import Foundation
import SwiftData
import Testing
@testable import GoDiveMVP

struct ActivitySiteEditTests {

    @Test func blankQueryClearsSite() {
        #expect(ActivitySiteEdit.change(confirmed: .none, query: "") == .clear)
        #expect(ActivitySiteEdit.change(confirmed: .none, query: "   ") == .clear)
    }

    @Test func unmatchedTypedNameBecomesActivityName() {
        #expect(ActivitySiteEdit.change(confirmed: .none, query: "Atlantis") == .rename("Atlantis"))
        #expect(ActivitySiteEdit.change(confirmed: .none, query: "  Morning boat  ") == .rename("Morning boat"))
    }

    @Test func chosenCatalogSiteReplaces() {
        let siteID = UUID()
        #expect(
            ActivitySiteEdit.change(confirmed: .existingSite(id: siteID), query: "Salt Pier")
                == .replace(.existingSite(id: siteID))
        )
    }

    @Test @MainActor
    func apply_replacesCatalogSite_andClearRemovesIt() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let profile = UserProfile(appleUserIdentifier: "site-edit", displayName: "Diver")
        context.insert(profile)
        let original = DiveSite(siteName: "Salt Pier", country: "Bonaire", waterType: .saltwater)
        let replacement = DiveSite(siteName: "Hilma Hooker", country: "Bonaire", waterType: .saltwater)
        context.insert(original)
        context.insert(replacement)

        let dive = DiveActivityManualCreation.makeBlankActivity(siteName: "Salt Pier")
        dive.owner = profile
        context.insert(dive)
        DiveActivitySiteAssociation.link(dive, to: original, modelContext: context)
        try context.save()

        try ActivitySiteEdit.apply(.unchanged, to: dive, modelContext: context)
        #expect(dive.diveSiteID == original.id)
        #expect(dive.siteName == "Salt Pier")

        try ActivitySiteEdit.apply(
            .replace(.existingSite(id: replacement.id)),
            to: dive,
            modelContext: context
        )
        #expect(dive.diveSiteID == replacement.id)
        #expect(dive.siteName == "Hilma Hooker")

        try ActivitySiteEdit.apply(.rename("Morning boat"), to: dive, modelContext: context)
        #expect(dive.diveSiteID == nil)
        #expect(dive.siteName == "Morning boat")

        try ActivitySiteEdit.apply(.clear, to: dive, modelContext: context)
        #expect(dive.diveSiteID == nil)
        #expect(dive.siteName == nil)
    }

    @Test @MainActor
    func apply_createsUserSite_forSnorkel() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let snorkel = SnorkelActivityManualCreation.makeBlankActivity()
        snorkel.siteName = "Old Bay"
        context.insert(snorkel)
        try context.save()

        let draft = DiveSiteFormDraft(
            siteName: "Hanauma Bay",
            country: "United States",
            region: "Hawaii",
            bodyOfWater: "Pacific Ocean",
            latitudeText: "21.26900",
            longitudeText: "-157.69380",
            waterType: .saltwater
        )
        try ActivitySiteEdit.apply(.replace(.newSite(draft)), to: snorkel, modelContext: context)

        #expect(snorkel.siteName == "Hanauma Bay")
        #expect(snorkel.resolvedLinkedSite?.siteName == "Hanauma Bay")
        #expect(try context.fetchCount(FetchDescriptor<UserDiveSite>()) == 1)
    }
}
