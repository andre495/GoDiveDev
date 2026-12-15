import Foundation
import Testing
@testable import GoDiveMVP

struct GarminImportBannerTests {
    @Test func copyNamesTheImportAndTheReadyActivity() {
        #expect(
            GarminImportBannerPresentation.message(for: .importing(count: 1))
                == "Importing a new activity"
        )
        #expect(
            GarminImportBannerPresentation.message(for: .importing(count: 3))
                == "Importing 3 new activities"
        )
        let dive = GarminImportedActivity(id: UUID(), kind: .dive)
        let snorkel = GarminImportedActivity(id: UUID(), kind: .snorkel)
        #expect(GarminImportBannerPresentation.message(for: .ready(dive)) == "New dive ready to view")
        #expect(GarminImportBannerPresentation.message(for: .ready(snorkel)) == "New snorkel ready to view")
        #expect(GarminImportBannerPresentation.route(for: dive) == .diveDetail(dive.id))
        #expect(GarminImportBannerPresentation.route(for: snorkel) == .snorkelDetail(snorkel.id))
    }

    @Test @MainActor func bannerReplacesImportingWithReadyAndClearsForTheSession() {
        let center = GarminImportBannerCenter()
        let dive = GarminImportedActivity(id: UUID(), kind: .dive)
        center.noteImportStarted(fileCount: 1)
        #expect(center.phase == .importing(count: 1))
        center.dismiss()
        #expect(center.phase == nil)

        center.noteImportFinished(inserted: [dive])
        #expect(center.phase == .ready(dive))
        #expect(center.openFront() == .diveDetail(dive.id))
        #expect(center.phase == nil)

        center.noteImportFinished(inserted: [dive])
        #expect(center.phase == nil)

        let older = GarminImportedActivity(id: UUID(), kind: .snorkel)
        let newer = GarminImportedActivity(id: UUID(), kind: .dive)
        center.noteImportStarted(fileCount: 2)
        center.noteImportFinished(inserted: [older, newer])
        #expect(center.phase == .ready(newer))
        center.dismiss()
        #expect(center.phase == .ready(older))
        center.resetSession()
        #expect(center.phase == nil)
    }
}
