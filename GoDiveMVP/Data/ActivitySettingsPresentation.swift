import Foundation

/// Copy for per-activity **Activity Settings** (buddy sharing + delete).
enum ActivitySettingsPresentation: Sendable {
    static let pageTitle = "Activity Settings"

    static func deleteButtonTitle(activityKind: FriendSharedActivityKind) -> String {
        switch activityKind {
        case .scubaDive:
            return "Delete dive"
        case .snorkel:
            return "Delete snorkel"
        }
    }

    static func deleteConfirmationTitle(activityKind: FriendSharedActivityKind) -> String {
        switch activityKind {
        case .scubaDive:
            return "Delete dive?"
        case .snorkel:
            return "Delete snorkel?"
        }
    }

    static let deleteConfirmationMessage =
        "This permanently removes the activity from your log, including tags, buddies, marine life sightings, and any friend-shared copies. This cannot be undone."

    static func deleteProgressAccessibilityLabel(activityKind: FriendSharedActivityKind) -> String {
        switch activityKind {
        case .scubaDive:
            return "Deleting dive"
        case .snorkel:
            return "Deleting snorkel"
        }
    }

    static let deleteFailedAlertTitle = "Could not delete activity"

    /// Read-only origin of the activity (moved off the tank tab).
    static let sourceImportSectionTitle = "Source & import"

    struct SourceImportRow: Sendable, Equatable, Identifiable {
        let id: String
        let label: String
        let value: String
    }

    static func sourceImportRows(
        source: DiveSource,
        sourceDiveId: String?,
        rawImportVersion: String?
    ) -> [SourceImportRow] {
        [
            SourceImportRow(
                id: DiveActivityEditableFieldID.source.rawValue,
                label: DiveActivityEditableCatalog.label(for: .source),
                value: source.rawValue
            ),
            SourceImportRow(
                id: DiveActivityEditableFieldID.sourceDiveId.rawValue,
                label: DiveActivityEditableCatalog.label(for: .sourceDiveId),
                value: nonEmpty(sourceDiveId) ?? "—"
            ),
            SourceImportRow(
                id: DiveActivityEditableFieldID.rawImportVersion.rawValue,
                label: DiveActivityEditableCatalog.label(for: .rawImportVersion),
                value: nonEmpty(rawImportVersion) ?? "—"
            ),
        ]
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
