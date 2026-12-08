import Foundation

/// Detects the GoDiveMVP process when Xcode is using it as the unit-test host.
///
/// The shared scheme's Test action passes **`-GoDiveUnitTestHost`** and
/// **`GoDiveUnitTestHost=1`** at process start. **`XCTestConfigurationFilePath`** is
/// often injected only after **`GoDiveMVPApp.init`**, which is too late: private
/// CloudKit mirroring has already SIGTRAPed on the simulator. UI-test app launches
/// do not receive the unit-test flag; they use **`-GoDiveUITest`**.
enum GoDiveUnitTestHost: Sendable {
    nonisolated static let launchArgument = "-GoDiveUnitTestHost"
    nonisolated static let launchEnvironmentKey = "GoDiveUnitTestHost"
    nonisolated static let configurationFileEnvironmentKey = "XCTestConfigurationFilePath"

    /// True when this process is the unit-test host.
    ///
    /// Private CloudKit mirroring SIGTRAPs on the simulator
    /// (`NSCloudKitMirroringDelegate`) before XCTest connects. The host must open
    /// stores local-only. A normal app launch does not carry these flags and still
    /// uses private CloudKit.
    nonisolated static func isActive(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if arguments.contains(launchArgument) { return true }
        if environment[launchEnvironmentKey] == "1" { return true }
        if let inserted = environment["DYLD_INSERT_LIBRARIES"],
           inserted.range(of: "XCTest", options: .caseInsensitive) != nil
        {
            return true
        }
        if let raw = environment[configurationFileEnvironmentKey],
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return true
        }
        if let bundle = environment["XCTestBundlePath"],
           !bundle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return true
        }
        return false
    }
}
