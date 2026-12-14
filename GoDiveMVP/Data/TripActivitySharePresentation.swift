import CoreGraphics
import Foundation

/// Per-trip activity sharing (default on) and the trip-page Me / All mixes.
enum TripActivitySharePresentation: Sendable {
    nonisolated static let settingsTitle = "Trip Settings"
    nonisolated static let shareActivitiesTitle = "Share my activities"
    nonisolated static let shareActivitiesInfo =
        "On by default for this trip. GoDive buddies on the trip can see your dives and snorkels from these dates, including photos and videos. Turn this off to keep them off this trip. Notes stay on your log."
    nonisolated static let settingsFooter =
        "This choice is only for this trip. Other trips keep their own setting."
    nonisolated static let myMediaSegmentTitle = "Me"
    nonisolated static let allMediaSegmentTitle = "All"
    nonisolated static let mediaAvatarDiameter: CGFloat = 28
    nonisolated static let ownMediaSharerFallbackName = "You"
    nonisolated static let buddyActivitiesPlaceholder = "No Activities added by Buddies yet."
    nonisolated static let buddyMarineLifePlaceholder = "No Marine Life added by Buddies yet."
    nonisolated static let buddyMediaPlaceholder = "No Media added by Buddies yet."

    /// Activity sharing belongs on shared trips only.
    nonisolated static func showsActivityShareControl(isSharedTrip: Bool) -> Bool {
        isSharedTrip
    }

    /// A trip is shared when a GoDive buddy is on it, the owner has sent a share, or this copy was accepted.
    nonisolated static func isSharedTrip(
        isAcceptedInvitee: Bool,
        sharedWithFriendCount: Int,
        goDiveBuddyCount: Int = 0
    ) -> Bool {
        isAcceptedInvitee || sharedWithFriendCount > 0 || goDiveBuddyCount > 0
    }

    nonisolated static func goDiveBuddyCount(linkedUIDs: [String?]) -> Int {
        linkedUIDs.reduce(into: 0) { count, raw in
            let uid = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !uid.isEmpty { count += 1 }
        }
    }

    /// Firestore key shared by every member’s copy of the trip.
    nonisolated static func canonicalTripID(
        localTripID: UUID,
        sharedTripSourceID: String?
    ) -> String {
        let source = sharedTripSourceID?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !source.isEmpty { return source }
        return localTripID.uuidString
    }

    /// Owner of the canonical shared trip. An accepted copy points at the sharer; the creator points at the signed-in user.
    nonisolated static func sharedTripOwnerUID(
        currentUID: String,
        sharedFromFirebaseUID: String?
    ) -> String {
        let sharer = sharedFromFirebaseUID?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !sharer.isEmpty { return sharer }
        return currentUID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Sharing stays on until the member sets the trip toggle. A missing or zeroed flag from an older install is not an opt-out.
    nonisolated static func effectiveSharesActivities(
        sharesActivities: Bool,
        preferenceConfigured: Bool
    ) -> Bool {
        preferenceConfigured ? sharesActivities : true
    }

    nonisolated static func shouldPublish(
        isSharedTrip: Bool,
        sharesActivities: Bool,
        preferenceConfigured: Bool = true
    ) -> Bool {
        isSharedTrip && effectiveSharesActivities(
            sharesActivities: sharesActivities,
            preferenceConfigured: preferenceConfigured
        )
    }

    /// Parent `shareActivities == false` is an opt-out only when this build understands that document.
    nonisolated static func memberOptedOutOfTripActivities(
        parentExists: Bool,
        parentSchemaVersion: Int?,
        maxParentSchemaVersion: Int,
        shareActivities: Bool?
    ) -> Bool {
        guard parentExists else { return false }
        guard GoDiveDocumentSchemaCompatibility.isReadable(
            schemaVersion: parentSchemaVersion,
            maxSupported: maxParentSchemaVersion
        ) else { return false }
        return shareActivities == false
    }

    struct DivePublishCandidate: Equatable, Sendable {
        var id: UUID
        var start: Date
        /// Trips this dive is already linked to. Empty means it is not on a trip yet.
        var linkedTripIDs: [UUID]
    }

    /// Dives to publish: already linked here (even if the calendar day disagrees), plus in-window dives that are not on another trip.
    nonisolated static func diveIDsToPublish(
        _ dives: [DivePublishCandidate],
        on tripID: UUID,
        tripStart: Date,
        tripEnd: Date,
        calendar: Calendar = .current
    ) -> [UUID] {
        dives.compactMap { dive in
            if dive.linkedTripIDs.contains(tripID) { return dive.id }
            if dive.linkedTripIDs.contains(where: { $0 != tripID }) { return nil }
            return DiveTripDateRange.contains(
                dive.start,
                start: tripStart,
                end: tripEnd,
                calendar: calendar
            ) ? dive.id : nil
        }
    }

    /// Write or delete remote docs when this trip is shared, or when a previous publish must be cleared.
    nonisolated static func shouldSyncRemote(
        isSharedTrip: Bool,
        didPublishTripActivities: Bool
    ) -> Bool {
        isSharedTrip || didPublishTripActivities
    }

    struct MemberSet: Equatable, Sendable {
        var plannedBuddyUIDs: [String]
        var sharedFromFirebaseUID: String?
        var sharedWithFriendUIDs: [String]
        var acceptedFriendUIDs: [String]
        /// UIDs from the owner’s shared-trip doc (owner + everyone the trip was shared with).
        var publishedMemberUIDs: [String] = []
        var currentUID: String?
    }

    /// Other GoDive members of this trip, in first-seen order, excluding the signed-in user.
    nonisolated static func memberUIDs(from members: MemberSet) -> [String] {
        var uids: [String] = []
        var seen = Set<String>()
        let current = members.currentUID?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        func append(_ raw: String?) {
            let uid = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !uid.isEmpty else { return }
            if !current.isEmpty, uid == current { return }
            if seen.insert(uid).inserted {
                uids.append(uid)
            }
        }

        for uid in members.plannedBuddyUIDs { append(uid) }
        append(members.sharedFromFirebaseUID)
        for uid in members.sharedWithFriendUIDs { append(uid) }
        for uid in members.acceptedFriendUIDs { append(uid) }
        for uid in members.publishedMemberUIDs { append(uid) }
        return uids
    }

    nonisolated static func visibleMemberUIDs(
        memberUIDs: [String],
        optedOutUIDs: Set<String>
    ) -> [String] {
        memberUIDs.filter { !optedOutUIDs.contains($0) }
    }

    struct DatedActivity: Equatable, Sendable {
        var id: UUID
        var start: Date
    }

    nonisolated static func idsInTripWindow(
        _ activities: [DatedActivity],
        tripStart: Date,
        tripEnd: Date,
        calendar: Calendar = .current
    ) -> [UUID] {
        activities.compactMap { activity in
            DiveTripDateRange.contains(
                activity.start,
                start: tripStart,
                end: tripEnd,
                calendar: calendar
            ) ? activity.id : nil
        }
    }

    /// Trip-share projections include media and omit notes.
    nonisolated static func shareOptions() -> GoDiveSharedDiveProjectionMapping.ShareOptions {
        GoDiveSharedDiveProjectionMapping.ShareOptions(
            includeNotes: false,
            notesText: nil,
            includeMedia: true,
            selectedMediaIDs: [],
            restrictsMediaToExplicitSelection: false
        )
    }

    struct OwnSnorkelRow: Identifiable, Equatable, Sendable {
        var id: UUID
        var siteName: String?
        var startTime: Date
    }

    nonisolated static func ownSnorkelRows(
        from activities: [DatedActivity],
        siteNameByID: [UUID: String],
        tripStart: Date,
        tripEnd: Date,
        calendar: Calendar = .current
    ) -> [OwnSnorkelRow] {
        idsInTripWindow(activities, tripStart: tripStart, tripEnd: tripEnd, calendar: calendar)
            .map { id in
                let start = activities.first(where: { $0.id == id })?.start ?? tripStart
                return OwnSnorkelRow(
                    id: id,
                    siteName: siteNameByID[id],
                    startTime: start
                )
            }
            .sorted { lhs, rhs in
                if lhs.startTime != rhs.startTime { return lhs.startTime > rhs.startTime }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    nonisolated static func ownSnorkelSubtitle(siteName: String?, startTime: Date) -> String {
        var parts: [String] = []
        if let site = siteName?.trimmingCharacters(in: .whitespacesAndNewlines), !site.isEmpty {
            parts.append(site)
        }
        parts.append(
            startTime.formatted(.dateTime.month(.abbreviated).day().year())
        )
        return parts.joined(separator: " · ")
    }

    /// Person shown on an All card: you, or a buddy who shared the activity.
    struct TripAllSharerBadge: Equatable, Identifiable, Sendable {
        var id: String
        var displayName: String
        var photoURL: String?
        var isViewer: Bool
    }

    struct MediaGridItem: Identifiable, Equatable, Sendable {
        var id: String
        var isOwnMedia: Bool
        var ownMediaID: UUID?
        var buddyFriendUID: String?
        var buddyActivityID: String?
        var thumbnailURL: String?
        var contentURL: String?
        var isVideo: Bool
        var sharerDisplayName: String
        var sharerPhotoURL: String?
    }

    nonisolated static func allMediaItems(
        ownMediaIDs: [UUID],
        ownDisplayName: String,
        buddyRows: [LogbookBuddyFeedPresentation.Row]
    ) -> [MediaGridItem] {
        let ownName = {
            let trimmed = ownDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? ownMediaSharerFallbackName : trimmed
        }()
        var items: [MediaGridItem] = ownMediaIDs.map { id in
            MediaGridItem(
                id: "own-\(id.uuidString)",
                isOwnMedia: true,
                ownMediaID: id,
                buddyFriendUID: nil,
                buddyActivityID: nil,
                thumbnailURL: nil,
                contentURL: nil,
                isVideo: false,
                sharerDisplayName: ownName,
                sharerPhotoURL: nil
            )
        }
        for row in buddyRows {
            let media = FriendSharedMediaPresentation.displayItems(for: row.dive)
            for item in media {
                items.append(
                    MediaGridItem(
                        id: "\(row.friendUID)-\(row.dive.id)-\(item.mediaID)",
                        isOwnMedia: false,
                        ownMediaID: nil,
                        buddyFriendUID: row.friendUID,
                        buddyActivityID: row.dive.id,
                        thumbnailURL: item.thumbnailURL,
                        contentURL: item.contentURL,
                        isVideo: item.kind == .video,
                        sharerDisplayName: row.friendDisplayName,
                        sharerPhotoURL: row.friendPhotoURL
                    )
                )
            }
        }
        return items
    }

    /// Activities beside the Trip Activities title. Me is your dives and snorkels; All adds buddy activities.
    nonisolated static func visibleActivityCount(
        scope: TripActivitiesFeedScope,
        isSharedTrip: Bool,
        ownDiveCount: Int,
        ownSnorkelCount: Int,
        buddyActivityCount: Int
    ) -> Int {
        let own = max(ownDiveCount, 0) + max(ownSnorkelCount, 0)
        guard isSharedTrip, scope == .all else { return own }
        return own + max(buddyActivityCount, 0)
    }

    /// Media items beside the Media title. Me is your photos and videos; All adds buddy media.
    nonisolated static func visibleMediaCount(
        scope: TripMediaFeedScope,
        isSharedTrip: Bool,
        ownMediaCount: Int,
        buddyRows: [LogbookBuddyFeedPresentation.Row]
    ) -> Int {
        let own = max(ownMediaCount, 0)
        guard isSharedTrip, scope == .allMedia else { return own }
        let buddy = buddyRows.reduce(0) { partial, row in
            partial + FriendSharedMediaPresentation.displayItems(for: row.dive).count
        }
        return own + buddy
    }
}

enum TripActivitiesFeedScope: String, CaseIterable, Identifiable, Sendable {
    case me
    case all

    /// Trip Me / All pages open on Me.
    nonisolated static let defaultScope: Self = .me

    var id: String { rawValue }

    var segmentTitle: String {
        switch self {
        case .me: "Me"
        case .all: "All"
        }
    }

    var systemImage: String {
        switch self {
        case .me: "book.closed.fill"
        case .all: "person.2.fill"
        }
    }

    var accessibilityLabel: String { segmentTitle }
}

enum TripMediaFeedScope: String, CaseIterable, Identifiable, Sendable {
    case myMedia
    case allMedia

    /// Trip Me / All pages open on Me.
    nonisolated static let defaultScope: Self = .myMedia

    var id: String { rawValue }

    var segmentTitle: String {
        switch self {
        case .myMedia: TripActivitySharePresentation.myMediaSegmentTitle
        case .allMedia: TripActivitySharePresentation.allMediaSegmentTitle
        }
    }

    var systemImage: String {
        switch self {
        case .myMedia: "book.closed.fill"
        case .allMedia: "person.2.fill"
        }
    }

    var accessibilityLabel: String { segmentTitle }
}
