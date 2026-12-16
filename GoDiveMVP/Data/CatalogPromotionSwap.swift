import Foundation
import SwiftData

/// Replaces a diver's custom species or site with the official catalog row that names it.
///
/// The official text and coordinates win, including when they differ from the submission.
/// Links on dives, snorkels, sightings, and trips move to the official id. The custom row is removed.
enum CatalogPromotionSwap: Sendable {

    struct MarineLifePromotion: Equatable, Sendable {
        var userReference: String
        var catalogUUID: String
    }

    struct DiveSitePromotion: Equatable, Sendable {
        var userSiteID: UUID
        var reference: DiveSiteReferenceSnapshot
    }

    struct MarineLifeResult: Equatable, Sendable {
        var replacedCount: Int

        static let empty = MarineLifeResult(replacedCount: 0)

        var didChange: Bool { replacedCount > 0 }
    }

    struct DiveSiteResult: Equatable, Sendable {
        var replacedCount: Int

        static let empty = DiveSiteResult(replacedCount: 0)

        var didChange: Bool { replacedCount > 0 }
    }

    nonisolated static func marineLifePromotions(in dtos: [MarineLifeDTO]) -> [MarineLifePromotion] {
        var seenUserReferences = Set<String>()
        var promotions: [MarineLifePromotion] = []
        for dto in dtos {
            let catalogUUID = dto.uuid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !catalogUUID.isEmpty,
                  !FieldGuideMarineLifeAddPresentation.isUserCreated(uuid: catalogUUID)
            else { continue }
            for raw in dto.replacesUserReferences ?? [] {
                guard let userReference = sanitizedMarineLifeReference(raw),
                      userReference != catalogUUID.lowercased(),
                      seenUserReferences.insert(userReference).inserted
                else { continue }
                promotions.append(
                    MarineLifePromotion(userReference: userReference, catalogUUID: catalogUUID)
                )
            }
        }
        return promotions
    }

    nonisolated static func diveSitePromotions(
        in references: [DiveSiteReferenceSnapshot]
    ) -> [DiveSitePromotion] {
        var seenUserSites = Set<UUID>()
        var promotions: [DiveSitePromotion] = []
        for reference in references {
            for raw in reference.replacesUserReferences ?? [] {
                guard let userSiteID = UUID(uuidString: raw),
                      seenUserSites.insert(userSiteID).inserted
                else { continue }
                promotions.append(
                    DiveSitePromotion(userSiteID: userSiteID, reference: reference)
                )
            }
        }
        return promotions
    }

    nonisolated static func sanitizedMarineLifeReference(_ raw: String) -> String? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard FieldGuideMarineLifeAddPresentation.isUserCreated(uuid: cleaned) else { return nil }
        let prefix = FieldGuideMarineLifeAddPresentation.userCreatedUUIDPrefix
        let suffix = String(cleaned.dropFirst(prefix.count))
        guard UUID(uuidString: suffix) != nil else { return nil }
        return cleaned
    }

    /// Re-applies promotions already stored on catalog species (launch, after CloudKit brings a custom row back).
    @discardableResult
    static func applyStoredMarineLifePromotions(
        modelContext: ModelContext
    ) throws -> MarineLifeResult {
        let species = try modelContext.fetch(FetchDescriptor<MarineLife>())
        var seenUserReferences = Set<String>()
        var promotions: [MarineLifePromotion] = []
        for row in species {
            for raw in row.replacesUserReferences {
                guard let userReference = sanitizedMarineLifeReference(raw),
                      userReference != row.uuid.lowercased(),
                      seenUserReferences.insert(userReference).inserted
                else { continue }
                promotions.append(
                    MarineLifePromotion(userReference: userReference, catalogUUID: row.uuid)
                )
            }
        }
        return try applyMarineLife(promotions, modelContext: modelContext, persist: true)
    }

    /// Uses the active bundled or CDN dive-site reference list.
    @discardableResult
    static func applyCurrentDiveSitePromotions(
        modelContext: ModelContext
    ) throws -> DiveSiteResult {
        try applyDiveSites(
            references: DiveSiteReferenceCatalog.bundledReference(),
            modelContext: modelContext
        )
    }

    @discardableResult
    static func applyMarineLife(
        _ promotions: [MarineLifePromotion],
        modelContext: ModelContext,
        persist: Bool
    ) throws -> MarineLifeResult {
        guard !promotions.isEmpty else { return .empty }

        let catalogUUIDs = Set(
            try modelContext.fetch(FetchDescriptor<MarineLife>()).map(\.uuid)
        )
        let userSpecies = try modelContext.fetch(FetchDescriptor<UserMarineLife>())
        let sightings = try modelContext.fetch(FetchDescriptor<SightingInstance>())
        let records = try modelContext.fetch(FetchDescriptor<MarineLifeUserRecord>())

        var replacedCount = 0
        for promotion in promotions {
            guard catalogUUIDs.contains(promotion.catalogUUID) else { continue }
            var changed = false

            for sighting in sightings where sameMarineLife(sighting.marineLifeUUID, promotion.userReference) {
                sighting.marineLifeUUID = promotion.catalogUUID
                changed = true
            }

            if retargetUserRecords(from: promotion.userReference, to: promotion.catalogUUID, records: records, modelContext: modelContext) {
                changed = true
            }

            for species in userSpecies where sameMarineLife(species.uuid, promotion.userReference) {
                modelContext.delete(species)
                changed = true
            }

            if changed {
                replacedCount += 1
            }
        }

        let result = MarineLifeResult(replacedCount: replacedCount)
        if persist, result.didChange {
            try modelContext.save()
        }
        return result
    }

    @discardableResult
    static func applyDiveSites(
        references: [DiveSiteReferenceSnapshot],
        modelContext: ModelContext
    ) throws -> DiveSiteResult {
        let promotions = diveSitePromotions(in: references)
        guard !promotions.isEmpty else { return .empty }

        let catalogSites = try modelContext.fetch(FetchDescriptor<DiveSite>())
        let userSites = try modelContext.fetch(FetchDescriptor<UserDiveSite>())
        let dives = try modelContext.fetch(FetchDescriptor<DiveActivity>())
        let snorkels = try modelContext.fetch(FetchDescriptor<SnorkelActivity>())
        let sightings = try modelContext.fetch(FetchDescriptor<SightingInstance>())
        let trips = try modelContext.fetch(FetchDescriptor<DiveTrip>())

        var replacedCount = 0
        let groups = Dictionary(grouping: promotions, by: \.reference.id)
        for (_, group) in groups {
            guard let reference = group.first?.reference else { continue }
            let needsLocalSwap = group.contains { promotion in
                referencesUserSite(
                    promotion.userSiteID,
                    userSites: userSites,
                    dives: dives,
                    snorkels: snorkels,
                    sightings: sightings,
                    trips: trips
                )
            }
            let stableID = GoDiveStableUUID.diveSiteID(referenceID: reference.id)
            let existing = existingCatalogSite(
                referenceID: reference.id,
                stableID: stableID,
                in: catalogSites
            )
            guard needsLocalSwap || existing != nil else { continue }

            let catalogSite: DiveSite
            if let existing {
                catalogSite = existing
            } else {
                let created = DiveSiteCatalogMatcher.makeDiveSite(from: reference, id: stableID)
                modelContext.insert(created)
                catalogSite = created
            }

            var groupChanged = existing == nil
            if applyOfficialFields(from: reference, to: catalogSite) {
                groupChanged = true
            }
            let officialID = catalogSite.id
            var owner: UserProfile?

            if needsLocalSwap {
                for promotion in group where promotion.userSiteID != officialID {
                    let userSite = userSites.first { $0.id == promotion.userSiteID }
                    owner = owner ?? userSite?.owner
                    if relinkSite(
                        from: promotion.userSiteID,
                        to: officialID,
                        dives: dives,
                        snorkels: snorkels,
                        sightings: sightings,
                        trips: trips
                    ) {
                        groupChanged = true
                    }
                    if let userSite {
                        modelContext.delete(userSite)
                        groupChanged = true
                    }
                }

                let snapshot = DiveActivitySiteAssociation.ensureSyncedUserDiveSiteSnapshot(
                    of: catalogSite,
                    owner: owner,
                    modelContext: modelContext
                )
                if refreshSnapshot(snapshot, from: catalogSite, referenceID: reference.id) {
                    groupChanged = true
                }
            } else if let snapshot = userSites.first(where: { $0.id == officialID }) {
                if refreshSnapshot(snapshot, from: catalogSite, referenceID: reference.id) {
                    groupChanged = true
                }
            }

            if groupChanged {
                replacedCount += 1
            }
        }

        let result = DiveSiteResult(replacedCount: replacedCount)
        if result.didChange {
            try modelContext.save()
            DiveSiteLinksChangeNotification.post()
        }
        return result
    }

    private static func retargetUserRecords(
        from userReference: String,
        to catalogUUID: String,
        records: [MarineLifeUserRecord],
        modelContext: ModelContext
    ) -> Bool {
        let matching = records.filter { sameMarineLife($0.marineLifeUUID, userReference) }
        guard !matching.isEmpty else { return false }
        for record in matching {
            if let existing = records.first(where: {
                sameMarineLife($0.marineLifeUUID, catalogUUID)
                    && $0.ownerProfileID == record.ownerProfileID
                    && $0.id != record.id
            }) {
                existing.isSighted = existing.isSighted || record.isSighted
                existing.activitiesSightedOn = union(existing.activitiesSightedOn, record.activitiesSightedOn)
                existing.sitesSightedOn = union(existing.sitesSightedOn, record.sitesSightedOn)
                existing.userTaggedMedia = union(existing.userTaggedMedia, record.userTaggedMedia)
                modelContext.delete(record)
            } else {
                record.marineLifeUUID = catalogUUID
            }
        }
        return true
    }

    private static func referencesUserSite(
        _ userSiteID: UUID,
        userSites: [UserDiveSite],
        dives: [DiveActivity],
        snorkels: [SnorkelActivity],
        sightings: [SightingInstance],
        trips: [DiveTrip]
    ) -> Bool {
        if userSites.contains(where: { $0.id == userSiteID }) { return true }
        if dives.contains(where: { $0.diveSiteID == userSiteID }) { return true }
        if snorkels.contains(where: { $0.diveSiteID == userSiteID }) { return true }
        if sightings.contains(where: { $0.diveSiteID == userSiteID }) { return true }
        return trips.contains { $0.plannedSiteIDs.contains(userSiteID) }
    }

    private static func existingCatalogSite(
        referenceID: String,
        stableID: UUID,
        in catalogSites: [DiveSite]
    ) -> DiveSite? {
        if let tagged = catalogSites.first(where: {
            DiveSiteCatalogMatcher.referenceID(from: $0.siteTags) == referenceID
        }) {
            return tagged
        }
        return catalogSites.first { $0.id == stableID }
    }

    @discardableResult
    private static func applyOfficialFields(
        from reference: DiveSiteReferenceSnapshot,
        to site: DiveSite
    ) -> Bool {
        var changed = false
        if let name = DiveSiteCatalogMatcher.sanitizedReferenceDisplayName(reference.name),
           site.siteName != name {
            site.siteName = name
            changed = true
        }
        let country = DiveSiteCountryPresentation.canonicalDisplayName(for: reference.country)
        if replaceNonEmpty(&site.country, with: country) { changed = true }
        if replaceNonEmpty(&site.bodyOfWater, with: reference.seaName) { changed = true }
        if replaceNonEmpty(&site.entry, with: reference.entry) { changed = true }
        if replaceNonEmpty(&site.environment, with: reference.environment) { changed = true }
        if let maxDepthMeters = reference.maxDepthMeters, site.maxDepthMeters != maxDepthMeters {
            site.maxDepthMeters = maxDepthMeters
            changed = true
        }
        if let latitude = reference.latitude,
           let longitude = reference.longitude,
           DiveMapCoordinateResolver.isUsable(
               DiveCoordinate(latitude: latitude, longitude: longitude)
           ),
           site.latCoords != latitude || site.longCoords != longitude {
            site.latCoords = latitude
            site.longCoords = longitude
            changed = true
        }
        let tag = DiveSiteCatalogMatcher.openDiveMapSiteTag(referenceID: reference.id)
        if !site.siteTags.contains(tag) {
            var tags = site.siteTags
            tags.append(tag)
            site.siteTags = tags
            site.refreshOwnershipFromSiteTags()
            changed = true
        }
        return changed
    }

    @discardableResult
    private static func refreshSnapshot(
        _ snapshot: UserDiveSite,
        from site: DiveSite,
        referenceID: String
    ) -> Bool {
        var changed = false
        if snapshot.siteName != site.siteName {
            snapshot.siteName = site.siteName
            changed = true
        }
        if replaceNonEmpty(&snapshot.country, with: site.country) { changed = true }
        if replaceNonEmpty(&snapshot.region, with: site.region) { changed = true }
        if replaceNonEmpty(&snapshot.bodyOfWater, with: site.bodyOfWater) { changed = true }
        if replaceNonEmpty(&snapshot.entry, with: site.entry) { changed = true }
        if replaceNonEmpty(&snapshot.environment, with: site.environment) { changed = true }
        if snapshot.maxDepthMeters != site.maxDepthMeters {
            snapshot.maxDepthMeters = site.maxDepthMeters
            changed = true
        }
        if snapshot.latCoords != site.latCoords || snapshot.longCoords != site.longCoords {
            snapshot.latCoords = site.latCoords
            snapshot.longCoords = site.longCoords
            changed = true
        }
        if snapshot.waterType != site.waterType {
            snapshot.waterType = site.waterType
            changed = true
        }
        if snapshot.catalogDiveSiteID != site.id {
            snapshot.catalogDiveSiteID = site.id
            changed = true
        }
        if snapshot.openDiveMapReferenceID != referenceID {
            snapshot.openDiveMapReferenceID = referenceID
            changed = true
        }
        return changed
    }

    private static func relinkSite(
        from oldID: UUID,
        to officialID: UUID,
        dives: [DiveActivity],
        snorkels: [SnorkelActivity],
        sightings: [SightingInstance],
        trips: [DiveTrip]
    ) -> Bool {
        guard oldID != officialID else { return false }
        var changed = false
        for dive in dives where dive.diveSiteID == oldID {
            dive.diveSiteID = officialID
            changed = true
        }
        for snorkel in snorkels where snorkel.diveSiteID == oldID {
            snorkel.diveSiteID = officialID
            changed = true
        }
        for sighting in sightings where sighting.diveSiteID == oldID {
            sighting.diveSiteID = officialID
            changed = true
        }
        for trip in trips where trip.plannedSiteIDs.contains(oldID) {
            var rewritten: [UUID] = []
            var seen = Set<UUID>()
            for id in trip.plannedSiteIDs {
                let next = id == oldID ? officialID : id
                if seen.insert(next).inserted {
                    rewritten.append(next)
                }
            }
            trip.plannedSiteIDs = rewritten
            changed = true
        }
        return changed
    }

    private static func sameMarineLife(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(rhs.trimmingCharacters(in: .whitespacesAndNewlines))
            == .orderedSame
    }

    @discardableResult
    private static func replaceNonEmpty(_ current: inout String, with replacement: String) -> Bool {
        let trimmed = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, current != trimmed else { return false }
        current = trimmed
        return true
    }

    private static func union(_ lhs: [UUID], _ rhs: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        var result: [UUID] = []
        for id in lhs + rhs where seen.insert(id).inserted {
            result.append(id)
        }
        return result
    }

    private static func union(_ lhs: [String], _ rhs: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in lhs + rhs {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}
