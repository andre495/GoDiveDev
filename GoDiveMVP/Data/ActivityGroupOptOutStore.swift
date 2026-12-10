import Foundation

/// Activities the signed-in diver removed from an automatic group. The activity stays in their log.
enum ActivityGroupOptOutStore: Sendable {
    nonisolated static let defaultsKey = "godive.activityGroup.optOutActivityIDs"

    nonisolated static func ids(userDefaults: UserDefaults = .standard) -> Set<String> {
        Set(userDefaults.stringArray(forKey: defaultsKey) ?? [])
    }

    nonisolated static func contains(_ activityID: String, userDefaults: UserDefaults = .standard) -> Bool {
        ids(userDefaults: userDefaults).contains(activityID)
    }

    nonisolated static func leave(activityIDs: [String], userDefaults: UserDefaults = .standard) {
        var next = ids(userDefaults: userDefaults)
        for id in activityIDs {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { next.insert(trimmed) }
        }
        userDefaults.set(Array(next).sorted(), forKey: defaultsKey)
    }

    nonisolated static func applyFirestoreFlag(to fields: inout [String: Any], activityID: String) {
        guard contains(activityID) else { return }
        fields["groupMatchOptOut"] = true
    }
}
