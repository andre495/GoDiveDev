import Foundation

/// Buddy-shared activities that fall inside a trip’s inclusive date window.
enum TripDetailBuddyActivitiesPresentation: Sendable {
    nonisolated static let emptyMessage =
        "No shared buddy activities in these trip dates yet. When GoDive buddies on this trip share dives or snorkels, they show up here."
    nonisolated static let loadingMessage = "Loading buddy activities…"

    /// Firebase UIDs for GoDive friends on the trip (planned roster + shared-trip sharer).
    nonisolated static func friendUIDsOnTrip(
        plannedBuddies: [DiveBuddy],
        sharedFromFirebaseUID: String? = nil
    ) -> [String] {
        var uids: [String] = []
        var seen = Set<String>()
        for buddy in plannedBuddies {
            guard let uid = DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: buddy) else {
                continue
            }
            if seen.insert(uid).inserted {
                uids.append(uid)
            }
        }
        if let sharer = sharedFromFirebaseUID?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !sharer.isEmpty,
           seen.insert(sharer).inserted {
            uids.append(sharer)
        }
        return uids
    }

    /// Trip-scoped rows when this build can read them. A missing parent doc means the previous app; use that friend feed inside the trip dates, with notes removed.
    nonisolated static func activitiesForSharedTrip(
        tripScoped: [GoDiveSharedDiveProjectionMapping.FriendVisibleDive],
        optedOut: Bool,
        parentExists: Bool,
        legacyFriendFeed: [GoDiveSharedDiveProjectionMapping.FriendVisibleDive],
        tripStart: Date,
        tripEnd: Date,
        calendar: Calendar = .current
    ) -> [GoDiveSharedDiveProjectionMapping.FriendVisibleDive] {
        if optedOut { return [] }
        if parentExists || !tripScoped.isEmpty { return tripScoped }
        return legacyFriendFeed.compactMap { dive in
            guard let start = dive.startTime else { return nil }
            guard DiveTripDateRange.contains(
                start,
                start: tripStart,
                end: tripEnd,
                calendar: calendar
            ) else { return nil }
            var copy = dive
            copy.notes = nil
            return copy
        }
    }

    /// Activities already published on this shared trip.
    ///
    /// A second calendar-window pass drops dives a buddy linked to the trip when devices disagree on the day, and drops rows whose start time did not parse. Those rows are how All activities, marine life, and media are filled.
    nonisolated static func rowsForSharedTripPages(
        _ rows: [LogbookBuddyFeedPresentation.Row]
    ) -> [LogbookBuddyFeedPresentation.Row] {
        rows.filter { row in
            !row.dive.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Keeps rows whose activity start falls on an inclusive trip calendar-day range.
    nonisolated static func rowsInTripWindow(
        _ rows: [LogbookBuddyFeedPresentation.Row],
        start: Date,
        end: Date,
        calendar: Calendar = .current
    ) -> [LogbookBuddyFeedPresentation.Row] {
        rows.filter { row in
            guard let startTime = row.dive.startTime else { return false }
            return DiveTripDateRange.contains(
                startTime,
                start: start,
                end: end,
                calendar: calendar
            )
        }
    }

    nonisolated static func subtitleLine(for row: LogbookBuddyFeedPresentation.Row) -> String {
        var parts: [String] = []
        if let site = row.dive.siteName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !site.isEmpty {
            parts.append(site)
        }
        if let start = row.dive.startTime {
            parts.append(
                start.formatted(
                    .dateTime.month(.abbreviated).day().year()
                )
            )
        }
        if parts.isEmpty {
            return row.dive.resolvedActivityKind == .snorkel ? "Snorkel" : "Dive"
        }
        return parts.joined(separator: " · ")
    }
}
