import Foundation

/// Copy and progress math for the dive **Media** add overlay.
enum DiveMediaImportProgressPresentation: Sendable {
    static func progressFraction(completed: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return Double(min(max(0, completed), total)) / Double(total)
    }

    static func loadingStage(itemIndex: Int, total: Int) -> String {
        "Loading \(itemIndex) of \(total)…"
    }

    static func savingStage(itemIndex: Int, total: Int) -> String {
        "Saving \(itemIndex) of \(total)…"
    }

    static func countLabel(completed: Int, total: Int) -> String {
        "\(min(completed, total)) of \(total) added"
    }

    static func failureMessageWhenNoneSaved(attempted: Int) -> String {
        if attempted == 1 {
            return "Could not add the selected item. Try a different photo or video."
        }
        return "Could not add any of the selected items. Try different photos or videos."
    }

    /// Progress and the "N of M added" line apply when a count is known. A zero total is a text notice.
    static func showsDeterminateProgress(total: Int) -> Bool {
        total > 0
    }

    /// Library scan before any match count exists. A negative total must not draw "0 of 1".
    static func showsIndeterminateProgress(total: Int) -> Bool {
        total < 0
    }

    /// Scan result such as "13 items added": the stage string is the headline, with no fraction.
    static func noticeIsPrimaryMessage(completed: Int, total: Int) -> Bool {
        total == 0 && completed > 0
    }

    static func overlayTitle(total: Int) -> String {
        total > 0 ? "Adding media" : "Media scan"
    }
}

enum DiveMediaImportOverlayState: Equatable {
    case hidden
    case importing(completed: Int, total: Int, stage: String)
    case failed(String)

    var isBlocking: Bool {
        switch self {
        case .hidden: return false
        case .importing, .failed: return true
        }
    }
}
