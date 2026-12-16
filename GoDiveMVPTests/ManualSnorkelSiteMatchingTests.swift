import Foundation
import SwiftData
import Testing
@testable import GoDiveMVP

struct ManualSnorkelSiteMatchingTests {

    @Test func emptyQuery_matchesNothing_andSelectionIsNoSite() {
        let sites = [
            ManualSnorkelCatalogSite(
                id: UUID(),
                siteName: "Blue Hole",
                country: "Belize",
                region: "",
                latitude: 17.3,
                longitude: -87.5
            ),
        ]
        #expect(ManualSnorkelSiteMatching.matching(query: "", sites: sites).isEmpty)
        #expect(ManualSnorkelSiteMatching.matching(query: "   ", sites: sites).isEmpty)
        #expect(
            ManualSnorkelSiteMatching.selection(query: "", selectedSiteID: sites[0].id, sites: sites) == .none
        )
        #expect(
            ManualSnorkelSiteMatching.selection(query: "  ", selectedSiteID: nil, sites: sites) == .none
        )
    }

    @Test func nameMatch_findsCatalogSite_andChoiceLinksThatSite() {
        let blue = ManualSnorkelCatalogSite(
            id: UUID(),
            siteName: "Blue Hole",
            country: "Belize",
            region: "",
            latitude: 17.3,
            longitude: -87.5
        )
        let reef = ManualSnorkelCatalogSite(
            id: UUID(),
            siteName: "Hol Chan Reef",
            country: "Belize",
            region: "",
            latitude: nil,
            longitude: nil
        )
        let matches = ManualSnorkelSiteMatching.matching(query: "blue", sites: [reef, blue])
        #expect(matches.map(\.id) == [blue.id])
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "Blue Hole",
                selectedSiteID: blue.id,
                sites: [reef, blue]
            ) == .existingSite(id: blue.id)
        )
        #expect(ManualSnorkelSiteMatching.showsMapPreview(for: blue))
        #expect(!ManualSnorkelSiteMatching.showsMapPreview(for: reef))
    }

    @Test func nonMatch_doesNotInventASite() {
        let blue = ManualSnorkelCatalogSite(
            id: UUID(),
            siteName: "Blue Hole",
            country: "",
            region: "",
            latitude: 17.3,
            longitude: -87.5
        )
        #expect(ManualSnorkelSiteMatching.matching(query: "Atlantis", sites: [blue]).isEmpty)
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "Atlantis",
                selectedSiteID: nil,
                sites: [blue]
            ) == .none
        )
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "Blue Hole extra",
                selectedSiteID: blue.id,
                sites: [blue]
            ) == .none
        )
    }

    @Test @MainActor
    func siteSource_isCatalogDiveSite_notAnEmptyList() async throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let site = DiveSite(
            siteName: "Salt Pier",
            country: "Bonaire",
            region: "",
            latCoords: 12.0835,
            longCoords: -68.283
        )
        context.insert(site)
        try context.save()

        let loaded = await ManualSnorkelSiteCatalog.load(container: container, reference: [])
        #expect(loaded.map(\.id) == [site.id])
        #expect(loaded.map(\.siteName) == ["Salt Pier"])
        #expect(!loaded.isEmpty)

        let matches = ManualSnorkelSiteMatching.matching(query: "salt", sites: loaded)
        #expect(matches.map(\.id) == [site.id])
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "Salt Pier",
                selectedSiteID: site.id,
                sites: loaded
            ) == .existingSite(id: site.id)
        )
    }

    @Test func createSitePrompt_showsOnlyWhenTypedNameHasNoMatch() {
        #expect(ManualSnorkelSiteMatching.createSitePrompt == "Can't find a site? Create a new one.")
        #expect(
            !ManualSnorkelSiteMatching.showsCreateSitePrompt(
                query: "",
                suggestionCount: 0,
                selectedSiteMatchesQuery: false
            )
        )
        #expect(
            !ManualSnorkelSiteMatching.showsCreateSitePrompt(
                query: "   ",
                suggestionCount: 0,
                selectedSiteMatchesQuery: false
            )
        )
        #expect(
            !ManualSnorkelSiteMatching.showsCreateSitePrompt(
                query: "blue",
                suggestionCount: 1,
                selectedSiteMatchesQuery: false
            )
        )
        #expect(
            !ManualSnorkelSiteMatching.showsCreateSitePrompt(
                query: "Blue Hole",
                suggestionCount: 0,
                selectedSiteMatchesQuery: true
            )
        )
        #expect(
            ManualSnorkelSiteMatching.showsCreateSitePrompt(
                query: "Atlantis",
                suggestionCount: 0,
                selectedSiteMatchesQuery: false
            )
        )
    }

    @Test func newSiteSelection_usesTypedNameAndPlaceDraft() {
        let draft = DiveSiteFormDraft(
            siteName: "",
            country: "Belize",
            region: "Ambergris",
            bodyOfWater: "Caribbean Sea",
            latitudeText: "17.3",
            longitudeText: "-87.5"
        )
        #expect(ManualSnorkelSiteMatching.newSiteSelection(query: "   ", draft: draft) == .none)
        var expected = draft
        expected.siteName = "Atlantis"
        #expect(
            ManualSnorkelSiteMatching.newSiteSelection(query: "  Atlantis  ", draft: draft)
                == .newSite(expected)
        )
        #expect(ManualSnorkelSiteMatching.canSaveNewSite(query: "  Atlantis  "))
        #expect(!ManualSnorkelSiteMatching.canSaveNewSite(query: "   "))
    }

    @Test func confirmedSelection_usesSavedSiteOnlyWhileNameStillMatches() {
        let saved = DiveSiteFormDraft(
            siteName: "Atlantis",
            country: "Belize",
            region: "",
            bodyOfWater: "",
            latitudeText: "",
            longitudeText: ""
        )
        let catalogID = UUID()
        let sites = [
            ManualSnorkelCatalogSite(
                id: catalogID,
                siteName: "Blue Hole",
                country: "Belize",
                region: "",
                latitude: nil,
                longitude: nil
            ),
        ]
        #expect(
            ManualSnorkelSiteMatching.confirmedSelection(
                savedNewSite: saved,
                query: "Atlantis",
                selectedSiteID: catalogID,
                sites: sites
            ) == .newSite(saved)
        )
        #expect(
            ManualSnorkelSiteMatching.confirmedSelection(
                savedNewSite: saved,
                query: "Blue Hole",
                selectedSiteID: catalogID,
                sites: sites
            ) == .existingSite(id: catalogID)
        )
        #expect(
            ManualSnorkelSiteMatching.confirmedSelection(
                savedNewSite: nil,
                query: "Atlantis",
                selectedSiteID: nil,
                sites: sites
            ) == .none
        )
    }

    @Test func referenceCatalog_matchesNameAndPlace_andChoiceLinksThatReference() {
        let salt = DiveSiteReferenceSnapshot(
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
        let blue = DiveSiteReferenceSnapshot(
            id: "blue-hole",
            name: "Blue Hole",
            country: "Belize",
            countryCode: "BZ",
            latitude: 17.3,
            longitude: -87.5,
            maxDepthMeters: 40,
            entry: "boat",
            environment: "ocean",
            topologies: [],
            seaName: ""
        )
        let sites = [salt, blue].compactMap(ManualSnorkelCatalogSite.init(reference:))
        let saltMatches = ManualSnorkelSiteMatching.matching(query: "salt", sites: sites)
        #expect(saltMatches.map(\.siteName) == ["Salt Pier"])
        #expect(saltMatches.first?.openDiveMapReferenceID == "salt-pier")
        #expect(saltMatches.first?.persistedSiteID == nil)
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "Salt Pier",
                selectedSiteID: saltMatches[0].id,
                sites: sites
            ) == .referenceSite(id: "salt-pier")
        )

        let bonaire = ManualSnorkelSiteMatching.matching(query: "bonaire", sites: sites)
        #expect(bonaire.map(\.openDiveMapReferenceID) == ["salt-pier"])
        let caribbean = ManualSnorkelSiteMatching.matching(query: "caribbean", sites: sites)
        #expect(caribbean.map(\.siteName) == ["Salt Pier"])
    }

    @Test func matching_ranksNamePrefixBeforeSubstringBeforePlace() {
        let prefix = ManualSnorkelCatalogSite(
            id: UUID(),
            siteName: "Blue Hole",
            country: "Belize",
            region: ""
        )
        let contains = ManualSnorkelCatalogSite(
            id: UUID(),
            siteName: "Deep Blue",
            country: "Malta",
            region: ""
        )
        let place = ManualSnorkelCatalogSite(
            id: UUID(),
            siteName: "The Reef",
            country: "Blue Bay",
            region: ""
        )
        let matches = ManualSnorkelSiteMatching.matching(
            query: "blue",
            sites: [place, contains, prefix]
        )
        #expect(matches.map(\.siteName) == ["Blue Hole", "Deep Blue", "The Reef"])
    }

    @Test func matching_limitsSuggestions() {
        let sites = (0..<25).map { index in
            ManualSnorkelCatalogSite(
                id: UUID(),
                siteName: "Reef \(index)",
                country: "",
                region: ""
            )
        }
        #expect(ManualSnorkelSiteMatching.matching(query: "reef", sites: sites).count == 20)
    }

    @Test func userSite_matchesByNameAndWater_andChoiceLinksThatUserSite() {
        let userID = UUID()
        let house = ManualSnorkelCatalogSite(
            id: userID,
            siteName: "House Reef",
            country: "Bonaire",
            region: "",
            bodyOfWater: "Caribbean Sea",
            latitude: 12.1,
            longitude: -68.2,
            persistedSiteID: userID,
            isUserOwned: true
        )
        let catalog = ManualSnorkelCatalogSite(
            id: UUID(),
            siteName: "Salt Pier",
            country: "Bonaire",
            region: "Caribbean Sea"
        )
        let matches = ManualSnorkelSiteMatching.matching(query: "house", sites: [catalog, house])
        #expect(matches.map(\.id) == [userID])
        #expect(
            ManualSnorkelSiteMatching.matching(query: "caribbean", sites: [house]).map(\.id) == [userID]
        )
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "House Reef",
                selectedSiteID: userID,
                sites: [house, catalog]
            ) == .userSite(id: userID)
        )
    }

    @Test @MainActor
    func siteSource_includesOwnerUserSites_andSkipsOtherOwnersAndCatalogSnapshots() async throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let owner = UserProfile(appleUserIdentifier: "site-match-owner", displayName: "Owner")
        let other = UserProfile(appleUserIdentifier: "site-match-other", displayName: "Other")
        context.insert(owner)
        context.insert(other)
        let catalog = DiveSite(
            siteName: "Salt Pier",
            country: "Bonaire",
            region: "",
            latCoords: 12.0835,
            longCoords: -68.283
        )
        context.insert(catalog)
        let snapshot = UserDiveSite.snapshot(from: catalog, owner: owner)
        let house = UserDiveSite(
            siteName: "House Reef",
            country: "Bonaire",
            bodyOfWater: "Caribbean Sea",
            owner: owner
        )
        let unowned = UserDiveSite(siteName: "Local Quarry", country: "United States")
        let secret = UserDiveSite(siteName: "Secret Cove", country: "Bonaire", owner: other)
        context.insert(snapshot)
        context.insert(house)
        context.insert(unowned)
        context.insert(secret)
        try context.save()

        let loaded = await ManualSnorkelSiteCatalog.load(
            container: container,
            ownerProfileID: owner.id,
            reference: []
        )
        #expect(loaded.map(\.siteName) == ["Salt Pier", "House Reef", "Local Quarry"])
        #expect(loaded.first { $0.siteName == "Salt Pier" }?.isUserOwned == false)
        #expect(loaded.first { $0.siteName == "House Reef" }?.isUserOwned == true)
        let houseID = try #require(loaded.first { $0.siteName == "House Reef" }?.id)
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "House Reef",
                selectedSiteID: houseID,
                sites: loaded
            ) == .userSite(id: houseID)
        )
    }

    @Test func merging_userSiteReplacesReferenceWhenCatalogRowIsMissing() {
        let reference = ManualSnorkelCatalogSite(
            reference: DiveSiteReferenceSnapshot(
                id: "salt-pier",
                name: "Salt Pier",
                country: "Bonaire",
                countryCode: "BQ",
                latitude: 12.0835,
                longitude: -68.283,
                maxDepthMeters: nil,
                entry: "",
                environment: "",
                topologies: [],
                seaName: "Caribbean Sea"
            )
        )!
        let userID = UUID()
        let user = ManualSnorkelCatalogSite(
            id: userID,
            siteName: "Salt Pier",
            country: "",
            region: "",
            bodyOfWater: "Caribbean Sea",
            persistedSiteID: userID,
            openDiveMapReferenceID: "salt-pier",
            isUserOwned: true
        )
        let merged = ManualSnorkelSiteCatalog.merging(
            stored: [],
            userOwned: [user],
            reference: [reference]
        )
        #expect(merged.count == 1)
        #expect(merged[0].id == userID)
        #expect(merged[0].isUserOwned)
        #expect(merged[0].country == "Bonaire")
        #expect(merged[0].region.isEmpty)
        #expect(merged[0].bodyOfWater == "Caribbean Sea")
        #expect(merged[0].latitude == 12.0835)
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "Salt Pier",
                selectedSiteID: userID,
                sites: merged
            ) == .userSite(id: userID)
        )
    }

    @Test func merging_prefersPersistedCatalogRowForTheSameReference() {
        let reference = ManualSnorkelCatalogSite(
            reference: DiveSiteReferenceSnapshot(
                id: "salt-pier",
                name: "Salt Pier",
                country: "Bonaire",
                countryCode: "BQ",
                latitude: 12.0835,
                longitude: -68.283,
                maxDepthMeters: nil,
                entry: "",
                environment: "",
                topologies: [],
                seaName: "Caribbean Sea"
            )
        )!
        let persistedID = UUID()
        let stored = ManualSnorkelCatalogSite(
            id: persistedID,
            siteName: "Salt Pier",
            country: "",
            region: "",
            latitude: nil,
            longitude: nil,
            persistedSiteID: persistedID,
            openDiveMapReferenceID: "salt-pier"
        )
        let merged = ManualSnorkelSiteCatalog.merging(stored: [stored], reference: [reference])
        #expect(merged.count == 1)
        #expect(merged[0].persistedSiteID == persistedID)
        #expect(merged[0].country == "Bonaire")
        #expect(merged[0].region == "Caribbean Sea")
        #expect(merged[0].latitude == 12.0835)
        #expect(
            ManualSnorkelSiteMatching.selection(
                query: "Salt Pier",
                selectedSiteID: persistedID,
                sites: merged
            ) == .existingSite(id: persistedID)
        )
    }

    @Test func calendarDay_keepsExistingClockTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let time = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 15, minute: 45))!
        let day = calendar.date(from: DateComponents(year: 2026, month: 6, day: 9))!
        let combined = ManualSnorkelEntryTiming.combining(day: day, time: time, calendar: calendar)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: combined)
        #expect(parts.year == 2026)
        #expect(parts.month == 6)
        #expect(parts.day == 9)
        #expect(parts.hour == 15)
        #expect(parts.minute == 45)
    }

    @Test func siteNameKeyboardUsesReturnKey_coordinatePadsKeepDoneBar() {
        #expect(ManualActivitySiteField.siteName.keepsKeyboardDoneAccessory == false)
        #expect(ManualActivitySiteField.region.keepsKeyboardDoneAccessory == false)
        #expect(ManualActivitySiteField.bodyOfWater.keepsKeyboardDoneAccessory == false)
        #expect(ManualActivitySiteField.latitude.keepsKeyboardDoneAccessory == true)
        #expect(ManualActivitySiteField.longitude.keepsKeyboardDoneAccessory == true)
    }
}
