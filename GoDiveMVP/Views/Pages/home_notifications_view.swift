import SwiftData
import SwiftUI

/// Home bell → past notifications (buddy connections, shared activities, likes, comments, mentions).
/// Rows push the friend profile, a shared activity, or your own liked/commented/mentioned activity.
struct HomeNotificationsView: View {
    let ownerProfileID: UUID?
    let onOpenFriend: (GoDiveFriendGraphService.FriendEdge) -> Void
    let onOpenActivity: (LogbookBuddyFeedPresentation.Row) -> Void
    let onOpenOwnedActivity: (HomeNotificationsPresentation.OwnedActivityTarget) -> Void
    let onOpenMention: (HomeNotificationsPresentation.MentionTarget) -> Void
    var onOpenTripShareInvite: (HomeNotificationsPresentation.TripShareInviteTarget) -> Void = { _ in }
    var onOpenSharedMediaUploadSettings: (UUID) -> Void = { _ in }

    @Environment(\.modelContext) private var modelContext
    @State private var items: [HomeNotificationsPresentation.Item] = []
    @State private var isLoading = false
    @State private var hasLoadedOnce = false
    /// Last-seen watermark from **before** this visit — used so rows stay unread-styled
    /// until the user leaves (markSeen still clears the bell on open).
    @State private var unreadBaselineAt: Date?
    @State private var didCaptureUnreadBaseline = false
    @State private var activityShareInvites: [ActivityShareInviteMapping.InviteSnapshot] = []
    @State private var activitySharePrompt: ActivityShareInviteMapping.InviteSnapshot?

    var body: some View {
        AppPage(
            title: HomeNotificationsPresentation.pageTitle,
            showsBackButton: true,
            showsBrandWordmark: false,
            scrollContentUnderHeader: true,
            collapsibleInlineTitleHeader: true
        ) {
            HomeNotificationsListContent(
                items: items,
                unreadBaselineAt: unreadBaselineAt,
                isLoading: isLoading && !hasLoadedOnce,
                onOpenFriend: onOpenFriend,
                onOpenActivity: onOpenActivity,
                onOpenOwnedActivity: onOpenOwnedActivity,
                onOpenMention: onOpenMention,
                onOpenTripShareInvite: onOpenTripShareInvite,
                onOpenSharedMediaUploadSettings: onOpenSharedMediaUploadSettings,
                onOpenActivityShareInvite: { inviteID in
                    activitySharePrompt = activityShareInvites.first { $0.inviteID == inviteID }
                },
                onRefresh: { await loadItems() }
            )
        }
        .sheet(item: $activitySharePrompt) { invite in
            ActivityShareInvitePrompt(invite: invite) {
                await acceptActivityShare(invite)
            } onDecline: {
                await declineActivityShare(invite)
            }
            .presentationDetents([.medium])
            .appSheetPresentationChrome()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveSharedMediaUploadFailureBellStore.didChangeNotification
            )
        ) { _ in
            Task { await loadItems() }
        }
        .hidesBottomTabBarWhenPushed()
        .task {
            CrashBreadcrumbTrail.noteScreen("home-notifications")
            await loadItems()
        }
    }

    @MainActor
    private func loadItems() async {
        isLoading = true
        defer { isLoading = false }
        if !didCaptureUnreadBaseline {
            if let ownerProfileID {
                unreadBaselineAt = HomeNotificationsLastSeenStore.lastSeenAt(
                    ownerProfileID: ownerProfileID
                )
            }
            didCaptureUnreadBaseline = true
        }
        async let ownedSocialTask = HomeNotificationsOwnedSocialSync.fetchEvents()
        // Await on the main actor (not `async let`) so `ModelContext` is not sent across isolation.
        let snapshot = await GoDiveSharedDiveProjectionSync.fetchBuddyFeedSnapshot(
            modelContext: modelContext
        )
        async let mentionTask = HomeNotificationsMentionSync.fetchEvents(feedRows: snapshot.rows)
        let ownedSocial = await ownedSocialTask
        let mentions = await mentionTask

        var tripShareInvites: [GoDiveTripShareMapping.InviteSnapshot] = []
        var loadedActivityShareInvites: [ActivityShareInviteMapping.InviteSnapshot] = []
        var localTripIDByInviteID: [String: UUID] = [:]
        if let uid = GoDiveFirestoreUserProfileMapping.loadCachedFirebaseUID(),
           let ownerProfileID,
           let owner = try? modelContext.fetch(
            FetchDescriptor<UserProfile>(predicate: #Predicate { $0.id == ownerProfileID })
           ).first {
            await GoDiveTripShareSync.reconcileIncoming(owner: owner, modelContext: modelContext)
            tripShareInvites = (try? await GoDiveTripShareSync.fetchIncomingInvites(recipientUID: uid)) ?? []
            loadedActivityShareInvites = await ActivityShareInviteSync.fetchIncomingInvites(recipientUID: uid)
            let trips = (try? modelContext.fetch(FetchDescriptor<DiveTrip>()))?
                .filter { $0.ownerProfileID == ownerProfileID } ?? []
            for trip in trips {
                if let inviteID = trip.tripShareInviteID?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !inviteID.isEmpty {
                    localTripIDByInviteID[inviteID] = trip.id
                }
            }
        }

        activityShareInvites = loadedActivityShareInvites
        items = HomeNotificationsPresentation.items(
            friends: snapshot.friends,
            activityRows: snapshot.rows,
            ownedSocialEvents: ownedSocial,
            mentionEvents: mentions,
            tripShareInvites: tripShareInvites,
            activityShareInvites: loadedActivityShareInvites.filter { $0.status == .pending },
            localTripIDByInviteID: localTripIDByInviteID,
            sharedMediaUploadFailures: GoDiveSharedMediaUploadFailureBellStore.records(
                ownerUID: GoDiveFirestoreUserProfileMapping.loadCachedFirebaseUID() ?? ""
            ),
            currentFirebaseUID: GoDiveFirestoreUserProfileMapping.loadCachedFirebaseUID()
        )
        hasLoadedOnce = true
        if let ownerProfileID {
            HomeNotificationsLastSeenStore.markSeen(ownerProfileID: ownerProfileID)
        }
    }

    @MainActor
    private func acceptActivityShare(_ invite: ActivityShareInviteMapping.InviteSnapshot) async -> String? {
        guard let ownerProfileID,
              let owner = try? modelContext.fetch(
                FetchDescriptor<UserProfile>(predicate: #Predicate { $0.id == ownerProfileID })
              ).first
        else { return ActivityShareInviteMapping.acceptFailedMessage }
        do {
            _ = try await ActivityShareInviteSync.accept(
                invite: invite,
                owner: owner,
                modelContext: modelContext
            )
            await loadItems()
            return nil
        } catch ActivityShareInviteMaterializer.Failure.alreadyLogged {
            return ActivityShareInviteMapping.alreadyLoggedMessage
        } catch {
            return ActivityShareInviteMapping.acceptFailedMessage
        }
    }

    @MainActor
    private func declineActivityShare(_ invite: ActivityShareInviteMapping.InviteSnapshot) async {
        try? await ActivityShareInviteSync.decline(inviteID: invite.inviteID)
        await loadItems()
    }
}

private struct HomeNotificationsListContent: View {
    @Environment(\.appScrollUnderHeaderInsets) private var scrollInsets
    @Environment(\.appCollapsibleInlineTitleHeaderScrollOffset) private var collapsibleScrollOffsetHandler

    let items: [HomeNotificationsPresentation.Item]
    let unreadBaselineAt: Date?
    let isLoading: Bool
    let onOpenFriend: (GoDiveFriendGraphService.FriendEdge) -> Void
    let onOpenActivity: (LogbookBuddyFeedPresentation.Row) -> Void
    let onOpenOwnedActivity: (HomeNotificationsPresentation.OwnedActivityTarget) -> Void
    let onOpenMention: (HomeNotificationsPresentation.MentionTarget) -> Void
    let onOpenTripShareInvite: (HomeNotificationsPresentation.TripShareInviteTarget) -> Void
    let onOpenSharedMediaUploadSettings: (UUID) -> Void
    var onOpenActivityShareInvite: (String) -> Void = { _ in }
    let onRefresh: () async -> Void

    private var sections: HomeNotificationsPresentation.Sections {
        HomeNotificationsPresentation.sections(
            items: items,
            lastSeenAt: unreadBaselineAt
        )
    }

    private var topInset: CGFloat {
        scrollInsets?.top ?? AppTheme.Layout.appHeaderClearanceFallback
    }

    private var bottomInset: CGFloat {
        scrollInsets?.bottom ?? AppTheme.Spacing.md
    }

    var body: some View {
        let scroll = ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if isLoading {
                    loadingState
                } else if items.isEmpty {
                    emptyState
                } else {
                    notificationSections
                }
            }
            .padding(.horizontal, AppTheme.Spacing.lg)
            .padding(.top, topInset)
            .padding(.bottom, bottomInset + AppTheme.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .appHidesSystemTopScrollEdge()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea(edges: [.top, .bottom])
        .refreshable { await onRefresh() }
        .accessibilityIdentifier("Home.Notifications.List")

        if let collapsibleScrollOffsetHandler {
            scroll.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { offset, _ in
                collapsibleScrollOffsetHandler(offset)
            }
        } else {
            scroll
        }
    }

    @ViewBuilder
    private var notificationSections: some View {
        let split = sections

        sectionHeader(HomeNotificationsPresentation.newSectionTitle)
            .accessibilityIdentifier("Home.Notifications.NewSection")

        if split.newItems.isEmpty {
            noNewNotificationsPlaceholder
        } else {
            notificationRows(split.newItems, unreadBaselineAt: unreadBaselineAt)
        }

        if !split.older.isEmpty {
            sectionHeader(HomeNotificationsPresentation.olderSectionTitle)
                .padding(.top, AppTheme.Spacing.lg)
                .accessibilityIdentifier("Home.Notifications.OlderSection")

            notificationRows(split.older, unreadBaselineAt: unreadBaselineAt)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.tabUnselected)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, AppTheme.Spacing.sm)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func notificationRows(
        _ rows: [HomeNotificationsPresentation.Item],
        unreadBaselineAt: Date?
    ) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
            HomeNotificationRowView(
                item: item,
                isUnread: HomeNotificationsPresentation.isUnread(
                    itemDate: item.date,
                    lastSeenAt: unreadBaselineAt
                )
            ) {
                open(item)
            }

            if index < rows.count - 1 {
                Divider()
                    .padding(.leading, HomeNotificationRowView.avatarDiameter + AppTheme.Spacing.md)
            }
        }
    }

    private func open(_ item: HomeNotificationsPresentation.Item) {
        switch item.kind {
        case .friendConnected(let friend):
            onOpenFriend(friend)
        case .buddyActivityShared(let row):
            onOpenActivity(row)
        case .buddyActivityTaggedYou(let row):
            onOpenActivity(row)
        case .buddyActivityLiked(let target), .buddyActivityCommented(let target):
            onOpenOwnedActivity(target)
        case .buddyActivityMentioned(let target):
            onOpenMention(target)
        case .tripShareInvite(let target):
            onOpenTripShareInvite(target)
        case .activityShareInvite(let inviteID):
            onOpenActivityShareInvite(inviteID)
        case .sharedMediaUploadFailed(let activityID):
            onOpenSharedMediaUploadSettings(activityID)
        }
    }

    private var loadingState: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            GoDiveRotateLoadingIndicator()
            Text("Loading notifications…")
                .font(.subheadline)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, AppTheme.Spacing.lg * 2)
    }

    private var emptyState: some View {
        VStack(spacing: AppTheme.Spacing.sm) {
            Image(systemName: "bell.slash")
                .font(.title2)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            Text(HomeNotificationsPresentation.emptyStateMessage)
                .font(.subheadline)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, AppTheme.Spacing.lg * 2)
        .padding(.horizontal, AppTheme.Spacing.lg)
    }

    private var noNewNotificationsPlaceholder: some View {
        Text(HomeNotificationsPresentation.noNewNotificationsMessage)
            .font(.subheadline)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, AppTheme.Spacing.sm)
            .accessibilityIdentifier("Home.Notifications.NoNewPlaceholder")
    }
}

private struct HomeNotificationRowView: View {
    static let avatarDiameter: CGFloat = 44

    let item: HomeNotificationsPresentation.Item
    let isUnread: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: AppTheme.Spacing.md) {
                notificationAvatar

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.message)
                        .font(
                            .body.weight(
                                HomeNotificationsPresentation.usesSemiboldTitle(isUnread: isUnread)
                                    ? .semibold
                                    : .regular
                            )
                        )
                        .foregroundStyle(
                            isUnread ? AppTheme.Colors.textPrimary : AppTheme.Colors.secondaryText
                        )
                        .multilineTextAlignment(.leading)
                        .lineLimit(HomeNotificationsPresentation.titleLineLimit)
                        .truncationMode(.tail)

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if let detail = item.detail {
                            Text(detail)
                                .lineLimit(HomeNotificationsPresentation.detailAndTimeLineLimit)
                                .truncationMode(.tail)
                            Text("·")
                        }
                        Text(item.date, format: .relative(presentation: .named))
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(HomeNotificationsPresentation.detailAndTimeLineLimit)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(isUnread ? .semibold : .regular))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .padding(.vertical, AppTheme.Spacing.sm)
            .opacity(HomeNotificationsPresentation.rowOpacity(isUnread: isUnread))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
    }

    @ViewBuilder
    private var notificationAvatar: some View {
        if case .sharedMediaUploadFailed = item.kind {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.accent)
                .frame(width: Self.avatarDiameter, height: Self.avatarDiameter)
                .background(AppTheme.Colors.accent.opacity(0.12), in: Circle())
        } else {
            FriendSharedMapOwnerAvatarView(
                displayName: item.friendDisplayName,
                photoURL: item.friendPhotoURL,
                diameter: Self.avatarDiameter
            )
        }
    }

    private var accessibilityHint: String {
        if case .sharedMediaUploadFailed = item.kind {
            return "Opens activity settings"
        }
        return "Opens the related page"
    }

    private var accessibilityLabel: String {
        let status = isUnread ? "Unread" : "Read"
        if let detail = item.detail {
            return "\(status). \(item.message). \(detail)"
        }
        return "\(status). \(item.message)"
    }
}
