import Foundation

/// Groups dives and snorkels that the viewer can already see when friends recorded the same outing.
///
/// A group is two or more people of the same activity type whose start times chain within
/// 10 minutes. Buddy Feed cards require two or more friends; the viewer’s own log does not create one. A missing site can join one named site. Two different site
/// names stay separate groups, even when a no-site activity sits between them.
enum ActivityGroupMatching: Sendable {
    nonisolated static let startWindow: TimeInterval = 10 * 60
    nonisolated static let viewerOwnerKey = "viewer"

    enum Kind: String, Equatable, Sendable {
        case dive
        case snorkel

        nonisolated var recordedPhrase: String {
            switch self {
            case .dive: "recorded a dive"
            case .snorkel: "recorded a snorkel"
            }
        }
    }

    struct Participant: Equatable, Sendable, Identifiable {
        var id: String
        /// Firestore / local activity id used for opt-out and invites.
        var activityDocumentID: String
        var ownerKey: String
        var displayName: String
        var isViewer: Bool
        var kind: Kind
        var start: Date
        var siteName: String?
        var locationName: String?
        var optedOut: Bool

        nonisolated var rowTitle: String {
            isViewer ? "You" : displayName
        }
    }

    struct ViewerActivity: Equatable, Sendable {
        var id: UUID
        var kind: Kind
        var start: Date
        var siteName: String?
        var locationName: String?
    }

    struct Group: Equatable, Sendable, Identifiable {
        var id: String
        var kind: Kind
        var participants: [Participant]
        var earliestStart: Date
        var siteName: String?
        var locationName: String?
        var headerLine: String

        nonisolated var includesViewer: Bool {
            participants.contains(where: \.isViewer)
        }
    }

    enum FeedEntry: Equatable, Sendable, Identifiable {
        case group(Group)
        case single(String)

        nonisolated var id: String {
            switch self {
            case .group(let group):
                "group-\(group.id)"
            case .single(let activityID):
                "single-\(activityID)"
            }
        }
    }

    nonisolated static func viewerDiveID(_ id: UUID) -> String {
        "viewer-dive-\(id.uuidString)"
    }

    nonisolated static func viewerSnorkelID(_ id: UUID) -> String {
        "viewer-snorkel-\(id.uuidString)"
    }

    nonisolated static func parseViewerDiveID(_ id: String) -> UUID? {
        guard id.hasPrefix("viewer-dive-") else { return nil }
        return UUID(uuidString: String(id.dropFirst("viewer-dive-".count)))
    }

    nonisolated static func parseViewerSnorkelID(_ id: String) -> UUID? {
        guard id.hasPrefix("viewer-snorkel-") else { return nil }
        return UUID(uuidString: String(id.dropFirst("viewer-snorkel-".count)))
    }

    nonisolated static func normalizedSite(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        if collapsed.isEmpty || collapsed == "new dive" || collapsed == "new snorkel" {
            return nil
        }
        return collapsed
    }

    nonisolated static func participants(
        buddyRows: [LogbookBuddyFeedPresentation.Row],
        viewerActivities: [ViewerActivity],
        optedOutIDs: Set<String>
    ) -> [Participant] {
        var result: [Participant] = []
        result.reserveCapacity(buddyRows.count + viewerActivities.count)
        for row in buddyRows {
            guard let start = row.dive.startTime else { continue }
            let documentID = row.dive.id
            result.append(
                Participant(
                    id: row.id,
                    activityDocumentID: documentID,
                    ownerKey: row.friendUID,
                    displayName: displayName(row.friendDisplayName),
                    isViewer: false,
                    kind: row.dive.resolvedActivityKind == .snorkel ? .snorkel : .dive,
                    start: start,
                    siteName: row.dive.siteName,
                    locationName: row.dive.locationName,
                    optedOut: optedOutIDs.contains(documentID) || row.dive.groupMatchOptOut
                )
            )
        }
        for activity in viewerActivities {
            let documentID = activity.id.uuidString
            let listID = activity.kind == .snorkel
                ? viewerSnorkelID(activity.id)
                : viewerDiveID(activity.id)
            result.append(
                Participant(
                    id: listID,
                    activityDocumentID: documentID,
                    ownerKey: viewerOwnerKey,
                    displayName: "You",
                    isViewer: true,
                    kind: activity.kind,
                    start: activity.start,
                    siteName: activity.siteName,
                    locationName: activity.locationName,
                    optedOut: optedOutIDs.contains(documentID)
                )
            )
        }
        return result
    }

    nonisolated static func matchedGroups(from participants: [Participant]) -> [Group] {
        cluster(participants).groups
    }

    /// Newest first. Ungrouped viewer activities are omitted — they stay on Me.
    ///
    /// When **`groupsRequireMultipleFriends`** is true (Buddy Feed), a card appears only when
    /// two or more friends matched. The viewer’s own log does not create that card and is left off it.
    nonisolated static func feed(
        participants: [Participant],
        groupsRequireMultipleFriends: Bool = false
    ) -> [FeedEntry] {
        let clustered = cluster(participants)
        var timed: [(Date, String, FeedEntry)] = []
        timed.reserveCapacity(clustered.groups.count + clustered.singles.count)
        for group in clustered.groups {
            if groupsRequireMultipleFriends {
                let friends = group.participants.filter { !$0.isViewer }
                let friendOwners = Set(friends.map(\.ownerKey))
                if friendOwners.count >= 2 {
                    let friendGroup = makeGroup(friends, kind: group.kind)
                    timed.append((friendGroup.earliestStart, friendGroup.id, .group(friendGroup)))
                } else {
                    for friend in friends {
                        timed.append((friend.start, friend.id, .single(friend.id)))
                    }
                }
            } else {
                timed.append((group.earliestStart, group.id, .group(group)))
            }
        }
        for single in clustered.singles where !single.isViewer {
            timed.append((single.start, single.id, .single(single.id)))
        }
        timed.sort { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 > rhs.0 }
            return lhs.1 < rhs.1
        }
        return timed.map(\.2)
    }

    nonisolated static func displayedCountMakingVisible(
        entries: [FeedEntry],
        activityID: String,
        current: Int
    ) -> Int {
        guard let index = entries.firstIndex(where: { entryContains($0, activityID: activityID) }) else {
            return current
        }
        return max(current, index + 1)
    }

    /// Incoming share conflicts when it would join a group with an activity the recipient already logged.
    nonisolated static func conflictsWithExistingLog(
        incoming: Participant,
        existingViewerActivities: [Participant]
    ) -> Bool {
        matchedGroups(from: existingViewerActivities + [incoming]).contains { group in
            group.participants.contains(where: { $0.id == incoming.id })
                && group.participants.contains(where: \.isViewer)
        }
    }

    nonisolated static func headerLine(
        participants: [Participant],
        kind: Kind
    ) -> String {
        let owners = distinctOwners(participants)
        let phrase = kind.recordedPhrase
        guard let first = owners.first else { return phrase }
        if owners.count <= 1 {
            return "\(ownerLabel(first)) \(phrase)"
        }
        if owners.count == 2 {
            return "\(ownerLabel(first)) and \(ownerLabel(owners[1])) \(phrase)"
        }
        let others = owners.count - 1
        return "\(ownerLabel(first)) and \(others) others \(phrase)"
    }

    nonisolated static func sharedWhenLine(start: Date) -> String {
        start.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Clustering

    private struct ClusterResult {
        var groups: [Group]
        var singles: [Participant]
    }

    private nonisolated static func cluster(_ participants: [Participant]) -> ClusterResult {
        let active = participants.filter { !$0.optedOut }
        var groups: [Group] = []
        var singles: [Participant] = []
        for kind in [Kind.dive, Kind.snorkel] {
            let ofKind = active.filter { $0.kind == kind }
            for members in siteAwareClusters(ofKind) {
                let owners = Set(members.map(\.ownerKey))
                if owners.count >= 2 {
                    groups.append(makeGroup(members, kind: kind))
                } else {
                    singles.append(contentsOf: members)
                }
            }
        }
        return ClusterResult(groups: groups, singles: singles)
    }

    private nonisolated static func siteAwareClusters(_ participants: [Participant]) -> [[Participant]] {
        guard !participants.isEmpty else { return [] }
        let named = participants.filter { normalizedSite($0.siteName) != nil }
        var blanks = participants.filter { normalizedSite($0.siteName) == nil }
        var clusters: [[Participant]] = []
        var namedBySite: [String: [Participant]] = [:]
        for participant in named {
            guard let site = normalizedSite(participant.siteName) else { continue }
            namedBySite[site, default: []].append(participant)
        }
        for members in namedBySite.values {
            clusters.append(contentsOf: timeComponents(members))
        }

        var attached = true
        while attached {
            attached = false
            var stillBlank: [Participant] = []
            for blank in blanks.sorted(by: { $0.start < $1.start }) {
                let matches: [(index: Int, gap: TimeInterval, clusterStart: Date)] = clusters.enumerated().compactMap { index, cluster in
                    let gap = cluster.map { abs($0.start.timeIntervalSince(blank.start)) }.min() ?? .infinity
                    guard gap <= startWindow else { return nil }
                    let clusterStart = cluster.map(\.start).min() ?? blank.start
                    return (index, gap, clusterStart)
                }
                if let best = matches.min(by: { lhs, rhs in
                    if lhs.gap != rhs.gap { return lhs.gap < rhs.gap }
                    return lhs.clusterStart < rhs.clusterStart
                }) {
                    clusters[best.index].append(blank)
                    attached = true
                } else {
                    stillBlank.append(blank)
                }
            }
            blanks = stillBlank
        }

        clusters.append(contentsOf: timeComponents(blanks))
        return clusters
    }

    /// Union anyone whose start is within 10 minutes of someone already reachable.
    private nonisolated static func timeComponents(_ participants: [Participant]) -> [[Participant]] {
        let sorted = participants.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.id < rhs.id
        }
        guard !sorted.isEmpty else { return [] }
        var parent = Array(sorted.indices)
        func find(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        func union(_ lhs: Int, _ rhs: Int) {
            let left = find(lhs)
            let right = find(rhs)
            if left != right { parent[right] = left }
        }
        for index in sorted.indices {
            var next = sorted.index(after: index)
            while next < sorted.endIndex,
                  sorted[next].start.timeIntervalSince(sorted[index].start) <= startWindow {
                union(index, next)
                next = sorted.index(after: next)
            }
        }
        var buckets: [Int: [Participant]] = [:]
        for index in sorted.indices {
            buckets[find(index), default: []].append(sorted[index])
        }
        return Array(buckets.values)
    }

    private nonisolated static func makeGroup(_ members: [Participant], kind: Kind) -> Group {
        let sorted = members.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.id < rhs.id
        }
        let earliest = sorted.map(\.start).min() ?? .distantPast
        let site = sorted.first { normalizedSite($0.siteName) != nil }?.siteName
        let location = sorted.first { normalizedLocation($0.locationName) != nil }?.locationName
        let id = sorted.map(\.id).sorted().joined(separator: "|")
        return Group(
            id: id,
            kind: kind,
            participants: sorted,
            earliestStart: earliest,
            siteName: site.flatMap { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            },
            locationName: normalizedLocation(location),
            headerLine: headerLine(participants: sorted, kind: kind)
        )
    }

    private struct OwnerStamp {
        var key: String
        var name: String
        var isViewer: Bool
        var earliest: Date
    }

    private nonisolated static func distinctOwners(_ participants: [Participant]) -> [OwnerStamp] {
        var byKey: [String: OwnerStamp] = [:]
        for participant in participants {
            if var existing = byKey[participant.ownerKey] {
                if participant.start < existing.earliest {
                    existing.earliest = participant.start
                    existing.name = participant.displayName
                }
                byKey[participant.ownerKey] = existing
            } else {
                byKey[participant.ownerKey] = OwnerStamp(
                    key: participant.ownerKey,
                    name: participant.displayName,
                    isViewer: participant.isViewer,
                    earliest: participant.start
                )
            }
        }
        return byKey.values.sorted { lhs, rhs in
            if lhs.isViewer != rhs.isViewer { return lhs.isViewer }
            if lhs.earliest != rhs.earliest { return lhs.earliest < rhs.earliest }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private nonisolated static func ownerLabel(_ owner: OwnerStamp) -> String {
        if owner.isViewer { return "You" }
        let trimmed = owner.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "A buddy" : trimmed
    }

    private nonisolated static func displayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "A buddy" : trimmed
    }

    private nonisolated static func normalizedLocation(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private nonisolated static func entryContains(_ entry: FeedEntry, activityID: String) -> Bool {
        switch entry {
        case .single(let id):
            return id == activityID
        case .group(let group):
            return group.participants.contains { $0.id == activityID || $0.activityDocumentID == activityID }
        }
    }
}
