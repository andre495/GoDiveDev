import Foundation
import Testing
@testable import GoDiveMVP

struct ReleaseNotesTests {
    @Test func notesForThisReleaseMentionSnorkelsOnTrips() {
        let notes = ReleaseNotesCatalog.notes(for: "0.1.1")
        #expect(notes?.title == "What's new")
        #expect(notes?.version == "0.1.1")
        let feature = notes?.features.first
        #expect(feature?.name == "Trip snorkels")
        #expect(feature?.detail.contains("Snorkels") == true)
        #expect(feature?.detail.contains("trip") == true)
        #expect(feature?.detail.localizedCaseInsensitiveContains("caption") == false)
    }

    @Test func notesForPhotoCaptions() {
        let notes = ReleaseNotesCatalog.notes(for: "0.1.2")
        #expect(notes?.title == "What's new")
        #expect(notes?.version == "0.1.2")
        let feature = notes?.features.first
        #expect(feature?.name == "Photo captions")
        #expect(feature?.detail.localizedCaseInsensitiveContains("caption") == true)
        #expect(feature?.detail.localizedCaseInsensitiveContains("iOS 27") == true)
    }

    @Test func notesForGarminSnorkelsAndDiveShare() {
        let notes = ReleaseNotesCatalog.notes(for: "0.1.3")
        #expect(notes?.title == "What's new")
        #expect(notes?.version == "0.1.3")
        #expect(notes?.features.map(\.name) == ["Garmin snorkels", "Share a dive"])
        #expect(notes?.features.first?.detail.localizedCaseInsensitiveContains("snorkel") == true)
        #expect(notes?.features.last?.detail.localizedCaseInsensitiveContains("FIT") == true)
        #expect(notes?.features.last?.detail.localizedCaseInsensitiveContains("dive") == true)
    }

    @Test func seenZeroOneTwoShowsOnlyZeroOneThree() {
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.3",
            lastSeenVersion: "0.1.2",
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.3"])
        #expect(notes?.releases.first?.features.map(\.name) == ["Garmin snorkels", "Share a dive"])
    }

    @Test func replayArgumentShowsOnlyTheCurrentReleaseAndCatchUpAgain() {
        let suite = "GoDiveOneTimeSheetReplay.showsAgain"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set("0.1.5", forKey: ReleaseNotesPresentation.lastSeenKey)
        defaults.set(true, forKey: CatalogSubmissionCatchUp.completedKey)

        GoDiveOneTimeSheetReplay.applyIfRequested(
            arguments: [GoDiveOneTimeSheetReplay.launchArgument],
            defaults: defaults,
            notedVersions: ReleaseNotesCatalog.orderedNotes.map(\.version),
            marketingVersion: "0.1.5"
        )

        #expect(defaults.string(forKey: ReleaseNotesPresentation.lastSeenKey) == "0.1.4")
        #expect(defaults.object(forKey: CatalogSubmissionCatchUp.completedKey) == nil)
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.5",
            lastSeenVersion: defaults.string(forKey: ReleaseNotesPresentation.lastSeenKey),
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.5"])
        #expect(CatalogSubmissionCatchUp.shouldPresent(
            isCompleted: CatalogSubmissionCatchUp.isCompleted(defaults: defaults),
            isNewAccountSetup: false,
            itemCount: 1
        ))
    }

    @Test func replayWithoutArgumentLeavesSeenFlags() {
        let suite = "GoDiveOneTimeSheetReplay.leavesFlags"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set("0.1.5", forKey: ReleaseNotesPresentation.lastSeenKey)
        defaults.set(true, forKey: CatalogSubmissionCatchUp.completedKey)

        GoDiveOneTimeSheetReplay.applyIfRequested(
            arguments: [],
            defaults: defaults,
            notedVersions: ["0.1.4", "0.1.5"],
            marketingVersion: "0.1.5"
        )

        #expect(defaults.string(forKey: ReleaseNotesPresentation.lastSeenKey) == "0.1.5")
        #expect(defaults.bool(forKey: CatalogSubmissionCatchUp.completedKey))
    }

    @Test func notesForBugFixes() {
        let notes = ReleaseNotesCatalog.notes(for: "0.1.4")
        #expect(notes?.title == "What's new")
        #expect(notes?.version == "0.1.4")
        #expect(notes?.features.map(\.name) == ["Fixes"])
        #expect(notes?.features.first?.detail == "Various bug fixes.")
    }

    @Test func seenZeroOneThreeShowsOnlyZeroOneFour() {
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.4",
            lastSeenVersion: "0.1.3",
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.4"])
        #expect(notes?.releases.first?.features.first?.detail == "Various bug fixes.")
    }

    @Test func notesForPhotoCaptionFixesAndCatalogPromotion() {
        let notes = ReleaseNotesCatalog.notes(for: "0.1.5")
        #expect(notes?.title == "What's new")
        #expect(notes?.version == "0.1.5")
        #expect(notes?.features.map(\.name) == ["Photo captions", "Catalog submissions"])
        #expect(notes?.features.first?.detail.localizedCaseInsensitiveContains("caption") == true)
        #expect(notes?.features.last?.detail.localizedCaseInsensitiveContains("catalog") == true)
        #expect(notes?.features.last?.detail.localizedCaseInsensitiveContains("replaces") == true)
    }

    @Test func seenZeroOneFourShowsOnlyZeroOneFive() {
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.5",
            lastSeenVersion: "0.1.4",
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.5"])
        #expect(notes?.releases.first?.features.map(\.name) == ["Photo captions", "Catalog submissions"])
    }

    @Test func versionWithNoEntryShowsNothing() {
        #expect(ReleaseNotesCatalog.notes(for: "0.1.6") == nil)
    }

    @Test func existingInstallWithNoStoredVersionSeesThisRelease() {
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.1",
            lastSeenVersion: nil,
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.1"])
    }

    @Test func skippedReleaseShowsEveryMissedVersion() {
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.2",
            lastSeenVersion: nil,
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.1", "0.1.2"])
        #expect(notes?.releases.first?.features.first?.name == "Trip snorkels")
        #expect(notes?.releases.last?.features.first?.name == "Photo captions")
    }

    @Test func unknownEarlierVersionShowsEveryNotedRelease() {
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.2",
            lastSeenVersion: "0.1.0",
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.1", "0.1.2"])
    }

    @Test func seenPriorReleaseShowsOnlyNewerNotes() {
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.2",
            lastSeenVersion: "0.1.1",
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.2"])
    }

    @Test func newAccountSetupDoesNotShowNotes() {
        #expect(
            ReleaseNotesPresentation.pendingNotes(
                marketingVersion: "0.1.1",
                lastSeenVersion: nil,
                isNewAccountSetup: true
            ) == nil
        )
    }

    @Test func sameVersionStaysDismissed() {
        #expect(
            ReleaseNotesPresentation.pendingNotes(
                marketingVersion: "0.1.1",
                lastSeenVersion: "0.1.1",
                isNewAccountSetup: false
            ) == nil
        )
    }

    @Test func differentStoredVersionShowsNotes() {
        let notes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: "0.1.1",
            lastSeenVersion: "0.1.0",
            isNewAccountSetup: false
        )
        #expect(notes?.releases.map(\.version) == ["0.1.1"])
    }

    @Test func markSeenStoresTheMarketingVersion() {
        let defaults = UserDefaults(suiteName: "ReleaseNotesTests.markSeen")!
        defaults.removePersistentDomain(forName: "ReleaseNotesTests.markSeen")
        ReleaseNotesPresentation.markSeen(marketingVersion: " 0.1.1 ", defaults: defaults)
        #expect(defaults.string(forKey: ReleaseNotesPresentation.lastSeenKey) == "0.1.1")
    }
}
