import Foundation

/// How this build reads Firestore documents written by older and newer installs.
///
/// Writers stay additive: keep existing fields and only bump `schemaVersion` for a breaking change.
/// Readers accept a missing version (older app) and every version up through the one this build understands.
/// A higher version is skipped so a newer app’s document is not shown with the wrong meaning.
enum GoDiveDocumentSchemaCompatibility: Sendable {
    nonisolated static func isReadable(schemaVersion: Int?, maxSupported: Int) -> Bool {
        guard let schemaVersion else { return true }
        return schemaVersion <= maxSupported
    }

    /// Firestore may deliver the version as `Int` or `NSNumber`. Missing means an older writer.
    nonisolated static func schemaVersion(
        in data: [String: Any],
        key: String = "schemaVersion"
    ) -> Int? {
        let value = data[key]
        if value == nil || value is NSNull { return nil }
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        return nil
    }
}
