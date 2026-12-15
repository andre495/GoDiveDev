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

/// What's-new copy in ship order. A version with no entry shows nothing.
/// Order is the list below. Versions are not sorted as dotted numbers.
enum ReleaseNotesCatalog: Sendable {
    nonisolated static let orderedNotes: [ReleaseNotes] = [
        ReleaseNotes(
            version: "0.1.1",
            title: "What's new",
            features: [
                ReleaseNoteFeature(
                    name: "Trip snorkels",
                    detail: "Snorkels from a trip’s dates show on that trip with your dives."
                ),
            ]
        ),
        ReleaseNotes(
            version: "0.1.2",
            title: "What's new",
            features: [
                ReleaseNoteFeature(
                    name: "Photo captions",
                    detail: "On iOS 27, a species tagged on a photo or video is written into that item’s Photos caption. Names already on your photos are added too. Other caption text stays."
                ),
            ]
        ),
    ]

    nonisolated static func notes(for marketingVersion: String) -> ReleaseNotes? {
        let version = marketingVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty else { return nil }
        return orderedNotes.first { $0.version == version }
    }
}

struct ReleaseNotesPresentationPage: Equatable, Identifiable, Sendable {
    var releases: [ReleaseNotes]

    var id: String { releases.map(\.version).joined(separator: "|") }
}

enum ReleaseNotesPresentation: Sendable {
    nonisolated static let lastSeenKey = "goDiveLastSeenReleaseNotesVersion"

    /// Notes to show once the main shell is up.
    ///
    /// A brand-new account is marked seen during sign-up and gets nothing.
    /// An existing install sees every noted release after the last one it dismissed, through this version.
    /// Someone who never stored a version, or whose stored version has no notes, sees each noted release through this one.
    nonisolated static func pendingNotes(
        marketingVersion: String,
        lastSeenVersion: String?,
        isNewAccountSetup: Bool
    ) -> ReleaseNotesPresentationPage? {
        if isNewAccountSetup { return nil }
        let current = versionToken(marketingVersion)
        guard !current.isEmpty else { return nil }
        let last = versionToken(lastSeenVersion)
        if last == current { return nil }

        let ordered = ReleaseNotesCatalog.orderedNotes
        let start: Int
        if let seenIndex = ordered.firstIndex(where: { $0.version == last }) {
            start = seenIndex + 1
        } else {
            start = 0
        }
        let end: Int
        if let currentIndex = ordered.firstIndex(where: { $0.version == current }) {
            end = currentIndex + 1
        } else {
            end = ordered.count
        }
        guard start < end else { return nil }
        return ReleaseNotesPresentationPage(releases: Array(ordered[start..<end]))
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
