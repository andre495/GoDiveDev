import FITSwiftSDK
import Foundation
import os
import SwiftData

/// Device identity read from a FIT file, before it is matched to locker gear.
struct GarminFitDeviceSnapshot: Equatable, Sendable {
    var manufacturerIsGarmin: Bool
    var manufacturerMissing: Bool
    var productName: String?
    var garminProductRaw: UInt16?
    var isCreator: Bool
}

/// Picks the watch model name from FIT file-id / device-info messages.
enum GarminSourceGear {
    nonisolated static let manufacturer = "Garmin"

    nonisolated static func modelName(from messages: FitMessages) -> String? {
        let fileId = messages.fileIdMesgs.first.map(snapshot(fileId:))
        let devices = messages.deviceInfoMesgs.map(snapshot(device:))
        return modelName(fileId: fileId, deviceInfos: devices)
    }

    nonisolated static func modelName(
        fileId: GarminFitDeviceSnapshot?,
        deviceInfos: [GarminFitDeviceSnapshot]
    ) -> String? {
        if let fileId, acceptsProductName(fileId), let name = cleaned(fileId.productName) {
            return name
        }
        let garminDevices = deviceInfos.filter(\.manufacturerIsGarmin)
        let ordered = garminDevices.filter(\.isCreator) + garminDevices.filter { !$0.isCreator }
        for device in ordered where acceptsProductName(device) {
            if let name = cleaned(device.productName) {
                return name
            }
        }
        if let fileId, fileId.manufacturerIsGarmin, let label = label(forGarminProductRaw: fileId.garminProductRaw) {
            return label
        }
        for device in ordered where device.manufacturerIsGarmin {
            if let label = label(forGarminProductRaw: device.garminProductRaw) {
                return label
            }
        }
        return nil
    }

    /// Case-folded locker match. Retired items are skipped so a sold watch does not claim new dives.
    nonisolated static func matchingItemID(
        model: String,
        among items: [GarminLockerGearCandidate]
    ) -> UUID? {
        let wanted = normalize(model)
        guard !wanted.isEmpty else { return nil }
        return items
            .filter { item in
                !item.isRetired
                    && normalize(item.manufacturer) == normalize(manufacturer)
                    && normalize(item.model) == wanted
            }
            .sorted { $0.id.uuidString < $1.id.uuidString }
            .first?
            .id
    }

    nonisolated static func cleaned(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let stripped = GoDiveInputSanitization.strippingControlCharacters(raw)
        let collapsed = stripped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let capped = String(collapsed.prefix(GoDiveInputSanitization.maxDisplayNameLength))
        return capped.isEmpty ? nil : capped
    }

    nonisolated static func label(forGarminProductRaw raw: UInt16?) -> String? {
        guard let raw, let product = GarminProduct(rawValue: raw), product != .invalid else { return nil }
        switch product {
        case .descent: return "Descent"
        case .descentT1: return "Descent T1"
        case .descentMk2, .descentMk2Asia: return "Descent Mk2"
        case .descentMk2s, .descentMk2sAsia: return "Descent Mk2s"
        case .descentG1, .descentG1Asia: return "Descent G1"
        case .descentMk3: return "Descent Mk3"
        case .descentMk3i: return "Descent Mk3i"
        case .descentT2: return "Descent T2"
        case .descentG2: return "Descent G2"
        default: return nil
        }
    }

    nonisolated private static func acceptsProductName(_ snapshot: GarminFitDeviceSnapshot) -> Bool {
        snapshot.manufacturerIsGarmin || snapshot.manufacturerMissing
    }

    nonisolated private static func normalize(_ raw: String) -> String {
        cleaned(raw)?.lowercased() ?? ""
    }

    nonisolated private static func snapshot(fileId: FileIdMesg) -> GarminFitDeviceSnapshot {
        let manufacturer = fileId.getManufacturer()
        return GarminFitDeviceSnapshot(
            manufacturerIsGarmin: isGarmin(manufacturer),
            manufacturerMissing: manufacturer == nil || manufacturer == .invalid,
            productName: fileId.getProductName(),
            garminProductRaw: garminProductRaw(try? fileId.getGarminProduct()),
            isCreator: true
        )
    }

    nonisolated private static func snapshot(device: DeviceInfoMesg) -> GarminFitDeviceSnapshot {
        let manufacturer = device.getManufacturer()
        return GarminFitDeviceSnapshot(
            manufacturerIsGarmin: isGarmin(manufacturer),
            manufacturerMissing: manufacturer == nil || manufacturer == .invalid,
            productName: device.getProductName(),
            garminProductRaw: garminProductRaw(try? device.getGarminProduct()),
            isCreator: device.getDeviceIndex() == DeviceIndexValues.creator
        )
    }

    nonisolated private static func isGarmin(_ manufacturer: Manufacturer?) -> Bool {
        manufacturer == .garmin || manufacturer == .garminFr405Antfs
    }

    nonisolated private static func garminProductRaw(_ product: GarminProduct?) -> UInt16? {
        guard let product, product != .invalid else { return nil }
        return product.rawValue
    }
}

struct GarminLockerGearCandidate: Equatable, Sendable {
    var id: UUID
    var manufacturer: String
    var model: String
    var isRetired: Bool
}

/// Writes the FIT source watch into the owner's locker and, for dives, onto that dive.
enum GarminSourceGearLink {
    private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "GarminGear")

    static func attach(
        model: String?,
        to dive: DiveActivity,
        owner: UserProfile,
        modelContext: ModelContext
    ) {
        do {
            guard let item = try ensureItem(model: model, owner: owner, modelContext: modelContext) else { return }
            try DiveActivityEquipmentAssociation.link(item, to: dive, modelContext: modelContext)
        } catch {
            log.error("Could not link Garmin dive computer to the dive")
        }
    }

    static func ensureInLocker(
        model: String?,
        owner: UserProfile,
        modelContext: ModelContext
    ) {
        do {
            _ = try ensureItem(model: model, owner: owner, modelContext: modelContext)
        } catch {
            log.error("Could not add Garmin dive computer to the locker")
        }
    }

    @discardableResult
    static func ensureItem(
        model rawModel: String?,
        owner: UserProfile,
        modelContext: ModelContext
    ) throws -> EquipmentItem? {
        guard let model = GarminSourceGear.cleaned(rawModel) else { return nil }
        let owned = try EquipmentItemOwnership.items(forOwnerProfileID: owner.id, modelContext: modelContext)
        let candidates = owned.map {
            GarminLockerGearCandidate(
                id: $0.id,
                manufacturer: $0.manufacturer,
                model: $0.model,
                isRetired: $0.isRetired
            )
        }
        if let matchID = GarminSourceGear.matchingItemID(model: model, among: candidates),
           let existing = owned.first(where: { $0.id == matchID }) {
            return existing
        }
        let item = EquipmentItem(
            manufacturer: GarminSourceGear.manufacturer,
            model: model,
            type: EquipmentGearType.computer.displayName,
            gearType: EquipmentGearType.computer.rawValue
        )
        EquipmentItemOwnership.assignOwner(owner, to: item)
        modelContext.insert(item)
        return item
    }
}
