import Foundation

/// Debug launch hook so a device build can show What's new and the custom site/species
/// catch-up again without deleting the app.
///
/// Pass `-GoDiveReplayOneTimeSheets` on launch. What's new shows only the current
/// noted release. The catch-up flag is cleared so that sheet can follow it.
enum GoDiveOneTimeSheetReplay: Sendable {
    nonisolated static let launchArgument = "-GoDiveReplayOneTimeSheets"

    nonisolated static func applyIfRequested() {
        applyIfRequested(
            arguments: ProcessInfo.processInfo.arguments,
            defaults: .standard,
            notedVersions: ReleaseNotesCatalog.orderedNotes.map(\.version),
            marketingVersion: SettingsPresentation.VersionFooter.marketingVersion()
        )
    }

    nonisolated static func applyIfRequested(
        arguments: [String],
        defaults: UserDefaults,
        notedVersions: [String],
        marketingVersion: String
    ) {
        guard arguments.contains(launchArgument) else { return }
        if let previous = previousNotedVersion(before: marketingVersion, notedVersions: notedVersions) {
            defaults.set(previous, forKey: ReleaseNotesPresentation.lastSeenKey)
        } else {
            defaults.removeObject(forKey: ReleaseNotesPresentation.lastSeenKey)
        }
        defaults.removeObject(forKey: CatalogSubmissionCatchUp.completedKey)
    }

    nonisolated static func previousNotedVersion(
        before marketingVersion: String,
        notedVersions: [String]
    ) -> String? {
        let version = marketingVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = notedVersions.firstIndex(of: version), index > 0 else { return nil }
        return notedVersions[index - 1]
    }
}
