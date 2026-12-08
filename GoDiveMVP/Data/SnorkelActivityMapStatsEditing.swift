import Foundation

/// Draft load/save for the owner snorkel map stats editor (duration, swim distance, max depth, avg temp).
enum SnorkelActivityMapStatsEditing {

    struct Draft: Equatable, Sendable {
        var durationText: String
        var swimDistanceText: String
        var maxDepthText: String
        var avgTemperatureText: String
    }

    /// Owner snorkel detail shows the map stats ellipsis. Friend-shared panels pass `false` and do not use this.
    static func mapStatsBoxShowsEditButton(isOwnerDetail: Bool) -> Bool {
        isOwnerDetail
    }

    static func loadDraft(
        from activity: SnorkelActivity,
        displayUnits: DiveDisplayUnitSystem
    ) -> Draft {
        Draft(
            durationText: String(activity.durationMinutes),
            swimDistanceText: formatSwimDistanceInput(activity.swimDistanceMeters, displayUnits: displayUnits),
            maxDepthText: formatDepthInput(activity.maxDepthMeters, displayUnits: displayUnits),
            avgTemperatureText: formatTemperatureInput(activity.avgTemperatureCelsius, displayUnits: displayUnits)
        )
    }

    /// Writes display-unit text back to canonical storage (minutes, meters, Celsius).
    /// Blank optional fields clear that value. A blank duration leaves the stored minutes unchanged.
    static func apply(
        _ draft: Draft,
        to activity: SnorkelActivity,
        displayUnits: DiveDisplayUnitSystem
    ) {
        if let minutes = DiveActivityFieldValueParsing.parseInt(draft.durationText) {
            activity.durationMinutes = max(0, minutes)
        }
        activity.swimDistanceMeters = nonNegative(
            DiveActivityFieldValueParsing.parseSwimDistanceMeters(
                draft.swimDistanceText,
                displayUnits: displayUnits
            )
        )
        activity.maxDepthMeters = nonNegative(
            DiveActivityFieldValueParsing.parseDepthMeters(
                draft.maxDepthText,
                displayUnits: displayUnits
            )
        )
        activity.avgTemperatureCelsius = DiveActivityFieldValueParsing.parseWaterTempCelsius(
            draft.avgTemperatureText,
            displayUnits: displayUnits
        )
    }

    // MARK: - Display-unit input (same scale as dive stat editors)

    private static let feetPerMeter = 3.280839895013123
    private static let yardsPerMeter = feetPerMeter / 3.0

    private static func formatDepthInput(_ meters: Double?, displayUnits: DiveDisplayUnitSystem) -> String {
        guard let meters else { return "" }
        switch displayUnits {
        case .metric:
            return String(format: "%.1f", meters)
        case .imperial:
            return String(format: "%.1f", meters * feetPerMeter)
        }
    }

    private static func formatSwimDistanceInput(_ meters: Double?, displayUnits: DiveDisplayUnitSystem) -> String {
        guard let meters else { return "" }
        switch displayUnits {
        case .metric:
            return String(format: "%.1f", meters)
        case .imperial:
            return String(format: "%.1f", meters * yardsPerMeter)
        }
    }

    private static func formatTemperatureInput(_ celsius: Double?, displayUnits: DiveDisplayUnitSystem) -> String {
        guard let celsius else { return "" }
        switch displayUnits {
        case .metric:
            return String(format: "%.1f", celsius)
        case .imperial:
            return String(format: "%.1f", celsius * 9.0 / 5.0 + 32.0)
        }
    }

    private static func nonNegative(_ meters: Double?) -> Double? {
        guard let meters else { return nil }
        return max(0, meters)
    }
}
