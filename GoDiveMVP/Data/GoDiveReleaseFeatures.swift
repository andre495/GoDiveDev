import Foundation

/// Switches for behavior that is already in the app but waits for a later release.
///
/// Leave a switch off in the release that should not include it. Flip it on in the
/// release that ships it. Do not tie the switch to the version string.
enum GoDiveReleaseFeatures: Sendable {
    /// Species names in the Photos caption. Off for 0.1.1. Turn on in 0.1.2 with the catch-up pass.
    nonisolated static let photosSpeciesCaptionsEnabled = false
}
