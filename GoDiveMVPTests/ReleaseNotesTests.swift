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

    @Test func versionWithNoEntryShowsNothing() {
        #expect(ReleaseNotesCatalog.notes(for: "0.1.3") == nil)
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
