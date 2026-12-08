import Foundation

/// Parses user-entered quantities for dive field editors (canonical storage units).
enum DiveActivityFieldValueParsing: Sendable {
    private static let feetPerMeter = 3.280839895013123
    /// International yard: three feet. Floating-point division, same scale as **`DiveQuantityFormatting`**.
    private static let yardsPerMeter = feetPerMeter / 3.0
    private static let psiPerBar = 14.5037738007
    private static let poundsPerKilogram = 2.2046226218

    static func parseDouble(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed
            .replacingOccurrences(of: ",", with: ".")
            .filter { "0123456789.-".contains($0) }
        return Double(normalized)
    }

    static func parseInt(_ text: String) -> Int? {
        guard let value = parseDouble(text) else { return nil }
        return Int(value.rounded())
    }

    static func parseDepthMeters(_ text: String, displayUnits: DiveDisplayUnitSystem) -> Double? {
        guard let raw = parseDouble(text) else { return nil }
        switch displayUnits {
        case .metric: return raw
        case .imperial: return raw / feetPerMeter
        }
    }

    /// Swim distance from display units: **m** (metric) or **yd** (imperial) → stored **m**.
    /// Blank text is **`nil`**. Imperial converts with floating-point division by yards per meter.
    static func parseSwimDistanceMeters(_ text: String, displayUnits: DiveDisplayUnitSystem) -> Double? {
        guard let raw = parseDouble(text) else { return nil }
        switch displayUnits {
        case .metric: return raw
        case .imperial: return raw / yardsPerMeter
        }
    }

    static func parsePressurePSI(_ text: String, displayUnits: DiveDisplayUnitSystem) -> Double? {
        guard let raw = parseDouble(text) else { return nil }
        switch displayUnits {
        case .metric: return raw * psiPerBar
        case .imperial: return raw
        }
    }

    static func parseWaterTempCelsius(_ text: String, displayUnits: DiveDisplayUnitSystem) -> Double? {
        guard let raw = parseDouble(text) else { return nil }
        switch displayUnits {
        case .metric: return raw
        case .imperial: return (raw - 32.0) * 5.0 / 9.0
        }
    }

    static func parseAscentRateMetersPerSecond(_ text: String, displayUnits: DiveDisplayUnitSystem) -> Double? {
        guard let raw = parseDouble(text) else { return nil }
        switch displayUnits {
        case .metric: return raw
        case .imperial: return raw / (feetPerMeter * 60.0)
        }
    }

    static func parseDiverWeightKilograms(_ text: String, displayUnits: DiveDisplayUnitSystem) -> Double? {
        guard let raw = parseDouble(text), raw > 0 else { return nil }
        switch displayUnits {
        case .metric: return raw
        case .imperial: return raw / poundsPerKilogram
        }
    }

    static func formatDiverWeightInput(kilograms: Double?, displayUnits: DiveDisplayUnitSystem) -> String {
        guard let kilograms, kilograms > 0 else { return "" }
        switch displayUnits {
        case .metric:
            return String(format: "%.1f", kilograms)
        case .imperial:
            return String(format: "%.1f", kilograms * poundsPerKilogram)
        }
    }

    static func parseSACPSIPerMinute(_ text: String, displayUnits: DiveDisplayUnitSystem) -> Double? {
        guard let raw = parseDouble(text) else { return nil }
        switch displayUnits {
        case .metric: return raw * psiPerBar
        case .imperial: return raw
        }
    }

    static func parseRMVLitersPerMinute(_ text: String, displayUnits: DiveDisplayUnitSystem) -> Double? {
        guard let raw = parseDouble(text) else { return nil }
        let cubicFeetPerLiter = 0.0353146667214888
        switch displayUnits {
        case .metric: return raw
        case .imperial: return raw / cubicFeetPerLiter
        }
    }

    static func parseCoordinate(latitudeText: String, longitudeText: String) -> DiveCoordinate? {
        guard let lat = parseDouble(latitudeText), let lon = parseDouble(longitudeText) else { return nil }
        let candidate = DiveCoordinate(latitude: lat, longitude: lon)
        return DiveMapCoordinateResolver.isUsable(candidate) ? candidate : nil
    }
}
