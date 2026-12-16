import Foundation
import Testing
@testable import GoDiveMVP

@MainActor
struct SharedFitFileImportTests {
    @Test func fitFileURLsAreAccepted() {
        #expect(SharedFitFileImport.isIncomingFitFile(URL(fileURLWithPath: "/tmp/activity.fit")))
        #expect(SharedFitFileImport.isIncomingFitFile(URL(fileURLWithPath: "/tmp/activity.FIT")))
        #expect(SharedFitFileImport.isIncomingFitFile(URL(fileURLWithPath: "/tmp/activity.uddf")) == false)
        #expect(SharedFitFileImport.isIncomingFitFile(URL(string: "godive://oauth/garmin")!) == false)
    }

    @Test func diveDecodeChoosesSnorkelNeitherOrReject() {
        #expect(SharedFitFileImport.route(diveDecode: .wrongActivityKindForDiveImport) == .trySnorkel)
        #expect(SharedFitFileImport.route(diveDecode: .noDivingSession) == .neither)
        #expect(SharedFitFileImport.route(diveDecode: .unsupportedDiveSubSport(foundLabel: "Apnea")) == .reject)
        #expect(SharedFitFileImport.route(diveDecode: .notAFitFile) == .reject)
        #expect(SharedFitFileImport.route(snorkelDecode: .noSnorkelSession) == .neither)
        #expect(SharedFitFileImport.route(snorkelDecode: .missingStartTime) == .reject)
    }

    @Test func sampleFilesClassifyAsDiveOrSnorkel() throws {
        let dive = try Data(contentsOf: fixture("SingleGasDiveSample.fit"))
        #expect(SharedFitFileImport.kind(for: dive) == .dive)

        let snorkel = try Data(contentsOf: fixture("Fixtures/snorkel_garmin.fit"))
        #expect(SharedFitFileImport.kind(for: snorkel) == .snorkel)

        let openWater = try Data(contentsOf: fixture("Fixtures/open_water_garmin.fit"))
        #expect(SharedFitFileImport.kind(for: openWater) == .snorkel)

        let other = SharedFitFileImport.kind(for: Data("not-a-fit".utf8))
        guard case .unsupported = other else {
            Issue.record("Expected an unsupported file")
            return
        }
    }

    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent(name)
    }
}
