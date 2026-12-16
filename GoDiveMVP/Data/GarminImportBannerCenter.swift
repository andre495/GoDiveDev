import Foundation
import Observation

struct GarminImportedActivity: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case dive
        case snorkel
    }

    var id: UUID
    var kind: Kind
}

enum GarminImportBannerPhase: Equatable {
    case importing(count: Int)
    case ready(GarminImportedActivity)
}

enum GarminImportBannerPresentation {
    static let openNotification = Notification.Name("GoDiveOpenGarminImportedActivity")
    static let routeUserInfoKey = "route"

    nonisolated static func message(for phase: GarminImportBannerPhase) -> String {
        switch phase {
        case .importing(let count):
            return count == 1 ? "Importing a new activity" : "Importing \(count) new activities"
        case .ready(let activity):
            switch activity.kind {
            case .dive:
                return "New dive ready to view"
            case .snorkel:
                return "New snorkel ready to view"
            }
        }
    }

    nonisolated static func route(for activity: GarminImportedActivity) -> LogbookRoute {
        switch activity.kind {
        case .dive:
            return .diveDetail(activity.id)
        case .snorkel:
            return .snorkelDetail(activity.id)
        }
    }
}

/// Session-only Garmin import banner. Nothing here is stored past this app session.
@MainActor
@Observable
final class GarminImportBannerCenter {
    static let shared = GarminImportBannerCenter()

    private(set) var importingCount = 0
    private var importingDismissed = false
    private var ready: [GarminImportedActivity] = []
    private var dismissedReadyIDs: Set<UUID> = []

    var phase: GarminImportBannerPhase? {
        if importingCount > 0, !importingDismissed {
            return .importing(count: importingCount)
        }
        guard let activity = ready.first else { return nil }
        return .ready(activity)
    }

    func noteImportStarted(fileCount: Int) {
        guard fileCount > 0 else { return }
        importingCount = fileCount
    }

    func noteImportFinished(inserted: [GarminImportedActivity]) {
        importingCount = 0
        importingDismissed = false
        for activity in inserted where !dismissedReadyIDs.contains(activity.id) {
            ready.removeAll { $0.id == activity.id }
            ready.insert(activity, at: 0)
        }
    }

    func dismiss() {
        if importingCount > 0, !importingDismissed {
            importingDismissed = true
            return
        }
        guard let activity = ready.first else { return }
        dismissReady(activity.id)
    }

    func openFront() -> LogbookRoute? {
        guard case .ready(let activity) = phase else { return nil }
        dismissReady(activity.id)
        return GarminImportBannerPresentation.route(for: activity)
    }

    /// Reassign `ready` so the banner view refreshes. In-place `removeAll` does not publish a change.
    private func dismissReady(_ id: UUID) {
        dismissedReadyIDs.insert(id)
        ready = ready.filter { $0.id != id }
    }

    func resetSession() {
        importingCount = 0
        importingDismissed = false
        ready.removeAll()
        dismissedReadyIDs.removeAll()
    }
}
