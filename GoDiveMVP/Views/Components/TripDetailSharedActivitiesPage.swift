import SwiftUI

/// Trip activities: Me, or All (you plus buddies who are sharing).
struct TripDetailSharedActivitiesPage: View {
    @Binding var scope: TripActivitiesFeedScope
    let linkedDiveRows: [DiveLogbookRowDisplayData]
    let ownSnorkelRows: [TripActivitySharePresentation.OwnSnorkelRow]
    let buddyRows: [LogbookBuddyFeedPresentation.Row]
    let isLoadingBuddies: Bool
    var isSharedTrip: Bool = false
    var ownerDisplayName: String = TripActivitySharePresentation.ownMediaSharerFallbackName
    var ownerProfilePhoto: Data? = nil
    let onOpenDive: (UUID) -> Void
    let onOpenSnorkel: (UUID) -> Void
    let onOpenBuddy: (LogbookBuddyFeedPresentation.Row) -> Void

    @State private var groupOptOutRevision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            if isSharedTrip {
            TripDetailSegmentToggle(
                accessibilityLabel: "Trip activities",
                accessibilityIdentifier: "TripDetail.Activities.Scope",
                segments: TripActivitiesFeedScope.allCases.map { scope in
                    .init(
                        id: scope.rawValue,
                        title: scope.segmentTitle,
                        systemImage: scope.systemImage,
                        accessibilityIdentifier: "TripDetail.Activities.Scope.\(scope.rawValue)"
                    )
                },
                selectedID: scope.rawValue,
                onSelect: { id in
                    if let next = TripActivitiesFeedScope(rawValue: id) {
                        scope = next
                    }
                }
            )
            }

            if isSharedTrip, scope == .all {
                allContent
            } else {
                meContent
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var buddyRowsByID: [String: LogbookBuddyFeedPresentation.Row] {
        Dictionary(uniqueKeysWithValues: buddyRows.map { ($0.id, $0) })
    }

    private var viewerBadge: TripActivitySharePresentation.TripAllSharerBadge {
        let trimmed = ownerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return TripActivitySharePresentation.TripAllSharerBadge(
            id: "viewer",
            displayName: trimmed.isEmpty ? TripActivitySharePresentation.ownMediaSharerFallbackName : trimmed,
            photoURL: nil,
            isViewer: true
        )
    }

    private var allEntries: [ActivityGroupMatching.FeedEntry] {
        let _ = groupOptOutRevision
        let viewerDives = linkedDiveRows.map {
            ActivityGroupMatching.ViewerActivity(
                id: $0.id,
                kind: $0.activityKind == .snorkel ? .snorkel : .dive,
                start: $0.startTime,
                siteName: $0.displayName,
                locationName: nil
            )
        }
        let viewerSnorkels = ownSnorkelRows.map {
            ActivityGroupMatching.ViewerActivity(
                id: $0.id,
                kind: .snorkel,
                start: $0.startTime,
                siteName: $0.siteName,
                locationName: nil
            )
        }
        let grouped = ActivityGroupMatching.feed(
            participants: ActivityGroupMatching.participants(
                buddyRows: buddyRows,
                viewerActivities: viewerDives + viewerSnorkels,
                optedOutIDs: ActivityGroupOptOutStore.ids()
            )
        )
        let viewerIDsInGroups = Set(
            grouped.flatMap { entry -> [String] in
                guard case .group(let group) = entry else { return [] }
                return group.participants.filter(\.isViewer).map(\.id)
            }
        )
        var timed: [(Date, String, ActivityGroupMatching.FeedEntry)] = grouped.map { entry in
            switch entry {
            case .group(let group):
                return (group.earliestStart, entry.id, entry)
            case .single(let id):
                return (buddyRowsByID[id]?.dive.startTime ?? .distantPast, entry.id, entry)
            }
        }
        for row in linkedDiveRows {
            let id = ActivityGroupMatching.viewerDiveID(row.id)
            guard !viewerIDsInGroups.contains(id) else { continue }
            timed.append((row.startTime, id, .single(id)))
        }
        for row in ownSnorkelRows {
            let id = ActivityGroupMatching.viewerSnorkelID(row.id)
            guard !viewerIDsInGroups.contains(id) else { continue }
            timed.append((row.startTime, id, .single(id)))
        }
        timed.sort { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 > rhs.0 }
            return lhs.1 < rhs.1
        }
        return timed.map(\.2)
    }

    private func cornerSharers(for group: ActivityGroupMatching.Group) -> [TripActivitySharePresentation.TripAllSharerBadge] {
        var badges: [TripActivitySharePresentation.TripAllSharerBadge] = []
        var seen = Set<String>()
        let ordered = group.participants.sorted { lhs, rhs in
            if lhs.isViewer != rhs.isViewer { return lhs.isViewer }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
        for participant in ordered {
            let id = participant.isViewer ? viewerBadge.id : participant.ownerKey
            guard seen.insert(id).inserted else { continue }
            if participant.isViewer {
                badges.append(viewerBadge)
            } else {
                let photo = buddyRows.first { $0.friendUID == participant.ownerKey }?.friendPhotoURL
                badges.append(
                    TripActivitySharePresentation.TripAllSharerBadge(
                        id: id,
                        displayName: participant.displayName,
                        photoURL: photo,
                        isViewer: false
                    )
                )
            }
        }
        return badges
    }

    @ViewBuilder
    private var allContent: some View {
        if isLoadingBuddies, buddyRows.isEmpty, linkedDiveRows.isEmpty, ownSnorkelRows.isEmpty {
            HStack(spacing: AppTheme.Spacing.sm) {
                GoDiveRotateLoadingIndicator()
                Text(TripDetailBuddyActivitiesPresentation.loadingMessage)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .accessibilityIdentifier("TripDetail.Activities.All.Loading")
        } else if buddyRows.isEmpty {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                if !linkedDiveRows.isEmpty || !ownSnorkelRows.isEmpty {
                    ownAllRows
                }
                if !isLoadingBuddies {
                    TripBuddyContributionPlaceholder(
                        message: TripActivitySharePresentation.buddyActivitiesPlaceholder,
                        accessibilityIdentifier: "TripDetail.Activities.All.BuddyEmpty"
                    )
                }
            }
        } else {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                ForEach(allEntries) { entry in
                    allEntry(entry)
                }
            }
            .accessibilityIdentifier("TripDetail.Activities.All.List")
        }
    }

    @ViewBuilder
    private func allEntry(_ entry: ActivityGroupMatching.FeedEntry) -> some View {
        switch entry {
        case .group(let group):
            ActivityGroupCardView(
                group: group,
                onOpen: openGroupedParticipant,
                onLeave: { leave(group) },
                cornerSharers: cornerSharers(for: group),
                viewerProfilePhoto: ownerProfilePhoto
            )
        case .single(let id):
            if let diveID = ActivityGroupMatching.parseViewerDiveID(id),
               let row = linkedDiveRows.first(where: { $0.id == diveID }) {
                Button {
                    onOpenDive(diveID)
                } label: {
                    ownDiveAllRow(row)
                }
                .buttonStyle(.plain)
            } else if let snorkelID = ActivityGroupMatching.parseViewerSnorkelID(id),
                      let row = ownSnorkelRows.first(where: { $0.id == snorkelID }) {
                Button {
                    onOpenSnorkel(snorkelID)
                } label: {
                    ownSnorkelRow(row, showsCornerAvatar: true)
                }
                .buttonStyle(.plain)
            } else if let row = buddyRowsByID[id] {
                Button {
                    onOpenBuddy(row)
                } label: {
                    TripDetailBuddyActivityRow(row: row, usesCornerAvatar: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func openGroupedParticipant(_ participant: ActivityGroupMatching.Participant) {
        if let diveID = ActivityGroupMatching.parseViewerDiveID(participant.id) {
            onOpenDive(diveID)
        } else if let snorkelID = ActivityGroupMatching.parseViewerSnorkelID(participant.id) {
            onOpenSnorkel(snorkelID)
        } else if let row = buddyRowsByID[participant.id] {
            onOpenBuddy(row)
        }
    }

    private func leave(_ group: ActivityGroupMatching.Group) {
        let ids = group.participants.filter(\.isViewer).map(\.activityDocumentID)
        ActivityGroupOptOutStore.leave(activityIDs: ids)
        groupOptOutRevision += 1
        let ownerUID = GoDiveFirebaseAuthSession.currentFirebaseUID()
        Task {
            await ActivityGroupOptOutSync.publish(activityIDs: ids, ownerUID: ownerUID)
        }
    }

    @ViewBuilder
    private var meContent: some View {
        if linkedDiveRows.isEmpty, ownSnorkelRows.isEmpty {
            Text(DiveTripPresentation.linkedDivesEmptyMessage)
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("TripDetail.Activities.Me.Empty")
        } else {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                if !linkedDiveRows.isEmpty {
                    LinkedDiveLogbookListRows(
                        rows: linkedDiveRows,
                        listAccessibilityIdentifier: "TripDetail.Activities.Me.Dives",
                        onOpenDive: onOpenDive
                    )
                }
                if !ownSnorkelRows.isEmpty {
                    VStack(spacing: AppTheme.Spacing.md) {
                        ForEach(ownSnorkelRows) { row in
                            Button {
                                onOpenSnorkel(row.id)
                            } label: {
                                ownSnorkelRow(row)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("TripDetail.Activities.Me.Snorkel.\(row.id.uuidString)")
                        }
                    }
                }
            }
        }
    }

    private var ownAllRows: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            ForEach(linkedDiveRows) { row in
                Button {
                    onOpenDive(row.id)
                } label: {
                    ownDiveAllRow(row)
                }
                .buttonStyle(.plain)
            }
            ForEach(ownSnorkelRows) { row in
                Button {
                    onOpenSnorkel(row.id)
                } label: {
                    ownSnorkelRow(row, showsCornerAvatar: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func ownDiveAllRow(_ row: DiveLogbookRowDisplayData) -> some View {
        LogbookActivityRow(data: row, reservesCornerAvatar: true)
            .overlay(alignment: .topLeading) {
                TripAllSharerAvatars(
                    badges: [viewerBadge],
                    viewerProfilePhoto: ownerProfilePhoto
                )
                .padding(6)
            }
    }

    private func ownSnorkelRow(
        _ row: TripActivitySharePresentation.OwnSnorkelRow,
        showsCornerAvatar: Bool = false
    ) -> some View {
        HStack(alignment: .center, spacing: AppTheme.Spacing.md) {
            Image(systemName: LogbookActivityRowPresentation.snorkelLeadingSymbolName)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.accent)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Snorkel")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                Text(TripActivitySharePresentation.ownSnorkelSubtitle(
                    siteName: row.siteName,
                    startTime: row.startTime
                ))
                .font(.caption)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, showsCornerAvatar ? TripActivitySharePresentation.mediaAvatarDiameter + 4 : 0)
        .padding(LogbookActivityRowLayout.cardPadding)
        .background {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius, style: .continuous)
                .fill(AppTheme.Colors.surfaceElevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius, style: .continuous)
                .stroke(AppTheme.Colors.tabUnselected.opacity(0.12), lineWidth: 1)
        }
        .overlay(alignment: .topLeading) {
            if showsCornerAvatar {
                TripAllSharerAvatars(
                    badges: [viewerBadge],
                    viewerProfilePhoto: ownerProfilePhoto
                )
                .padding(6)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(TripActivitySharePresentation.ownSnorkelSubtitle(
            siteName: row.siteName,
            startTime: row.startTime
        ))
    }
}

struct TripBuddyContributionPlaceholder: View {
    let message: String
    let accessibilityIdentifier: String

    var body: some View {
        Text(message)
            .font(.body)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(accessibilityIdentifier)
    }
}
