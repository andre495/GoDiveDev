import Foundation

/// Detects the GoDiveMVP process when Xcode is using it as the unit-test host.
///
/// `xcodebuild test` sets **`XCTestConfigurationFilePath`** on that process before
/// **`GoDiveMVPApp`** starts. UI-test launches do not get this variable; they use
/// **`-GoDiveUITest`** instead.
enum GoDiveUnitTestHost: Sendable {
    nonisolated static let configurationFileEnvironmentKey = "XCTestConfigurationFilePath"

    /// True when this process is the unit-test host.
    ///
    /// Private CloudKit mirroring SIGTRAPs on the simulator
    /// (`NSCloudKitMirroringDelegate`) before XCTest connects. The host must open
    /// stores local-only. A normal app launch has no configuration-file path and
    /// still uses private CloudKit.
    nonisolated static func isActive(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        guard let raw = environment[configurationFileEnvironmentKey] else { return false }
        return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
