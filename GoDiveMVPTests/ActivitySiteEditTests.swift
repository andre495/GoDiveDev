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
    func apply_linksExistingUserSite() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let profile = UserProfile(appleUserIdentifier: "site-edit-user", displayName: "Diver")
        context.insert(profile)
        let userSite = UserDiveSite(siteName: "House Reef", country: "Bonaire", owner: profile)
        context.insert(userSite)
        let dive = DiveActivityManualCreation.makeBlankActivity()
        dive.owner = profile
        context.insert(dive)
        try context.save()

        #expect(
            ActivitySiteEdit.change(confirmed: .userSite(id: userSite.id), query: "House Reef")
                == .replace(.userSite(id: userSite.id))
        )
        try ActivitySiteEdit.apply(
            .replace(.userSite(id: userSite.id)),
            to: dive,
            modelContext: context
        )
        #expect(dive.diveSiteID == userSite.id)
        #expect(dive.siteName == "House Reef")
        #expect(try context.fetchCount(FetchDescriptor<DiveSite>()) == 0)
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

    @Test @MainActor
    func apply_linksOpenDiveMapReference_andReusesTheCatalogRow() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let profile = UserProfile(appleUserIdentifier: "site-edit-reference", displayName: "Diver")
        context.insert(profile)
        let dive = DiveActivityManualCreation.makeBlankActivity()
        dive.owner = profile
        context.insert(dive)
        try context.save()

        let snapshot = DiveSiteReferenceSnapshot(
            id: "salt-pier",
            name: "Salt Pier",
            country: "Bonaire",
            countryCode: "BQ",
            latitude: 12.0835,
            longitude: -68.283,
            maxDepthMeters: 18,
            entry: "shore",
            environment: "ocean",
            topologies: [],
            seaName: "Caribbean Sea"
        )
        try ActivitySiteEdit.apply(
            .replace(.referenceSite(id: "salt-pier")),
            to: dive,
            modelContext: context,
            reference: [snapshot]
        )
        #expect(dive.siteName == "Salt Pier")
        #expect(dive.diveSiteID != nil)
        let createdID = try #require(dive.diveSiteID)
        #expect(try context.fetchCount(FetchDescriptor<DiveSite>()) == 1)

        let snorkel = SnorkelActivityManualCreation.makeBlankActivity()
        snorkel.owner = profile
        context.insert(snorkel)
        try ActivitySiteEdit.apply(
            .replace(.referenceSite(id: "salt-pier")),
            to: snorkel,
            modelContext: context,
            reference: [snapshot]
        )
        #expect(snorkel.diveSiteID == createdID)
        #expect(snorkel.siteName == "Salt Pier")
        #expect(try context.fetchCount(FetchDescriptor<DiveSite>()) == 1)
    }

    @Test @MainActor
    func apply_postsSiteLinksDidChange_whenNameOrSiteChanges() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let site = DiveSite(siteName: "Hilma Hooker", country: "Bonaire", waterType: .saltwater)
        context.insert(site)
        let dive = DiveActivityManualCreation.makeBlankActivity(siteName: "Salt Pier")
        context.insert(dive)
        try context.save()

        final class Counter: @unchecked Sendable { var value = 0 }
        let counter = Counter()
        let token = NotificationCenter.default.addObserver(
            forName: .diveSiteLinksDidChange,
            object: nil,
            queue: nil
        ) { _ in
            counter.value += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        try ActivitySiteEdit.apply(.unchanged, to: dive, modelContext: context)
        #expect(counter.value == 0)

        try ActivitySiteEdit.apply(.replace(.existingSite(id: site.id)), to: dive, modelContext: context)
        #expect(counter.value == 1)
        #expect(dive.siteName == "Hilma Hooker")

        try ActivitySiteEdit.apply(.rename("Morning boat"), to: dive, modelContext: context)
        #expect(counter.value == 2)

        try ActivitySiteEdit.apply(.clear, to: dive, modelContext: context)
        #expect(counter.value == 3)
        #expect(dive.siteName == nil)
    }
}
