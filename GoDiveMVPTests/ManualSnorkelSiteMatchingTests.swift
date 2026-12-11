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

        let loaded = await ManualSnorkelSiteCatalog.load(container: container)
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
}
