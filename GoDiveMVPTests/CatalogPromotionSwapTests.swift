//
//  CatalogPromotionSwapTests.swift
//  GoDiveMVPTests
//

import Foundation
import SwiftData
import Testing
@testable import GoDiveMVP

struct CatalogPromotionSwapTests {

    @Test func uuidVersion5_matchesRFC4122DNSExample() {
        let dns = UUID(uuidString: "6BA7B810-9DAD-11D1-80B4-00C04FD430C8")!
        let derived = GoDiveStableUUID.uuidVersion5(namespace: dns, name: "www.example.com")
        #expect(derived == UUID(uuidString: "2ED6657D-E927-568B-95E1-2665A8AEA6A2"))
    }

    @Test func marineLifeReference_acceptsOnlySubmissionIDs() {
        let valid = FieldGuideMarineLifeAddPresentation.makeUserCreatedUUID()
        #expect(CatalogPromotionSwap.sanitizedMarineLifeReference(valid) == valid)
        #expect(CatalogPromotionSwap.sanitizedMarineLifeReference("  \(valid.uppercased())  ") == valid)
        #expect(CatalogPromotionSwap.sanitizedMarineLifeReference("marine-life-blue-tang") == nil)
        #expect(CatalogPromotionSwap.sanitizedMarineLifeReference("user-marine-life-not-a-uuid") == nil)
    }

    @Test @MainActor func marineLifeUpsert_replacesCustomSpeciesWithOfficialText() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let userSpecies = UserMarineLife(
            commonName: "My Tang",
            aboutText: "What I typed."
        )
        context.insert(userSpecies)
        let ownerID = UUID()
        let diveID = UUID()
        let otherDiveID = UUID()
        let customRecord = MarineLifeUserRecord(
            marineLifeUUID: userSpecies.uuid,
            isSighted: true,
            activitiesSightedOn: [diveID]
        )
        customRecord.ownerProfileID = ownerID
        let officialRecord = MarineLifeUserRecord(
            marineLifeUUID: "marine-life-vetted-tang",
            isSighted: false,
            activitiesSightedOn: [otherDiveID]
        )
        officialRecord.ownerProfileID = ownerID
        context.insert(customRecord)
        context.insert(officialRecord)
        context.insert(
            SightingInstance(
                marineLifeUUID: userSpecies.uuid,
                sightingDateTime: Date()
            )
        )
        try context.save()

        let dto = MarineLifeDTO(
            uuid: "marine-life-vetted-tang",
            commonName: "Vetted Tang",
            description: "Official description after review.",
            replacesUserReferences: [userSpecies.uuid]
        )
        _ = try MarineLifeCatalogUpsert.apply(dtos: [dto], modelContext: context)

        let catalog = try context.fetch(FetchDescriptor<MarineLife>())
        #expect(catalog.count == 1)
        #expect(catalog[0].aboutText == "Official description after review.")
        #expect(catalog[0].commonName == "Vetted Tang")
        #expect(catalog[0].replacesUserReferences == [userSpecies.uuid])
        #expect(try context.fetch(FetchDescriptor<UserMarineLife>()).isEmpty)

        let sightings = try context.fetch(FetchDescriptor<SightingInstance>())
        #expect(sightings.count == 1)
        #expect(sightings[0].marineLifeUUID == "marine-life-vetted-tang")

        let records = try context.fetch(FetchDescriptor<MarineLifeUserRecord>())
        #expect(records.count == 1)
        #expect(records[0].marineLifeUUID == "marine-life-vetted-tang")
        #expect(records[0].isSighted)
        #expect(Set(records[0].activitiesSightedOn) == Set([diveID, otherDiveID]))

        context.insert(UserMarineLife(uuid: userSpecies.uuid, commonName: "My Tang", aboutText: "Restored"))
        try context.save()
        let again = try CatalogPromotionSwap.applyStoredMarineLifePromotions(modelContext: context)
        #expect(again.replacedCount == 1)
        #expect(try context.fetch(FetchDescriptor<UserMarineLife>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<MarineLife>()).first?.aboutText == "Official description after review.")
    }

    @Test @MainActor func diveSitePromotion_replacesCustomSiteWithOfficialFields() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let userSite = UserDiveSite(
            siteName: "My Pier",
            country: "Somewhere",
            latCoords: 1,
            longCoords: 2
        )
        context.insert(userSite)
        let dive = DiveActivityManualCreation.makeBlankActivity()
        dive.diveSiteID = userSite.id
        let snorkel = SnorkelActivityManualCreation.makeBlankActivity()
        snorkel.diveSiteID = userSite.id
        let trip = DiveTrip(
            startDate: Date(),
            endDate: Date(),
            plannedSiteIDs: [userSite.id]
        )
        context.insert(dive)
        context.insert(snorkel)
        context.insert(trip)
        context.insert(
            SightingInstance(
                marineLifeUUID: "marine-life-blue-tang",
                sightingDateTime: Date(),
                diveSiteID: userSite.id
            )
        )
        try context.save()

        let reference = DiveSiteReferenceSnapshot(
            id: "godive-vetted-pier",
            name: "Vetted Pier",
            country: "Bonaire",
            countryCode: "BQ",
            latitude: 12.15,
            longitude: -68.28,
            maxDepthMeters: 12,
            entry: "shore",
            environment: "ocean",
            topologies: [],
            seaName: "Caribbean Sea",
            replacesUserReferences: [userSite.id.uuidString]
        )
        let first = try CatalogPromotionSwap.applyDiveSites(references: [reference], modelContext: context)
        #expect(first.replacedCount == 1)

        let officialID = GoDiveStableUUID.diveSiteID(referenceID: "godive-vetted-pier")
        #expect(dive.diveSiteID == officialID)
        #expect(snorkel.diveSiteID == officialID)
        #expect(trip.plannedSiteIDs == [officialID])
        let sightings = try context.fetch(FetchDescriptor<SightingInstance>())
        #expect(sightings.first?.diveSiteID == officialID)

        let userSites = try context.fetch(FetchDescriptor<UserDiveSite>())
        #expect(userSites.count == 1)
        #expect(userSites[0].id == officialID)
        #expect(userSites[0].siteName == "Vetted Pier")
        #expect(userSites[0].country == "Bonaire")
        #expect(userSites[0].latCoords == 12.15)
        #expect(userSites[0].longCoords == -68.28)
        #expect(userSites[0].catalogDiveSiteID == officialID)
        #expect(try context.fetch(FetchDescriptor<UserDiveSite>()).contains { $0.siteName == "My Pier" } == false)

        let second = try CatalogPromotionSwap.applyDiveSites(references: [reference], modelContext: context)
        #expect(second.replacedCount == 0)
        #expect(try context.fetch(FetchDescriptor<UserDiveSite>()).count == 1)
    }

    @Test @MainActor func diveSitePromotion_skipsDevicesThatNeverHadTheCustomSite() throws {
        let container = try AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let reference = DiveSiteReferenceSnapshot(
            id: "godive-other-pier",
            name: "Other Pier",
            country: "Bonaire",
            countryCode: "BQ",
            latitude: 12.2,
            longitude: -68.3,
            maxDepthMeters: 10,
            entry: "boat",
            environment: "ocean",
            topologies: [],
            seaName: "Caribbean Sea",
            replacesUserReferences: [UUID().uuidString]
        )
        let result = try CatalogPromotionSwap.applyDiveSites(references: [reference], modelContext: context)
        #expect(result.replacedCount == 0)
        #expect(try context.fetch(FetchDescriptor<DiveSite>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<UserDiveSite>()).isEmpty)
    }

    @Test func promotionJSON_decodesTheSwapLinkWhenPresent() throws {
        let marine = try JSONDecoder().decode(
            MarineLifeDTO.self,
            from: Data(
                #"{"uuid":"marine-life-vetted-tang","common_name":"Vetted Tang","replaces_user_references":["user-marine-life-aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"]}"#.utf8
            )
        )
        #expect(marine.replacesUserReferences == ["user-marine-life-aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"])

        let withoutLink = try JSONDecoder().decode(
            [DiveSiteReferenceSnapshot].self,
            from: Data(
                #"[{"id":"pier","name":"Pier","country":"Bonaire","countryCode":"BQ","latitude":12.1,"longitude":-68.2,"maxDepthMeters":8,"entry":"shore","environment":"ocean","topologies":[],"seaName":"Caribbean Sea"}]"#.utf8
            )
        )
        #expect(withoutLink[0].replacesUserReferences == nil)

        let withLink = try JSONDecoder().decode(
            DiveSiteReferenceSnapshot.self,
            from: Data(
                #"{"id":"pier","name":"Pier","country":"Bonaire","countryCode":"BQ","latitude":12.1,"longitude":-68.2,"maxDepthMeters":8,"entry":"shore","environment":"ocean","topologies":[],"seaName":"Caribbean Sea","replacesUserReferences":["550E8400-E29B-41D4-A716-446655440000"]}"#.utf8
            )
        )
        #expect(withLink.replacesUserReferences == ["550E8400-E29B-41D4-A716-446655440000"])
    }
}
