import Foundation
import Testing
@testable import GoDiveMVP

@MainActor
struct GarminInboxImportTests {
    @Test func inboxNamesStayWithinTheStagedFilePattern() {
        #expect(GarminInboxImportPolicy.isInboxObjectName("11607627.fit"))
        #expect(GarminInboxImportPolicy.isInboxObjectName("abc_def-1.fit"))
        #expect(GarminInboxImportPolicy.isInboxObjectName("ab.fit") == false)
        #expect(GarminInboxImportPolicy.isInboxObjectName("11607627.json") == false)
        #expect(GarminInboxImportPolicy.isInboxObjectName("../11607627.fit") == false)
        #expect(GarminInboxImportPolicy.isInboxObjectName("file name.fit") == false)
    }

    @Test func diveDecodeRoutesSnorkelsAndDropsUnusableFiles() {
        #expect(GarminInboxImportPolicy.route(diveDecode: .wrongActivityKindForDiveImport) == .trySnorkel)
        #expect(GarminInboxImportPolicy.route(diveDecode: .noDivingSession) == .remove)
        #expect(GarminInboxImportPolicy.route(diveDecode: .unsupportedDiveSubSport(foundLabel: "Apnea")) == .remove)
        #expect(GarminInboxImportPolicy.route(diveDecode: .notAFitFile) == .remove)
        #expect(GarminInboxImportPolicy.route(diveDecode: .readFailed(underlying: URLError(.cannotDecodeRawData))) == .keep)
        #expect(GarminInboxImportPolicy.route(snorkelDecode: .noSnorkelSession) == .remove)
        #expect(GarminInboxImportPolicy.route(snorkelDecode: .readFailed(underlying: URLError(.cannotDecodeRawData))) == .keep)
    }

    @Test func savedAndDuplicateImportsRemoveTheStagedFile() {
        let saved = DiveFileImportOutcome(userMessage: "Imported dive", primaryInsertedDiveId: UUID())
        #expect(GarminInboxImportPolicy.shouldRemoveStagedFile(dive: saved))

        let duplicate = DiveFileImportOutcome(
            userMessage: "This dive is already in your log (Jan 1).",
            primaryInsertedDiveId: nil
        )
        #expect(GarminInboxImportPolicy.shouldRemoveStagedFile(dive: duplicate))

        let failed = DiveFileImportOutcome(userMessage: "Sign in to import dives.", primaryInsertedDiveId: nil)
        #expect(GarminInboxImportPolicy.shouldRemoveStagedFile(dive: failed) == false)

        let snorkelDuplicate = SnorkelFileImportOutcome(
            userMessage: "This snorkel session looks like one already in your log (starting Jan 1). It was not imported again.",
            primaryInsertedActivityId: nil
        )
        #expect(GarminInboxImportPolicy.shouldRemoveStagedFile(snorkel: snorkelDuplicate))

        let snorkelFailed = SnorkelFileImportOutcome(
            userMessage: "Sign in to import snorkel sessions.",
            primaryInsertedActivityId: nil
        )
        #expect(GarminInboxImportPolicy.shouldRemoveStagedFile(snorkel: snorkelFailed) == false)
    }
}
