import Foundation
import Testing
@testable import GoDiveMVP

struct PhotosSpeciesCaptionTests {
    @Test func photosSpeciesCaptionsStayOffForThisRelease() {
        #expect(GoDiveReleaseFeatures.photosSpeciesCaptionsEnabled == false)
    }

    @Test func addingWritesTheCommonNameOnItsOwnLine() {
        #expect(PhotosSpeciesCaptionText.adding("French Angelfish", to: nil) == "French Angelfish")
        #expect(
            PhotosSpeciesCaptionText.adding("Queen Angelfish", to: "Reef morning")
                == "Reef morning\nQueen Angelfish"
        )
        #expect(
            PhotosSpeciesCaptionText.adding("  French Angelfish  ", to: "Reef morning")
                == "Reef morning\nFrench Angelfish"
        )
    }

    @Test func addingSkipsALineThatAlreadyMatches() {
        #expect(
            PhotosSpeciesCaptionText.adding("French Angelfish", to: "french angelfish")
                == "french angelfish"
        )
        #expect(
            PhotosSpeciesCaptionText.adding("French Angelfish", to: "Notes\nFrench Angelfish")
                == "Notes\nFrench Angelfish"
        )
    }

    @Test func addingIgnoresABlankNameAndCollapsesLineBreaks() {
        #expect(PhotosSpeciesCaptionText.adding("   ", to: "Keep me") == "Keep me")
        #expect(PhotosSpeciesCaptionText.adding("\n", to: nil) == nil)
        #expect(PhotosSpeciesCaptionText.adding("French\nAngelfish", to: nil) == "French Angelfish")
    }

    @Test func removingDropsOnlyTheMatchingLine() {
        #expect(
            PhotosSpeciesCaptionText.removing("French Angelfish", from: "Reef morning\nFrench Angelfish")
                == "Reef morning"
        )
        #expect(
            PhotosSpeciesCaptionText.removing("french angelfish", from: "French Angelfish")
                == nil
        )
        #expect(
            PhotosSpeciesCaptionText.removing("Queen Angelfish", from: "Reef morning\nFrench Angelfish")
                == "Reef morning\nFrench Angelfish"
        )
        #expect(PhotosSpeciesCaptionText.removing("   ", from: "Reef morning") == "Reef morning")
    }

    @Test func captionSpeciesNameCapsLength() {
        let longName = String(repeating: "A", count: GoDiveInputSanitization.maxUserLogShortTextLength + 40)
        let capped = PhotosSpeciesCaptionText.captionSpeciesName(longName)
        #expect(capped?.count == GoDiveInputSanitization.maxUserLogShortTextLength)
    }
}
