import Foundation
import SwiftData

/// One-time list of custom sites and species already on this iPhone, offered after What's new.
///
/// New species and sites use the submit toggle on their own forms. This page is only for rows
/// that were already saved. Dismiss or a sent email stores a device-local flag and does not run again.
nonisolated enum CatalogSubmissionCatchUp: Sendable {

    nonisolated static let completedKey = "goDiveCatalogSubmissionCatchUpCompleted"

    nonisolated enum Kind: String, Equatable, Sendable {
        case marineLife
        case diveSite
    }

    nonisolated struct Candidate: Identifiable, Equatable, Sendable {
        var id: String
        var kind: Kind
        var title: String
        var subtitle: String
        var canSubmit: Bool
        var message: GoDiveCatalogSubmission.Message?
    }

    nonisolated struct Page: Identifiable, Equatable, Sendable {
        var items: [Candidate]
        var id: String { "catalog-submission-catch-up" }
    }

    nonisolated static func isCompleted(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: completedKey)
    }

    nonisolated static func markCompleted(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: completedKey)
    }

    /// Shown once, after What's new, when this device still has a custom row and is not in sign-up.
    nonisolated static func shouldPresent(
        isCompleted: Bool,
        isNewAccountSetup: Bool,
        itemCount: Int
    ) -> Bool {
        !isCompleted && !isNewAccountSetup && itemCount > 0
    }

    nonisolated static func selectableIDs(in items: [Candidate]) -> Set<String> {
        Set(items.filter(\.canSubmit).map(\.id))
    }

    nonisolated static func isSelectAllOn(selection: Set<String>, items: [Candidate]) -> Bool {
        let selectable = selectableIDs(in: items)
        return !selectable.isEmpty && selectable.isSubset(of: selection)
    }

    nonisolated static func selectionAfterSelectAllToggle(
        selection: Set<String>,
        items: [Candidate]
    ) -> Set<String> {
        if isSelectAllOn(selection: selection, items: items) { return [] }
        return selectableIDs(in: items)
    }

    nonisolated static func selectionAfterToggle(
        selection: Set<String>,
        id: String,
        items: [Candidate]
    ) -> Set<String> {
        guard items.contains(where: { $0.id == id && $0.canSubmit }) else { return selection }
        var next = selection
        if next.contains(id) {
            next.remove(id)
        } else {
            next.insert(id)
        }
        return next
    }

    nonisolated static func batchMessage(
        selectedIDs: Set<String>,
        items: [Candidate]
    ) -> GoDiveCatalogSubmission.Message? {
        let chosen = items.filter { selectedIDs.contains($0.id) && $0.canSubmit }
        let messages = chosen.compactMap(\.message)
        guard let first = messages.first else { return nil }
        if messages.count == 1 { return first }
        return GoDiveCatalogSubmission.Message(
            recipient: GoDiveCatalogSubmission.reviewInbox,
            subject: "GoDive catalog submission: \(messages.count) items",
            body: messages.map(\.body).joined(separator: "\n\n"),
            attachment: nil
        )
    }

    nonisolated static func marineCandidate(
        uuid: String,
        form: FieldGuideMarineLifeAddPresentation.FormValues
    ) -> Candidate? {
        guard let title = cappedTitle(form.commonName, normalizingSpeciesName: true) else { return nil }
        let message = GoDiveCatalogSubmission.marineLifeMessage(
            form: form,
            attachment: nil,
            reference: uuid
        )
        let subtitle: String
        if message != nil {
            subtitle = "Species"
        } else if GoDiveInputSanitization.sanitizedNotes(form.aboutText) == nil {
            subtitle = "Species · Add a description to submit"
        } else {
            subtitle = "Species · This one cannot be submitted"
        }
        return Candidate(
            id: uuid,
            kind: .marineLife,
            title: title,
            subtitle: subtitle,
            canSubmit: message != nil,
            message: message
        )
    }

    nonisolated static func siteCandidate(
        id: UUID,
        draft: DiveSiteFormDraft
    ) -> Candidate? {
        guard let title = cappedTitle(draft.siteName, normalizingSpeciesName: false) else { return nil }
        let message = GoDiveCatalogSubmission.diveSiteMessage(
            draft: draft,
            attachment: nil,
            reference: id.uuidString
        )
        let subtitle: String
        if message != nil {
            let country = DiveSiteCountryPresentation.canonicalDisplayName(
                for: DiveSiteFormValidation.sanitizedPlaceField(draft.country)
            )
            subtitle = country.isEmpty ? "Dive site" : "Dive site · \(country)"
        } else if DiveSiteFormValidation.parsedCoordinate(
            latitudeText: draft.latitudeText,
            longitudeText: draft.longitudeText
        ) == nil {
            subtitle = "Dive site · Add a location to submit"
        } else {
            subtitle = "Dive site · This one cannot be submitted"
        }
        return Candidate(
            id: id.uuidString.lowercased(),
            kind: .diveSite,
            title: title,
            subtitle: subtitle,
            canSubmit: message != nil,
            message: message
        )
    }

    /// Custom rows only. Catalog snapshots and another profile’s rows are left out.
    nonisolated static func load(
        container: ModelContainer,
        ownerProfileID: UUID?
    ) async -> [Candidate] {
        await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            var items: [Candidate] = []
            var seen: Set<String> = []

            func append(_ candidate: Candidate?) {
                guard let candidate, seen.insert(candidate.id).inserted else { return }
                items.append(candidate)
            }

            let userSpecies = (try? context.fetch(FetchDescriptor<UserMarineLife>())) ?? []
            for species in userSpecies where FieldGuideMarineLifeAddPresentation.isUserCreated(uuid: species.uuid) {
                guard owns(species.ownerProfileID, current: ownerProfileID) else { continue }
                append(marineCandidate(
                    uuid: species.uuid,
                    form: FieldGuideMarineLifeAddPresentation.FormValues(from: species)
                ))
            }

            let legacySpecies = (try? context.fetch(FetchDescriptor<MarineLife>())) ?? []
            for species in legacySpecies where FieldGuideMarineLifeAddPresentation.isUserCreated(uuid: species.uuid) {
                append(marineCandidate(
                    uuid: species.uuid,
                    form: FieldGuideMarineLifeAddPresentation.FormValues(from: species)
                ))
            }

            let userSites = (try? context.fetch(FetchDescriptor<UserDiveSite>())) ?? []
            for site in userSites {
                guard GoDiveCatalogSubmission.offersSubmission(
                    catalogDiveSiteID: site.catalogDiveSiteID,
                    openDiveMapReferenceID: site.openDiveMapReferenceID
                ) else { continue }
                guard owns(site.ownerProfileID, current: ownerProfileID) else { continue }
                append(siteCandidate(id: site.id, draft: DiveSiteFormDraft(from: site)))
            }

            let legacySites = (try? context.fetch(FetchDescriptor<DiveSite>())) ?? []
            for site in legacySites where DiveSiteCatalogMatcher.isUserEditableCatalogSite(site) {
                append(siteCandidate(id: site.id, draft: DiveSiteFormDraft(from: site)))
            }

            return items.sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind == .marineLife }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }.value
    }

    private nonisolated static func owns(_ ownerProfileID: UUID?, current: UUID?) -> Bool {
        if let current {
            return ownerProfileID == current || ownerProfileID == nil
        }
        return ownerProfileID == nil
    }

    private nonisolated static func cappedTitle(_ raw: String, normalizingSpeciesName: Bool) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if normalizingSpeciesName {
            let normalized = MarineLifeCommonNameFormatting.normalized(trimmed)
            guard !normalized.isEmpty else { return nil }
            return normalized
        }
        return DiveSiteFormValidation.sanitizedSiteName(trimmed)
    }
}
