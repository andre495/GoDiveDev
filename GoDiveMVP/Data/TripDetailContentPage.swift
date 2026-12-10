import Foundation
import SwiftUI

/// Horizontal pager pages on **`TripDetailView`** (below the static title block).
enum TripDetailContentPage: Hashable, Sendable, Identifiable {
    case plannedSites
    case buddies
    case stats
    case marineLife
    /// This trip’s activities — Me, or buddies who are sharing.
    case tripActivities
    case media

    var id: Self { self }
}

enum TripDetailContentPagerPresentation: Sendable {

    /// **`false`** before the trip start day — planned sites + buddies only.
    nonisolated static func pages(hasStarted: Bool) -> [TripDetailContentPage] {
        if hasStarted {
            [.stats, .tripActivities, .marineLife, .media, .buddies]
        } else {
            [.plannedSites, .buddies]
        }
    }

    nonisolated static func pageCount(hasStarted: Bool) -> Int {
        pages(hasStarted: hasStarted).count
    }

    nonisolated static func defaultPage(hasStarted: Bool) -> TripDetailContentPage {
        pages(hasStarted: hasStarted).first ?? .stats
    }

    nonisolated static func resolvedInitialPage(
        hasStarted: Bool,
        requested: TripDetailContentPage?
    ) -> TripDetailContentPage {
        let available = pages(hasStarted: hasStarted)
        if let requested, available.contains(requested) {
            return requested
        }
        return defaultPage(hasStarted: hasStarted)
    }

    nonisolated static func accessibilityIdentifier(for page: TripDetailContentPage) -> String {
        switch page {
        case .plannedSites: "TripDetail.ContentPager.PlannedSites"
        case .buddies: "TripDetail.ContentPager.Buddies"
        case .stats: "TripDetail.ContentPager.Stats"
        case .marineLife: "TripDetail.ContentPager.MarineLife"
        case .tripActivities: "TripDetail.ContentPager.TripActivities"
        case .media: "TripDetail.ContentPager.Media"
        }
    }

    /// Pages that fit without a vertical **`ScrollView`** wrapper (fixed-height or full-bleed content).
    nonisolated static func usesStaticPagerLayout(for page: TripDetailContentPage) -> Bool {
        switch page {
        case .stats:
            true
        case .plannedSites, .buddies, .marineLife, .tripActivities, .media:
            false
        }
    }

    /// Vertical placement of static pager content within the area above **`bottomScrollInset`**.
    nonisolated static func staticPagerContentAlignment(for page: TripDetailContentPage) -> Alignment {
        switch page {
        case .stats:
            // Top-align so the in-page title sits with the tiles (same chrome as other blue sheets).
            return .top
        case .media, .plannedSites, .buddies, .marineLife, .tripActivities:
            return .top
        }
    }

    /// In-page title above each page’s body.
    nonisolated static func pageSubtitle(for page: TripDetailContentPage) -> String {
        switch page {
        case .plannedSites:
            return "Planned Dive Sites"
        case .buddies:
            return "Dive Buddies"
        case .stats:
            return "Trip Stats"
        case .marineLife:
            return "Marine Life"
        case .tripActivities:
            return "Trip Activities"
        case .media:
            return "Media"
        }
    }

    /// Trip Activities, Marine Life, and Media show a right-aligned total beside the title.
    nonisolated static func showsPageTotal(for page: TripDetailContentPage) -> Bool {
        switch page {
        case .tripActivities, .marineLife, .media:
            true
        case .plannedSites, .buddies, .stats:
            false
        }
    }

    nonisolated static func pageTotalAccessibilityIdentifier(for page: TripDetailContentPage) -> String {
        switch page {
        case .tripActivities:
            "TripDetail.TripActivities.Total"
        case .marineLife:
            "TripDetail.MarineLife.Total"
        case .media:
            "TripDetail.Media.Total"
        case .plannedSites, .buddies, .stats:
            ""
        }
    }

    /// VoiceOver label for the title total. Species stays the same in singular and plural.
    nonisolated static func pageTotalAccessibilityLabel(
        for page: TripDetailContentPage,
        count: Int
    ) -> String {
        switch page {
        case .tripActivities:
            count == 1 ? "1 activity" : "\(count) activities"
        case .marineLife:
            count == 1 ? "1 species" : "\(count) species"
        case .media:
            count == 1 ? "1 item" : "\(count) items"
        case .plannedSites, .buddies, .stats:
            "\(count)"
        }
    }

    nonisolated static func pageSubtitleAccessibilityIdentifier(for page: TripDetailContentPage) -> String {
        switch page {
        case .plannedSites:
            return "TripDetail.PlannedSites.Subtitle"
        case .buddies:
            return "TripDetail.Buddies.Subtitle"
        case .stats:
            return "TripDetail.Stats.Subtitle"
        case .marineLife:
            return "TripDetail.MarineLife.Subtitle"
        case .tripActivities:
            return "TripDetail.TripActivities.Subtitle"
        case .media:
            return "TripDetail.Media.Subtitle"
        }
    }

    nonisolated static func pagerPageLayout(for page: TripDetailContentPage) -> BlueSheetDetailPagerPageLayout {
        BlueSheetDetailPagerPageLayout(
            usesStaticLayout: usesStaticPagerLayout(for: page),
            staticContentAlignment: staticPagerContentAlignment(for: page),
            scrollBottomInsetExtra: usesStaticPagerLayout(for: page)
                ? 0
                : BlueSheetDetailPagerPresentation.tripScrollBottomInsetExtra,
            accessibilityLabel: pageSubtitle(for: page),
            accessibilityIdentifier: accessibilityIdentifier(for: page)
        )
    }
}
