import Foundation
import SwiftData

/// What **Done** on the activity name sheet should do to the open dive or snorkel.
enum ActivitySiteEditChange: Equatable, Sendable {
    /// Typed text could not be stored.
    case unchanged
    /// Name field was cleared. The activity shows its default name.
    case clear
    /// Free-text activity name. Not a linked dive site.
    case rename(String)
    case replace(ManualDiveEntrySiteSelection)
}

/// Reassigns the site on an existing dive or snorkel with the manual-entry picker rules.
enum ActivitySiteEdit {
    nonisolated static let sheetAccessibilityIdentifier = "ActivitySiteEdit.Sheet"
    nonisolated static let cancelAccessibilityIdentifier = "ActivitySiteEdit.Cancel"
    nonisolated static let doneAccessibilityIdentifier = "ActivitySiteEdit.Done"
    nonisolated static let siteSectionAccessibilityPrefix = "ActivitySiteEdit"

    nonisolated static let footerText = "Type a name, choose a dive site, or save a new site. Leave blank to use the default name."

    /// Blank field clears the name and site. Other text that was not chosen or saved becomes the activity name.
    nonisolated static func change(
        confirmed: ManualDiveEntrySiteSelection,
        query: String
    ) -> ActivitySiteEditChange {
        switch confirmed {
        case .none:
            guard let name = DiveSiteFormValidation.sanitizedSiteName(query) else { return .clear }
            return .rename(name)
        case .existingSite, .referenceSite, .userSite, .newSite:
            return .replace(confirmed)
        }
    }

    @MainActor
    static func apply(
        _ change: ActivitySiteEditChange,
        to activity: any DiveSiteLinkableActivity,
        modelContext: ModelContext,
        reference: [DiveSiteReferenceSnapshot]? = nil
    ) throws {
        switch change {
        case .unchanged:
            return
        case .clear:
            activity.diveSiteID = nil
            activity.siteName = nil
        case .rename(let name):
            activity.diveSiteID = nil
            activity.siteName = name
        case .replace(let selection):
            try applyReplacement(
                selection,
                to: activity,
                modelContext: modelContext,
                reference: reference
            )
        }
        try modelContext.save()
        // Logbook rows are a snapshot; without this they keep the previous name until relaunch.
        DiveSiteLinksChangeNotification.post()
    }

    @MainActor
    private static func applyReplacement(
        _ selection: ManualDiveEntrySiteSelection,
        to activity: any DiveSiteLinkableActivity,
        modelContext: ModelContext,
        reference: [DiveSiteReferenceSnapshot]?
    ) throws {
        switch selection {
        case .none:
            return
        case .existingSite(let siteID):
            guard let site = try DiveLinkedSiteResolver.existingCatalogDiveSite(
                id: siteID,
                modelContext: modelContext
            ) else { return }
            DiveActivitySiteAssociation.link(activity, to: site, modelContext: modelContext)
            activity.siteName = storedSiteName(site.siteName)
        case .userSite(let siteID):
            guard let site = try DiveLinkedSiteResolver.existingUserDiveSite(
                id: siteID,
                modelContext: modelContext
            ) else { return }
            DiveActivitySiteAssociation.link(activity, to: site)
            activity.siteName = storedSiteName(site.siteName)
        case .referenceSite(let referenceID):
            guard let site = try DiveActivitySiteAssociation.linkOpenDiveMapReference(
                referenceID: referenceID,
                to: activity,
                modelContext: modelContext,
                reference: reference
            ) else { return }
            activity.siteName = storedSiteName(site.siteName)
        case .newSite(let draft):
            guard let siteName = DiveSiteFormValidation.sanitizedSiteName(draft.siteName) else { return }
            let parsed = DiveSiteFormValidation.parsedCoordinate(
                latitudeText: draft.latitudeText,
                longitudeText: draft.longitudeText
            )
            _ = try DiveActivitySiteAssociation.createSiteAndLink(
                to: activity,
                siteName: siteName,
                country: DiveSiteFormValidation.sanitizedPlaceField(draft.country),
                region: DiveSiteFormValidation.sanitizedPlaceField(draft.region),
                bodyOfWater: DiveSiteFormValidation.sanitizedPlaceField(draft.bodyOfWater),
                latCoords: parsed?.latitude,
                longCoords: parsed?.longitude,
                waterType: draft.waterType,
                id: draft.catalogSubmissionSiteID ?? UUID(),
                modelContext: modelContext,
                persistImmediately: false
            )
            activity.siteName = siteName
        }
    }

    private nonisolated static func storedSiteName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
