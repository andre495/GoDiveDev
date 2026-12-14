import Foundation
import Testing
@testable import GoDiveMVP

struct GarminSourceGearTests {
    @Test func modelName_usesGarminProductName() {
        let fileId = GarminFitDeviceSnapshot(
            manufacturerIsGarmin: true,
            manufacturerMissing: false,
            productName: "  Descent   Mk3i ",
            garminProductRaw: 4222,
            isCreator: true
        )
        #expect(GarminSourceGear.modelName(fileId: fileId, deviceInfos: []) == "Descent Mk3i")
    }

    @Test func modelName_skipsOtherManufacturer() {
        let fileId = GarminFitDeviceSnapshot(
            manufacturerIsGarmin: false,
            manufacturerMissing: false,
            productName: "Perdix",
            garminProductRaw: nil,
            isCreator: true
        )
        let transmitter = GarminFitDeviceSnapshot(
            manufacturerIsGarmin: false,
            manufacturerMissing: false,
            productName: "Tank Pod",
            garminProductRaw: nil,
            isCreator: false
        )
        #expect(GarminSourceGear.modelName(fileId: fileId, deviceInfos: [transmitter]) == nil)
    }

    @Test func modelName_prefersCreatorDeviceInfoWhenFileIdHasNoName() {
        let fileId = GarminFitDeviceSnapshot(
            manufacturerIsGarmin: true,
            manufacturerMissing: false,
            productName: nil,
            garminProductRaw: nil,
            isCreator: true
        )
        let pod = GarminFitDeviceSnapshot(
            manufacturerIsGarmin: true,
            manufacturerMissing: false,
            productName: "Transmitter",
            garminProductRaw: nil,
            isCreator: false
        )
        let watch = GarminFitDeviceSnapshot(
            manufacturerIsGarmin: true,
            manufacturerMissing: false,
            productName: "Descent Mk3",
            garminProductRaw: nil,
            isCreator: true
        )
        #expect(GarminSourceGear.modelName(fileId: fileId, deviceInfos: [pod, watch]) == "Descent Mk3")
    }

    @Test func modelName_fallsBackToKnownGarminProduct() {
        let fileId = GarminFitDeviceSnapshot(
            manufacturerIsGarmin: true,
            manufacturerMissing: false,
            productName: " ",
            garminProductRaw: 4223,
            isCreator: true
        )
        #expect(GarminSourceGear.modelName(fileId: fileId, deviceInfos: []) == "Descent Mk3i")
        #expect(GarminSourceGear.label(forGarminProductRaw: 9999) == nil)
    }

    @Test func matchingItemID_isCaseInsensitiveAndSkipsRetired() {
        let retired = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let match = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let other = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let items = [
            GarminLockerGearCandidate(id: retired, manufacturer: "Garmin", model: "Descent Mk3i", isRetired: true),
            GarminLockerGearCandidate(id: match, manufacturer: " garmin ", model: "descent mk3i", isRetired: false),
            GarminLockerGearCandidate(id: other, manufacturer: "Suunto", model: "Descent Mk3i", isRetired: false),
        ]
        #expect(GarminSourceGear.matchingItemID(model: "Descent Mk3i", among: items) == match)
        #expect(GarminSourceGear.matchingItemID(model: "   ", among: items) == nil)
    }
}
