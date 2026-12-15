import Foundation

enum GarminHistoryImportChoice: String, Equatable, Sendable {
    case all
    case choose
    case none
}

enum GarminHistoryImportStart: Equatable, Sendable {
    case started
    case skipped
    case failed
}

struct GarminHistoryActivity: Equatable, Identifiable, Sendable {
    var summaryId: String
    var activityType: String
    var activityName: String?
    var deviceName: String?
    var startTimeInSeconds: Int

    var id: String { summaryId }

    static func decodedList(from data: [String: Any]) -> [GarminHistoryActivity] {
        let rows: [Any]
        if let list = data["activities"] as? [Any] {
            rows = list
        } else if let list = data["activities"] as? NSArray {
            rows = list.compactMap { $0 }
        } else {
            return []
        }
        let activities = rows.compactMap { item -> GarminHistoryActivity? in
            guard let row = item as? [String: Any] else { return nil }
            return decoded(row)
        }
        return GarminHistoryPresentation.sorted(activities)
    }

    static func decoded(_ row: [String: Any]) -> GarminHistoryActivity? {
        guard let summaryId = row["summaryId"] as? String,
              GarminHistoryPresentation.isSummaryID(summaryId),
              let startTimeInSeconds = integer(row["startTimeInSeconds"]),
              startTimeInSeconds > 0,
              let activityType = row["activityType"] as? String,
              !activityType.isEmpty
        else {
            return nil
        }
        return GarminHistoryActivity(
            summaryId: summaryId,
            activityType: activityType,
            activityName: trimmed(row["activityName"]),
            deviceName: trimmed(row["deviceName"]),
            startTimeInSeconds: startTimeInSeconds
        )
    }

    private static func integer(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? NSNumber { return value.intValue }
        return nil
    }

    private static func trimmed(_ raw: Any?) -> String? {
        guard let text = raw as? String else { return nil }
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }
}

enum GarminHistoryPresentation {
    nonisolated static func isSummaryID(_ value: String) -> Bool {
        guard value.count >= 4, value.count <= 80 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            if scalar.value >= 48 && scalar.value <= 57 { return true }
            if scalar.value >= 65 && scalar.value <= 90 { return true }
            if scalar.value >= 97 && scalar.value <= 122 { return true }
            return scalar == "-" || scalar == "_"
        }
    }

    nonisolated static func kindLabel(activityType: String) -> String {
        let normalized = activityType.uppercased()
        if normalized.contains("SNORKEL") { return "Snorkel" }
        if normalized.contains("APNEA") { return "Apnea" }
        if normalized.contains("SWIM") { return "Swim" }
        return "Dive"
    }

    nonisolated static func rowTitle(activityName: String?, activityType: String) -> String {
        if let activityName, !activityName.isEmpty { return activityName }
        return kindLabel(activityType: activityType)
    }

    nonisolated static func rowSubtitle(
        startTimeInSeconds: Int,
        deviceName: String?,
        timeZone: TimeZone
    ) -> String {
        let when = formattedStart(seconds: startTimeInSeconds, timeZone: timeZone)
        guard let deviceName, !deviceName.isEmpty else { return when }
        return "\(when) · \(deviceName)"
    }

    nonisolated static func sorted(_ activities: [GarminHistoryActivity]) -> [GarminHistoryActivity] {
        activities.sorted { left, right in
            if left.startTimeInSeconds != right.startTimeInSeconds {
                return left.startTimeInSeconds > right.startTimeInSeconds
            }
            return left.summaryId < right.summaryId
        }
    }

    nonisolated static func formattedStart(seconds: Int, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
    }
}
