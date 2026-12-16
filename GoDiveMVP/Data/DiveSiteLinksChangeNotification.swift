import Foundation

extension Notification.Name {
    /// Posted after an activity name or dive ↔ site link changes (name edit, import reuse, duplicate site consolidation).
    nonisolated static let diveSiteLinksDidChange = Notification.Name("GoDive.diveSiteLinksDidChange")
}

enum DiveSiteLinksChangeNotification {
    nonisolated static func post() {
        NotificationCenter.default.post(name: .diveSiteLinksDidChange, object: nil)
    }
}
