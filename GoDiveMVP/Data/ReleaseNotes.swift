import Foundation

struct ReleaseNoteFeature: Equatable, Identifiable, Sendable {
    var name: String
    var detail: String

    var id: String { name }
}

struct ReleaseNotes: Equatable, Identifiable, Sendable {
    var version: String
    var title: String
    var features: [ReleaseNoteFeature]

    var id: String { version }
}

/// What's-new copy for one marketing version. A version with no entry shows nothing.
enum ReleaseNotesCatalog: Sendable {
    nonisolated static func notes(for marketingVersion: String) -> ReleaseNotes? {
        switch marketingVersion {
        case "0.1.1":
            ReleaseNotes(
                version: "0.1.1",
                title: "What's new",
                features: [
                    ReleaseNoteFeature(
                        name: "Trip snorkels",
                        detail: "Snorkels from a trip’s dates show on that trip with your dives."
                    ),
                ]
            )
        case "0.1.2":
            ReleaseNotes(
                version: "0.1.2",
                title: "What's new",
                features: [
                    ReleaseNoteFeature(
                        name: "Photo captions",
                        detail: "On iOS 27, a species tagged on a photo or video is written into that item’s Photos caption. Names already on your photos are added too. Other caption text stays."
                    ),
                ]
            )
        default:
            nil
        }
    }
}

enum ReleaseNotesPresentation: Sendable {
    nonisolated static let lastSeenKey = "goDiveLastSeenReleaseNotesVersion"

    /// Notes to show once the main shell is up.
    ///
    /// A brand-new account is marked seen during sign-up and gets nothing.
    /// An existing install with no stored version, or a stored version that differs, gets this version's notes.
    nonisolated static func pendingNotes(
        marketingVersion: String,
        lastSeenVersion: String?,
        isNewAccountSetup: Bool
    ) -> ReleaseNotes? {
        if isNewAccountSetup { return nil }
        let current = versionToken(marketingVersion)
        guard !current.isEmpty else { return nil }
        if versionToken(lastSeenVersion) == current { return nil }
        return ReleaseNotesCatalog.notes(for: current)
    }

    nonisolated static func markSeen(
        marketingVersion: String,
        defaults: UserDefaults = .standard
    ) {
        let current = versionToken(marketingVersion)
        guard !current.isEmpty else { return }
        defaults.set(current, forKey: lastSeenKey)
    }

    private nonisolated static func versionToken(_ raw: String?) -> String {
        raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
