import Combine
import SwiftData
import SwiftUI

struct LogbookView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.diveDisplayUnitSystem) private var diveDisplayUnitSystem
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AccountSession.self) private var accountSession
    @AppStorage(AppUserSettings.automaticallyRenumberDivesKey) private var automaticallyRenumberDives = true

    /// Always-live owner queries — Logbook is the activity list surface. Cache *build*
    /// stays gated on tab selection (`LogbookRootAppearPresentation`); do not hide the
    /// whole tab behind a lazy `Color.clear` wrapper (iOS 26 TabView black-screen bug).
    @Query private var activities: [DiveActivity]
    @Query private var snorkelActivities: [SnorkelActivity]
    @Query private var ownerTrips: [DiveTrip]
    @Query private var ownedBuddies: [DiveBuddy]

    @State private var diveSiteCatalog: [DiveSite] = []

    @State private var path: [LogbookRoute] = []
    @Binding var pendingRoute: LogbookRoute?
    @State private var logbookDisplayItems: [LogbookListDisplayItem] = []
    @State private var duplicateActivityIds: Set<UUID> = []
    @State private var logbookCacheRefreshGeneration = 0
    @State private var listScrollToTopNonce = 0
    @State private var hasPerformedInitialLogbookCacheBuild = false
    @State private var logbookFeedScope: LogbookFeedScope = .myActivities
    @State private var myActivitiesKindFilter: LogbookMyActivitiesKindFilter = .all
    @State private var buddyFeedAllRows: [LogbookBuddyFeedPresentation.Row] = []
    @State private var buddyFeedDisplayedCount = 0
    @State private var buddyFeedFriends: [GoDiveFriendGraphService.FriendEdge] = []
    @State private var isBuddyFeedLoading = false
    @State private var buddyFeedLoadGeneration = 0
    @State private var pendingActivityShareInvites: [ActivityShareInviteMapping.InviteSnapshot] = []

    private var buddyFeedEntries: [ActivityGroupMatching.FeedEntry] {
        return ActivityGroupMatching.feed(
            participants: buddyFeedGroupingParticipants,
            groupsRequireMultipleFriends: true
        )
    }

    private var buddyFeedVisibleEntries: [ActivityGroupMatching.FeedEntry] {
        Array(buddyFeedEntries.prefix(max(buddyFeedDisplayedCount, 0)))
    }

    private var buddyFeedHasMoreRows: Bool {
        LogbookBuddyFeedPresentation.hasMoreRows(
            totalRowCount: buddyFeedEntries.count,
            displayedCount: buddyFeedDisplayedCount
        )
    }

    private var buddyFeedGroupingParticipants: [ActivityGroupMatching.Participant] {
        let viewer = visibleActivities.map {
            ActivityGroupMatching.ViewerActivity(
                id: $0.id,
                kind: .dive,
                start: $0.startTime,
                siteName: $0.siteName,
                locationName: $0.locationName
            )
        } + visibleSnorkelActivities.map {
            ActivityGroupMatching.ViewerActivity(
                id: $0.id,
                kind: .snorkel,
                start: $0.startTime,
                siteName: $0.siteName,
                locationName: $0.locationName
            )
        }
        return ActivityGroupMatching.participants(
            buddyRows: buddyFeedAllRows,
            viewerActivities: viewer,
            optedOutIDs: ActivityGroupOptOutStore.ids()
        )
    }

    @Environment(RootTabSelectionStore.self) private var rootTabSelection
    /// Local mirror — avoid observing **`RootTabSelectionStore.selected`** in **`body`**.
    @State private var isLogbookTabSelected = false

    private let ownerProfileID: UUID?
    private let logbookTabSelectionGeneration: Int

    private var isLogbookNavigationStackAtRoot: Bool {
        RootStackReturnNavigationPresentation.isStackAtRoot(pathCount: path.count)
    }

    init(
        ownerProfileID: UUID?,
        pendingRoute: Binding<LogbookRoute?> = .constant(nil),
        logbookTabSelectionGeneration: Int = 0
    ) {
        self.ownerProfileID = ownerProfileID
        self.logbookTabSelectionGeneration = logbookTabSelectionGeneration
        _pendingRoute = pendingRoute
        let filterOwnerID = ownerProfileID ?? LogbookView.noOwnerQueryToken
        _activities = Query(
            filter: #Predicate<DiveActivity> { $0.ownerProfileID == filterOwnerID },
            sort: [
                SortDescriptor(\DiveActivity.startTime, order: .reverse),
                SortDescriptor(\DiveActivity.id, order: .forward),
            ]
        )
        _snorkelActivities = Query(
            filter: #Predicate<SnorkelActivity> { $0.ownerProfileID == filterOwnerID },
            sort: [
                SortDescriptor(\SnorkelActivity.startTime, order: .reverse),
                SortDescriptor(\SnorkelActivity.id, order: .forward),
            ]
        )
        _ownerTrips = Query(
            filter: #Predicate<DiveTrip> { $0.ownerProfileID == filterOwnerID },
            sort: [
                SortDescriptor(\DiveTrip.startDate, order: .reverse),
                SortDescriptor(\DiveTrip.id, order: .forward),
            ]
        )
        _ownedBuddies = Query(
            filter: #Predicate<DiveBuddy> { $0.ownerProfileID == filterOwnerID },
            sort: [SortDescriptor(\DiveBuddy.displayName, order: .forward)]
        )
    }

    private var visibleActivities: [DiveActivity] {
        activities
    }

    private var visibleSnorkelActivities: [SnorkelActivity] {
        snorkelActivities
    }

    private var visibleMyActivitiesCount: Int {
        visibleActivities.count + visibleSnorkelActivities.count
    }

    /// Cheap MainActor capture of dive/snorkel seeds (no sort / filter — those run off-main).
    @MainActor
    private func capturedLogbookActivitySeeds() -> [LogbookActivitySnapshotSeed] {
        LogbookActivitySnapshotSeeding.seeds(from: visibleActivities)
            + LogbookActivitySnapshotSeeding.snorkelSeeds(from: visibleSnorkelActivities)
    }

    private var logbookUpcomingTripBanner: LogbookUpcomingTripBannerData? {
        guard LogbookUpcomingTripPresentation.shouldShowInLogbookList(
            isFilteringLogbook: false,
            showsStoredDiveEmptyState: showsStoredDiveEmptyState,
            hasDisplayItems: !logbookDisplayItems.isEmpty
        ) else { return nil }
        return LogbookUpcomingTripPresentation.nearestUpcomingBanner(from: ownerTrips)
    }

    /// No dives left in the store (accounting for optimistic hides before **`@Query`** catches up).
    private var showsStoredDiveEmptyState: Bool {
        visibleMyActivitiesCount == 0
    }

    /// Trip rows / dive ↔ trip links can change without **`activities.count`** changing.
    private var logbookTripGroupingSyncToken: String {
        LogbookTripGroupingSync.syncToken(
            ownerTrips: ownerTrips,
            activities: visibleActivities,
            snorkels: visibleSnorkelActivities
        )
    }

    /// Restarts when a snorkel or trip link appears so in-window snorkels join the current trip.
    private var snorkelTripAutoLinkToken: String {
        let tripPart = ownerTrips
            .map { "\($0.id.uuidString):\($0.activityLinks.count)" }
            .sorted()
            .joined(separator: ",")
        let snorkelPart = visibleSnorkelActivities
            .map(\.id.uuidString)
            .sorted()
            .joined(separator: ",")
        return "\(tripPart)|\(snorkelPart)"
    }

    private func syncSnorkelsOntoStartedTrips() {
        guard let ownerProfileID else { return }
        guard !ownerTrips.isEmpty, !visibleSnorkelActivities.isEmpty else { return }
        _ = try? DiveTripActivityLinking.applyAutoLinkForOwner(
            ownerProfileID: ownerProfileID,
            trips: ownerTrips,
            activities: visibleActivities,
            snorkels: visibleSnorkelActivities,
            modelContext: modelContext
        )
    }

    var body: some View {
        attachLogbookOverviewUIStatePathObserver(
            to: attachLogbookStoreObservers(
                to: attachLogbookNotificationObservers(
                    to:         logbookNavigationStack
                        .navigationInteractivePopGestureForHiddenNavBar()
                        .logbookTabReselectObserver()
                        .task { await refreshActivityShareInvites() }
                        .onReceive(NotificationCenter.default.publisher(for: .activityShareInvitesDidChange)) { _ in
                            Task { await refreshActivityShareInvites() }
                        }
                )
            )
        )
    }

    private func attachLogbookNotificationObservers<Content: View>(to content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .logbookTabReselected)) { _ in
                handleLogbookTabReselect()
            }
            .onReceive(
                NotificationCenter.default
                    .publisher(for: .diveActivityMediaDidChange)
                    .receive(on: RunLoop.main)
            ) { _ in
                handleMediaDidChange()
            }
            .onReceive(
                NotificationCenter.default
                    .publisher(for: .diveTripLogbookGroupingDidChange)
                    .receive(on: RunLoop.main)
            ) { _ in
                handleTripGroupingDidChange()
            }
            .onReceive(
                NotificationCenter.default
                    .publisher(for: .diveSiteLinksDidChange)
                    .receive(on: RunLoop.main)
            ) { _ in
                handleActivitySiteDidChange()
            }
            .onReceive(
                NotificationCenter.default
                    .publisher(for: .goDiveFriendGraphDidChange)
                    .receive(on: RunLoop.main)
            ) { _ in
                refreshBuddyFeedWhenBuddyFeedListVisible()
            }
    }

    private func attachLogbookStoreObservers<Content: View>(to content: Content) -> some View {
        attachLogbookLifecycleObservers(
            to: attachLogbookFeedScopeObservers(
                to: attachLogbookActivitySnapshotObservers(to: content)
            )
        )
    }

    private func attachLogbookActivitySnapshotObservers<Content: View>(to content: Content) -> some View {
        content
            .onAppear {
                // First select often posts selection before Logbook mounts — seed from store.
                isLogbookTabSelected = RootTabSelectionPresentation.localSelectionAfterMount(
                    tab: .logbook,
                    storeSelected: rootTabSelection.selected
                )
                handleLogbookRootAppear()
            }
            .task(id: ownerProfileID) {
                diveSiteCatalog = await DiveSiteCatalogLoader.loadSortedCatalog(modelContext: modelContext)
            }
            .task(id: snorkelTripAutoLinkToken) {
                syncSnorkelsOntoStartedTrips()
            }
            .onChange(of: activities.count) { _, _ in
                handleActivitiesCountChange()
            }
            .onChange(of: snorkelActivities.count) { _, _ in
                handleActivitiesCountChange()
            }
            .onChange(of: logbookTripGroupingSyncToken) { _, _ in
                handleTripGroupingDidChange()
            }
            .onChange(of: diveDisplayUnitSystem) { _, _ in
                scheduleLogbookCacheRefresh()
            }
            .onChange(of: automaticallyRenumberDives) { _, _ in
                scheduleLogbookCacheRefresh()
            }
            .onChange(of: myActivitiesKindFilter) { _, _ in
                scheduleLogbookCacheRefresh()
            }
    }

    private func attachLogbookFeedScopeObservers<Content: View>(to content: Content) -> some View {
        content
            .onAppear(perform: consumePendingLogbookRouteIfNeeded)
            .onChange(of: pendingRoute) { _, _ in
                consumePendingLogbookRouteIfNeeded()
            }
            .onChange(of: logbookFeedScope) { _, scope in
                if scope == .buddyFeed {
                    refreshBuddyFeedIfOnBuddyFeed()
                }
            }
            .onChange(of: logbookTabSelectionGeneration) { _, _ in
                refreshBuddyFeedWhenBuddyFeedListVisible()
            }
            .onChange(of: isLogbookTabSelected) { _, isSelected in
                if isSelected {
                    performDeferredLogbookCacheBuildIfNeeded()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rootTabBarDidSelect)) { notification in
                if let selected = RootTabSelectionPresentation.localSelection(
                    tab: .logbook,
                    from: notification
                ) {
                    isLogbookTabSelected = selected
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .rootTabSelectionDidChange)) { notification in
                if let selected = RootTabSelectionPresentation.localSelection(
                    tab: .logbook,
                    from: notification
                ) {
                    isLogbookTabSelected = selected
                }
            }
    }

    private func attachLogbookLifecycleObservers<Content: View>(to content: Content) -> some View {
        content
            .onChange(of: path.count) { oldCount, newCount in
                if newCount == 0, oldCount > 0 {
                    refreshBuddyFeedWhenBuddyFeedListVisible()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                refreshBuddyFeedWhenBuddyFeedListVisible()
            }
    }

    private func attachLogbookOverviewUIStatePathObserver<Content: View>(
        to content: Content
    ) -> some View {
        content.onChange(of: path) { oldPath, newPath in
            discardOverviewUIStateLeavingLogbookPath(from: oldPath, to: newPath)
        }
    }

    private func discardOverviewUIStateLeavingLogbookPath(
        from oldPath: [LogbookRoute],
        to newPath: [LogbookRoute]
    ) {
        DiveActivityOverviewUIStatePresentation.discardSessionsLeavingStack(
            previousDiveIDs: DiveActivityOverviewUIStatePresentation.diveActivityIDs(
                inLogbookPath: oldPath
            ),
            currentDiveIDs: DiveActivityOverviewUIStatePresentation.diveActivityIDs(
                inLogbookPath: newPath
            ),
            previousSnorkelIDs: DiveActivityOverviewUIStatePresentation.snorkelActivityIDs(
                inLogbookPath: oldPath
            ),
            currentSnorkelIDs: DiveActivityOverviewUIStatePresentation.snorkelActivityIDs(
                inLogbookPath: newPath
            )
        )
    }

    private func consumePendingLogbookRouteIfNeeded() {
        guard let route = pendingRoute else { return }
        pendingRoute = nil
        if case .buddySharedDive(let friendUID, let diveDocumentID, let opensComments, let scrollToTaggedBuddies) = route {
            openBuddySharedDiveFromPush(
                friendUID: friendUID,
                diveDocumentID: diveDocumentID,
                opensComments: opensComments,
                scrollToTaggedBuddies: scrollToTaggedBuddies
            )
            return
        }
        switch route {
        case .diveDetail(let id), .snorkelDetail(let id):
            logbookFeedScope = .myActivities
            if path.last == route,
               GoDiveActivitySettingsDeepLinkStore.shared.isPending(activityID: id) {
                NotificationCenter.default.post(
                    name: GoDiveSharedMediaUploadFailureNotificationPresentation.openActivitySettingsNotification,
                    object: id
                )
                return
            }
        case .diveMedia, .snorkelMedia:
            logbookFeedScope = .myActivities
        default:
            break
        }
        path = LogbookPendingRouteNavigation.path(afterConsuming: route, currentPath: path)
    }

    /// Push-notification deep link: land on **Buddy Feed**, wait until the target
    /// activity is in feed state (retry + direct projection fetch), then push detail
    /// so **Back** returns to a feed that already includes that activity.
    private func openBuddySharedDiveFromPush(
        friendUID: String,
        diveDocumentID: String,
        opensComments: Bool = false,
        scrollToTaggedBuddies: Bool = false
    ) {
        logbookFeedScope = .buddyFeed
        path.removeAll()
        Task { @MainActor in
            let ready = await ensureBuddyFeedReadyForPushDeepLink(
                friendUID: friendUID,
                diveDocumentID: diveDocumentID
            )
            guard ready else { return }
            pushLogbook(
                .buddySharedDive(
                    friendUID: friendUID,
                    diveDocumentID: diveDocumentID,
                    opensComments: opensComments,
                    scrollToTaggedBuddies: scrollToTaggedBuddies
                )
            )
        }
    }

    /// Loads Buddy Feed data for a push deep link without losing to a concurrent
    /// generation-gated refresh, then ensures the target row is present.
    @MainActor
    private func ensureBuddyFeedReadyForPushDeepLink(
        friendUID: String,
        diveDocumentID: String
    ) async -> Bool {
        let maxAttempts = LogbookBuddyFeedPushDeepLinkPresentation.maxLoadAttempts
        for attempt in 0..<maxAttempts {
            let snapshot = await GoDiveSharedDiveProjectionSync.fetchBuddyFeedSnapshot(
                modelContext: modelContext
            )
            // Always apply — supersede in-flight auto-refreshes so the deep link sees this data.
            applyBuddyFeedSnapshotInvalidatingInFlightRefresh(snapshot)

            switch LogbookBuddyFeedPushDeepLinkPresentation.resolveAfterFeedLoad(
                rows: buddyFeedAllRows,
                friendUID: friendUID,
                diveDocumentID: diveDocumentID
            ) {
            case .readyInFeed:
                expandBuddyFeedDisplayToInclude(
                    friendUID: friendUID,
                    diveDocumentID: diveDocumentID
                )
                return true
            case .fetchDirectProjection:
                if await mergeDirectBuddySharedDiveIfAvailable(
                    friendUID: friendUID,
                    diveDocumentID: diveDocumentID,
                    friends: snapshot.friends
                ) {
                    return true
                }
            }

            guard LogbookBuddyFeedPushDeepLinkPresentation.shouldRetryAfterMiss(
                attemptIndex: attempt,
                maxAttempts: maxAttempts
            ) else { break }
            try? await Task.sleep(
                nanoseconds: LogbookBuddyFeedPushDeepLinkPresentation.retryDelayNanoseconds
            )
        }
        return false
    }

    @MainActor
    private func mergeDirectBuddySharedDiveIfAvailable(
        friendUID: String,
        diveDocumentID: String,
        friends: [GoDiveFriendGraphService.FriendEdge]
    ) async -> Bool {
        guard let fetched = await GoDiveSharedDiveProjectionSync.fetchFriendSharedDive(
            friendUID: friendUID,
            diveDocumentID: diveDocumentID
        ) else { return false }
        let dive = GoDiveSharedDiveProjectionSync.resolvingSightingDisplayNames(
            fetched,
            modelContext: modelContext
        )

        let friend = friends.first(where: { $0.friendUID == friendUID })
            ?? buddyFeedFriends.first(where: { $0.friendUID == friendUID })
        let profile: GoDiveFriendGraphService.PublicProfileSummary?
        if friend == nil {
            profile = await GoDiveFriendGraphService.fetchPublicProfile(uid: friendUID)
        } else {
            profile = nil
        }
        let displayName = friend?.displayName
            ?? profile?.displayName
            ?? "Dive buddy"
        let photoURL = friend?.photoURL ?? profile?.photoURL
        let row = LogbookBuddyFeedPushDeepLinkPresentation.row(
            friendUID: friendUID,
            friendDisplayName: displayName,
            friendPhotoURL: photoURL,
            dive: dive
        )
        buddyFeedAllRows = LogbookBuddyFeedPresentation.inserting(row, into: buddyFeedAllRows)
        expandBuddyFeedDisplayToInclude(friendUID: friendUID, diveDocumentID: diveDocumentID)
        if friend == nil {
            let edge = GoDiveFriendGraphService.friendEdge(
                friendUID: friendUID,
                displayName: displayName,
                photoURL: photoURL,
                profileHeroURL: profile?.profileHeroURL,
                profileHeroMediaKind: profile?.profileHeroMediaKind,
                totalDiveCount: profile?.totalDiveCount
            )
            if !buddyFeedFriends.contains(where: { $0.friendUID == friendUID }) {
                buddyFeedFriends.append(edge)
            }
        }
        return true
    }

    @MainActor
    private func expandBuddyFeedDisplayToInclude(friendUID: String, diveDocumentID: String) {
        buddyFeedDisplayedCount = ActivityGroupMatching.displayedCountMakingVisible(
            entries: buddyFeedEntries,
            activityID: LogbookBuddyFeedPresentation.rowID(
                friendUID: friendUID,
                diveDocumentID: diveDocumentID
            ),
            current: buddyFeedDisplayedCount
        )
    }

    /// Applies a Buddy Feed snapshot and bumps the load generation so in-flight
    /// `refreshBuddyFeed` calls discard stale results.
    @MainActor
    private func applyBuddyFeedSnapshotInvalidatingInFlightRefresh(
        _ snapshot: (
            friends: [GoDiveFriendGraphService.FriendEdge],
            rows: [LogbookBuddyFeedPresentation.Row]
        )
    ) {
        buddyFeedLoadGeneration += 1
        applyBuddyFeedSnapshot(snapshot)
    }

    @MainActor
    private func applyBuddyFeedSnapshot(
        _ snapshot: (
            friends: [GoDiveFriendGraphService.FriendEdge],
            rows: [LogbookBuddyFeedPresentation.Row]
        )
    ) {
        buddyFeedFriends = snapshot.friends
        buddyFeedAllRows = snapshot.rows
        buddyFeedDisplayedCount = LogbookBuddyFeedPresentation.initialDisplayedCount(
            for: buddyFeedEntries.count
        )
        isBuddyFeedLoading = false
        if let owner = accountSession.currentProfile {
            GoDiveFriendBuddyLinking.syncRosterLinks(
                friends: snapshot.friends,
                owner: owner,
                modelContext: modelContext
            )
        }
    }

    private var logbookNavigationStack: some View {
        NavigationStack(path: $path) {
            AppHeaderlessPage {
                logbookPageZStack
            }
            .navigationDestination(for: LogbookRoute.self, destination: logbookRouteDestination)
            .restoresRootTabBarWhenStackIsEmpty(isLogbookNavigationStackAtRoot)
            .coalescesNavigationStackPathDuplicates($path)
            .animation(nil, value: path.count)
        }
        .environment(\.openCatalogDiveSiteDetail) { siteID in
            pushLogbook(.diveSite(siteID))
            TripDetailMapNavigationDebug.parentStackAppendedRoute(
                stack: .logbook,
                siteID: siteID,
                pathCountAfterAppend: path.count
            )
        }
        .environment(\.openTripDetail) { tripID in
            pushLogbook(.tripDetail(tripID))
        }
        .environment(\.openTripDetailMedia) { launch in
            pushLogbook(.tripDetailMedia(tripID: launch.tripID, mediaID: launch.mediaID))
        }
        .environment(\.openBuddiesListDetailRoute) { route in
            pushLogbook(.buddiesListDetail(route))
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: ActivityDeleteSuccessPresentation.didDeleteNotification
            )
        ) { _ in
            path.removeAll()
        }
    }

    private func handleLogbookRootAppear() {
        if RootStackReturnNavigationPresentation.shouldSkipLogbookCacheRefreshOnReturn(
            hasPerformedInitialCacheBuild: hasPerformedInitialLogbookCacheBuild,
            hasDisplayRows: !logbookDisplayItems.isEmpty
        ) {
            return
        }
        guard LogbookRootAppearPresentation.shouldBuildCacheOnAppear(
            isLogbookTabSelected: isLogbookTabSelected,
            hasPerformedInitialCacheBuild: hasPerformedInitialLogbookCacheBuild
        ) else {
            if logbookDisplayItems.isEmpty, visibleMyActivitiesCount > 0 {
                scheduleLogbookCacheRefresh()
            }
            return
        }
        performDeferredLogbookCacheBuildIfNeeded()
    }

    private func performDeferredLogbookCacheBuildIfNeeded() {
        guard LogbookRootAppearPresentation.shouldRebuildCacheOnTabSelect(
            isLogbookTabSelected: isLogbookTabSelected,
            hasPerformedInitialCacheBuild: hasPerformedInitialLogbookCacheBuild,
            hasDisplayRows: !logbookDisplayItems.isEmpty,
            hasVisibleActivities: visibleMyActivitiesCount > 0
        ) else {
            return
        }
        hasPerformedInitialLogbookCacheBuild = true
        Task {
            await refreshLogbookCacheNow(includeDuplicateScan: true)
        }
    }

    private var logbookPageZStack: some View {
        logbookListSurfaceView
    }

    private var showsMyActivitiesKindFilterEmptyState: Bool {
        // Pager keeps the My Activities page mounted after first visit — evaluate for that page,
        // not only when the Buddy Feed segment is selected.
        guard !showsStoredDiveEmptyState else { return false }
        guard !isMyActivitiesLogbookLoading else { return false }
        guard logbookDisplayItems.isEmpty else { return false }
        let matching = LogbookMyActivitiesKindFilterPresentation.matchingStoredActivityCount(
            diveCount: visibleActivities.count,
            snorkelCount: visibleSnorkelActivities.count,
            filter: myActivitiesKindFilter
        )
        return matching == 0
    }

    private var isMyActivitiesLogbookLoading: Bool {
        LogbookMyActivitiesSummaryPresentation.showsLoadingChrome(
            feedScope: .myActivities,
            visibleDiveCount: visibleActivities.count,
            visibleSnorkelCount: visibleSnorkelActivities.count,
            kindFilter: myActivitiesKindFilter,
            displayItemCount: logbookDisplayItems.count
        )
    }

    private var buddyFeedAvatarLookup: BuddyFeedAvatarLookup {
        BuddyFeedAvatarLookup.make(
            currentFirebaseUID: GoDiveFirebaseAuthSession.currentFirebaseUID(),
            currentLocalProfilePhoto: accountSession.currentProfile?.profilePhoto,
            friends: buddyFeedFriends,
            rosterBuddies: ownedBuddies
        )
    }

    private var logbookListSurfaceView: some View {
        LogbookListSurface(
            feedScope: logbookFeedScope,
            feedScopeSelection: $logbookFeedScope,
            myActivitiesKindFilter: $myActivitiesKindFilter,
            items: logbookDisplayItems,
            buddyFeedRows: buddyFeedAllRows,
            buddyFeedEntries: buddyFeedVisibleEntries,
            buddyFeedHasMoreRows: buddyFeedHasMoreRows,
            buddyFeedTotalRowCount: buddyFeedEntries.count,
            buddyFeedEmptyKind: buddyFeedEmptyKind,
            isBuddyFeedLoading: isBuddyFeedLoading,
            isMyActivitiesLoading: isMyActivitiesLogbookLoading,
            upcomingTripBanner: logbookUpcomingTripBanner,
            showsStoredDiveEmptyState: showsStoredDiveEmptyState,
            showsMyActivitiesKindFilterEmptyState: showsMyActivitiesKindFilterEmptyState,
            // Local selection mirror (from **`rootTabSelectionDidChange`**) — pause off-tab links.
            bubbleAnimationPaused: !isLogbookTabSelected,
            scrollToTopNonce: listScrollToTopNonce,
            buddyFeedAvatarLookup: buddyFeedAvatarLookup,
            onSelectMediaPreview: openActivityMediaPreview,
            onOpenTrip: { pushLogbook(.tripDetail($0)) },
            onOpenDive: { pushLogbook(.diveDetail($0)) },
            onOpenSnorkel: { pushLogbook(.snorkelDetail($0)) },
            onOpenBuddyActivity: { row in
                pushLogbook(
                    .buddySharedDive(
                        friendUID: row.friendUID,
                        diveDocumentID: row.dive.id
                    )
                )
            },
            onOpenFriendProfile: { friend in
                pushLogbook(.friendProfile(friend))
            },
            onBuddyFeedToggleLike: toggleBuddyFeedLike,
            onBuddyFeedOpenComments: openBuddyFeedComments,
            onBuddyFeedOpenTaggedBuddies: openBuddyFeedTaggedBuddies,
            onBuddyFeedRefresh: refreshBuddyFeed,
            onBuddyFeedLoadMore: loadMoreBuddyFeedRowsIfNeeded,
            pendingActivityShareInvite: pendingActivityShareInvites.first { $0.status == .pending },
            onAcceptActivityShareInvite: acceptActivityShareInvite,
            onDeclineActivityShareInvite: declineActivityShareInvite
        )
        .equatable()
    }

    @MainActor
    private func openBuddyFeedComments(_ row: LogbookBuddyFeedPresentation.Row) {
        pushLogbook(
            .buddySharedDive(
                friendUID: row.friendUID,
                diveDocumentID: row.dive.id,
                opensComments: true
            )
        )
    }

    @MainActor
    private func openBuddyFeedTaggedBuddies(_ row: LogbookBuddyFeedPresentation.Row) {
        pushLogbook(
            .buddySharedDive(
                friendUID: row.friendUID,
                diveDocumentID: row.dive.id,
                scrollToTaggedBuddies: true
            )
        )
    }

    @MainActor
    private func toggleBuddyFeedLike(_ row: LogbookBuddyFeedPresentation.Row) {
        guard let latest = buddyFeedAllRows.first(where: { $0.id == row.id }) else { return }
        let nextLiked = !latest.currentUserHasLiked
        let optimistic = LogbookBuddyFeedPresentation.rowApplyingLikeToggle(latest, liked: nextLiked)
        buddyFeedAllRows = LogbookBuddyFeedPresentation.replacingRow(optimistic, in: buddyFeedAllRows)
        let displayName = accountSession.currentProfile?.displayName ?? "A dive buddy"
        let ownerUID = latest.friendUID
        let activityID = latest.dive.id
        let rowID = latest.id
        Task { @MainActor in
            let succeeded = await GoDiveSharedActivityLikeSync.setLiked(
                ownerUID: ownerUID,
                activityID: activityID,
                liked: nextLiked,
                likerDisplayName: displayName
            )
            guard let current = buddyFeedAllRows.first(where: { $0.id == rowID }) else { return }
            if !succeeded {
                if current.currentUserHasLiked == nextLiked {
                    buddyFeedAllRows = LogbookBuddyFeedPresentation.replacingRow(
                        latest,
                        in: buddyFeedAllRows
                    )
                }
                return
            }
            // User toggled again while the write was in flight — sync to the latest UI intent.
            if current.currentUserHasLiked != nextLiked {
                _ = await GoDiveSharedActivityLikeSync.setLiked(
                    ownerUID: ownerUID,
                    activityID: activityID,
                    liked: current.currentUserHasLiked,
                    likerDisplayName: displayName
                )
            }
        }
    }

    private var buddyFeedEmptyKind: LogbookBuddyFeedPresentation.EmptyKind? {
        LogbookBuddyFeedPresentation.emptyKind(
            friends: buddyFeedFriends,
            rows: buddyFeedAllRows,
            firebaseConfigured: GoDiveFirebaseBootstrap.isConfigured,
            isSignedIn: GoDiveFirestoreUserProfileMapping.loadCachedFirebaseUID() != nil
        )
    }

    @MainActor
    private func refreshBuddyFeed() async {
        buddyFeedLoadGeneration += 1
        let generation = buddyFeedLoadGeneration
        if buddyFeedAllRows.isEmpty || buddyFeedFriends.isEmpty {
            isBuddyFeedLoading = true
        }
        defer {
            if generation == buddyFeedLoadGeneration {
                isBuddyFeedLoading = false
            }
        }
        GoDiveFirebaseBootstrap.configureIfNeeded()
        let snapshot = await GoDiveSharedDiveProjectionSync.fetchBuddyFeedSnapshot(
            modelContext: modelContext
        )
        // Push deep-link (or a newer refresh) may have bumped the generation — keep that state.
        guard generation == buddyFeedLoadGeneration else { return }
        applyBuddyFeedSnapshot(snapshot)
    }

    @MainActor
    private func refreshActivityShareInvites() async {
        guard let uid = GoDiveFirestoreUserProfileMapping.loadCachedFirebaseUID() else {
            pendingActivityShareInvites = []
            return
        }
        let invites = await ActivityShareInviteSync.fetchIncomingInvites(recipientUID: uid)
        pendingActivityShareInvites = invites.filter { $0.status == .pending }
    }

    @MainActor
    private func acceptActivityShareInvite(_ invite: ActivityShareInviteMapping.InviteSnapshot) async -> String? {
        guard let owner = accountSession.currentProfile else {
            return ActivityShareInviteMapping.acceptFailedMessage
        }
        do {
            _ = try await ActivityShareInviteSync.accept(
                invite: invite,
                owner: owner,
                modelContext: modelContext
            )
            pendingActivityShareInvites.removeAll { $0.inviteID == invite.inviteID }
            return nil
        } catch ActivityShareInviteMaterializer.Failure.alreadyLogged {
            return ActivityShareInviteMapping.alreadyLoggedMessage
        } catch {
            return ActivityShareInviteMapping.acceptFailedMessage
        }
    }

    @MainActor
    private func declineActivityShareInvite(_ invite: ActivityShareInviteMapping.InviteSnapshot) async {
        try? await ActivityShareInviteSync.decline(inviteID: invite.inviteID)
        pendingActivityShareInvites.removeAll { $0.inviteID == invite.inviteID }
    }

    @MainActor
    private func loadMoreBuddyFeedRowsIfNeeded() {
        let nextCount = LogbookBuddyFeedPresentation.nextDisplayedCount(
            current: buddyFeedDisplayedCount,
            totalRowCount: buddyFeedEntries.count
        )
        guard nextCount > buddyFeedDisplayedCount else { return }
        buddyFeedDisplayedCount = nextCount
    }

    private func refreshBuddyFeedIfOnBuddyFeed() {
        guard logbookFeedScope == .buddyFeed else { return }
        Task { await refreshBuddyFeed() }
    }

    /// Refreshes when the buddy feed list is on screen (logbook root + **Buddy Feed** segment).
    private func refreshBuddyFeedWhenBuddyFeedListVisible() {
        guard LogbookBuddyFeedPresentation.shouldAutoRefreshBuddyFeedList(
            feedScope: logbookFeedScope,
            navigationPathCount: path.count,
            isLogbookTabSelected: isLogbookTabSelected
        ) else { return }
        Task { await refreshBuddyFeed() }
    }

    @ViewBuilder
    private func logbookRouteDestination(route: LogbookRoute) -> some View {
        switch route {
        case .addActivity:
            LogbookAddActivityHubView()
        case .diveActivityUpload:
            logbookDiveActivityUploadDestination()
        case .snorkelActivityUpload:
            SnorkelActivityUploadView(
                onSuccessfulImport: { snorkelId in
                    openImportedSnorkelDetail(snorkelId)
                }
            )
        case .connectDeviceComingSoon:
            ConnectDeviceComingSoonView()
        case .tripPlanner:
            TripPlannerView()
        case .diveDetail(let id):
            OwnerDiveActivityDestinationView(
                activityID: id,
                opensCommentsOnAppear: GoDiveOwnedActivityCommentsDeepLinkStore.shared.consume(
                    activityID: id
                )
            ) {
                path = ActivityDeleteSuccessPresentation.logbookPathByRemovingActivity(
                    path,
                    activityID: id
                )
            }
        case .snorkelDetail(let id):
            OwnerSnorkelActivityDestinationView(
                activityID: id,
                opensCommentsOnAppear: GoDiveOwnedActivityCommentsDeepLinkStore.shared.consume(
                    activityID: id
                )
            ) {
                path = ActivityDeleteSuccessPresentation.logbookPathByRemovingActivity(
                    path,
                    activityID: id
                )
            }
        case .snorkelMedia(let id, let mediaID):
            OwnerSnorkelActivityDestinationView(
                activityID: id,
                initialMediaFocusID: mediaID
            ) {
                path = ActivityDeleteSuccessPresentation.logbookPathByRemovingActivity(
                    path,
                    activityID: id
                )
            }
        case .diveMedia(let id, let mediaID):
            OwnerDiveActivityDestinationView(
                activityID: id,
                initialMediaFocusID: mediaID
            ) {
                path = ActivityDeleteSuccessPresentation.logbookPathByRemovingActivity(
                    path,
                    activityID: id
                )
            }
        case .tripDetail(let tripID):
            TripDetailStackNavigationPresentation.tripDetailDestination(tripID: tripID)
        case .tripDetailMedia(let tripID, let mediaID):
            TripDetailStackNavigationPresentation.tripDetailDestination(
                tripID: tripID,
                initialContentPage: .media,
                initialSelectedMediaID: mediaID
            )
        case .diveSite(let siteID):
            ExploreDiveSiteDetailHost(
                siteID: siteID,
                ownerProfileID: ownerProfileID,
                onOpenDive: { pushLogbook(.diveDetail($0)) }
            )
        case .buddySharedDive(let friendUID, let diveDocumentID, let opensComments, let scrollToTaggedBuddies):
            if let row = buddyFeedAllRows.first(where: {
                $0.friendUID == friendUID && $0.dive.id == diveDocumentID
            }) {
                FriendSharedDiveDetailView(
                    dive: row.dive,
                    friendName: row.friendDisplayName,
                    friendPhotoURL: row.friendPhotoURL,
                    friendUID: row.friendUID,
                    opensCommentsOnAppear: opensComments,
                    scrollToTaggedBuddiesOnAppear: scrollToTaggedBuddies,
                    onOpenFriendProfile: {
                        pushLogbook(
                            .friendProfile(
                                GoDiveFriendGraphService.friendEdge(
                                    friendUID: row.friendUID,
                                    displayName: row.friendDisplayName,
                                    photoURL: row.friendPhotoURL
                                )
                            )
                        )
                    },
                    onAcceptedActivityShare: openAcceptedActivityShare
                )
                    .hidesBottomTabBarWhenPushed()
            } else {
                Text("This shared dive is no longer available.")
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .padding()
            }
        case .friendProfile(let friend):
            FriendProfileView(
                friend: friend,
                onAcceptedActivityShare: openAcceptedActivityShare
            )
        case .friends:
            FriendsListView()
        case .buddiesListDetail(let route):
            BuddiesListNavigationDestinationView(route: route)
                .hidesBottomTabBarWhenPushed()
        }
    }

    private func logbookDiveActivityUploadDestination() -> some View {
        ActivityUploadView(
            onSuccessfulImport: { diveId in
                openImportedDiveDetail(diveId)
            },
            onBulkImportComplete: {
                popLogbookImportRouteIfNeeded()
            }
        )
    }

    private func openImportedDiveDetail(_ diveId: UUID) {
        popLogbookImportRouteIfNeeded()
        pushLogbook(.diveDetail(diveId))
    }

    private func openImportedSnorkelDetail(_ snorkelId: UUID) {
        popLogbookImportRouteIfNeeded()
        pushLogbook(.snorkelDetail(snorkelId))
    }

    private func popLogbookImportRouteIfNeeded() {
        if !path.isEmpty {
            path.removeLast()
        }
    }

    /// Tapping a row's media thumbnail opens activity detail on the **Media** tab for that photo.
    private func openActivityMediaPreview(_ row: DiveLogbookRowDisplayData) {
        guard let mediaID = row.previewMediaPhotoID else { return }
        switch row.activityKind {
        case .scubaDive:
            pushLogbook(.diveMedia(row.id, mediaID: mediaID))
        case .snorkel:
            pushLogbook(.snorkelMedia(row.id, mediaID: mediaID))
        }
    }

    private func handleMediaDidChange() {
        scheduleLogbookCacheRefresh(includeDuplicateScan: false)
    }

    /// Trip create / auto-link does not change **`activities.count`**, so rebuild grouping here.
    private func handleTripGroupingDidChange() {
        scheduleLogbookCacheRefresh(includeDuplicateScan: false)
    }

    /// Site or activity-name edits do not change **`activities.count`**. Returning to the list also skips a cache rebuild.
    private func handleActivitySiteDidChange() {
        scheduleLogbookCacheRefresh()
    }

    private func handleActivitiesCountChange() {
        scheduleLogbookCacheRefresh()
    }

    private func handleLogbookTabReselect() {
        path.removeAll()
        RootTabListScrollSupport.scheduleScrollToTop { listScrollToTopNonce += 1 }
        refreshBuddyFeedWhenBuddyFeedListVisible()
    }

    /// Awaitable rebuild used when the logbook needs an immediate cache refresh.
    @MainActor
    private func refreshLogbookCacheNow(
        includeDuplicateScan: Bool,
        priority: TaskPriority = .userInitiated
    ) async {
        logbookCacheRefreshGeneration += 1
        let generation = logbookCacheRefreshGeneration
        let capturedSeeds = capturedLogbookActivitySeeds()
        let kindFilter = myActivitiesKindFilter
        let tripSeeds = LogbookTripSnapshotSeeding.tripSeeds(
            from: visibleActivities,
            ownerTrips: ownerTrips
        )
        let unitSystem = diveDisplayUnitSystem
        let useChronologicalNumbers = automaticallyRenumberDives

        let result = await Task.detached(priority: priority) {
            let seeds = LogbookMyActivitiesKindFilterPresentation.filteredSeeds(
                LogbookActivitySnapshotSeeding.sortedMergedSeeds(capturedSeeds),
                filter: kindFilter
            )
            return LogbookDisplayCacheBuilder.build(
                visibleSeeds: seeds,
                tripSeeds: tripSeeds,
                siteSearchQuery: "",
                confirmedTagName: nil,
                confirmedBuddyName: nil,
                confirmedTripID: nil,
                unitSystem: unitSystem,
                useChronologicalNumbers: useChronologicalNumbers,
                includeDuplicateScan: includeDuplicateScan
            )
        }.value

        guard generation == logbookCacheRefreshGeneration else { return }
        guard LogbookRootAppearPresentation.shouldApplyDisplayCacheResult(
            incomingItemCount: result.items.count,
            visibleActivityCount: visibleMyActivitiesCount
        ) else { return }
        logbookDisplayItems = result.items
        duplicateActivityIds = result.duplicateIds
    }

    private func scheduleLogbookCacheRefresh(
        debounceNanoseconds: UInt64 = 80_000_000,
        priority: TaskPriority = .userInitiated,
        includeDuplicateScan: Bool = true
    ) {
        logbookCacheRefreshGeneration += 1
        let generation = logbookCacheRefreshGeneration

        Task {
            await LogbookCacheRefreshScheduler.shared.schedule(debounceNanoseconds: debounceNanoseconds) {
                await Task.yield()
                let inputs = await MainActor.run {
                    () -> (
                        DiveDisplayUnitSystem,
                        Bool,
                        [LogbookActivitySnapshotSeed],
                        LogbookMyActivitiesKindFilter,
                        [LogbookTripSnapshotSeed],
                        Int
                    ) in
                    (
                        diveDisplayUnitSystem,
                        automaticallyRenumberDives,
                        capturedLogbookActivitySeeds(),
                        myActivitiesKindFilter,
                        LogbookTripSnapshotSeeding.tripSeeds(
                            from: visibleActivities,
                            ownerTrips: ownerTrips
                        ),
                        generation
                    )
                }
                let result = await Task.detached(priority: priority) {
                    let seeds = LogbookMyActivitiesKindFilterPresentation.filteredSeeds(
                        LogbookActivitySnapshotSeeding.sortedMergedSeeds(inputs.2),
                        filter: inputs.3
                    )
                    return LogbookDisplayCacheBuilder.build(
                        visibleSeeds: seeds,
                        tripSeeds: inputs.4,
                        siteSearchQuery: "",
                        confirmedTagName: nil,
                        confirmedBuddyName: nil,
                        confirmedTripID: nil,
                        unitSystem: inputs.0,
                        useChronologicalNumbers: inputs.1,
                        includeDuplicateScan: includeDuplicateScan
                    )
                }.value
                await MainActor.run {
                    guard generation == logbookCacheRefreshGeneration else { return }
                    guard LogbookRootAppearPresentation.shouldApplyDisplayCacheResult(
                        incomingItemCount: result.items.count,
                        visibleActivityCount: visibleMyActivitiesCount
                    ) else { return }
                    logbookDisplayItems = result.items
                    duplicateActivityIds = result.duplicateIds
                }
            }
        }
    }

    private func pushLogbook(_ route: LogbookRoute) {
        NavigationStackPushCoalescing.append(route, to: &path)
    }

    private func openAcceptedActivityShare(activityID: UUID, kind: FriendSharedActivityKind) {
        logbookFeedScope = .myActivities
        path = ActivityShareInviteAcceptedNavigation.logbookPath(
            current: path,
            activityID: activityID,
            kind: kind
        )
    }

    /// Sentinel **`ownerProfileID`** so **`@Query`** returns no rows when signed out.
    private static let noOwnerQueryToken = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
}

// MARK: - List surface (no `@Query` — avoids redrawing bubbles/list on every SwiftData merge)

private struct LogbookListSurface: View, Equatable {
    let feedScope: LogbookFeedScope
    @Binding var feedScopeSelection: LogbookFeedScope
    @Binding var myActivitiesKindFilter: LogbookMyActivitiesKindFilter
    let items: [LogbookListDisplayItem]
    let buddyFeedRows: [LogbookBuddyFeedPresentation.Row]
    let buddyFeedEntries: [ActivityGroupMatching.FeedEntry]
    let buddyFeedHasMoreRows: Bool
    let buddyFeedTotalRowCount: Int
    let buddyFeedEmptyKind: LogbookBuddyFeedPresentation.EmptyKind?
    let isBuddyFeedLoading: Bool
    let isMyActivitiesLoading: Bool
    let upcomingTripBanner: LogbookUpcomingTripBannerData?
    let showsStoredDiveEmptyState: Bool
    let showsMyActivitiesKindFilterEmptyState: Bool
    let bubbleAnimationPaused: Bool
    let scrollToTopNonce: Int
    let buddyFeedAvatarLookup: BuddyFeedAvatarLookup
    let onSelectMediaPreview: (DiveLogbookRowDisplayData) -> Void
    let onOpenTrip: (UUID) -> Void
    let onOpenDive: (UUID) -> Void
    let onOpenSnorkel: (UUID) -> Void
    let onOpenBuddyActivity: (LogbookBuddyFeedPresentation.Row) -> Void
    let onOpenFriendProfile: (GoDiveFriendGraphService.FriendEdge) -> Void
    let onBuddyFeedToggleLike: (LogbookBuddyFeedPresentation.Row) -> Void
    let onBuddyFeedOpenComments: (LogbookBuddyFeedPresentation.Row) -> Void
    let onBuddyFeedOpenTaggedBuddies: (LogbookBuddyFeedPresentation.Row) -> Void
    let onBuddyFeedRefresh: () async -> Void
    let onBuddyFeedLoadMore: () -> Void
    let pendingActivityShareInvite: ActivityShareInviteMapping.InviteSnapshot?
    let onAcceptActivityShareInvite: (ActivityShareInviteMapping.InviteSnapshot) async -> String?
    let onDeclineActivityShareInvite: (ActivityShareInviteMapping.InviteSnapshot) async -> Void

    @State private var isHeaderCollapsed = false
    @State private var headerClearance: CGFloat = AppTheme.Layout.appHeaderClearanceFallback

    static func == (lhs: LogbookListSurface, rhs: LogbookListSurface) -> Bool {
        lhs.equatableInputs == rhs.equatableInputs
    }

    private var equatableInputs: LogbookListSurfaceEquatableInputs {
        LogbookListSurfaceEquatableInputs(
            feedScope: feedScope,
            myActivitiesKindFilter: myActivitiesKindFilter,
            showsMyActivitiesKindFilterEmptyState: showsMyActivitiesKindFilterEmptyState,
            items: items,
            buddyFeedRows: buddyFeedRows,
            buddyFeedEntryIDs: buddyFeedEntries.map(\.id),
            pendingActivityShareInviteID: pendingActivityShareInvite?.inviteID,
            buddyFeedHasMoreRows: buddyFeedHasMoreRows,
            buddyFeedTotalRowCount: buddyFeedTotalRowCount,
            buddyFeedEmptyKind: buddyFeedEmptyKind,
            isBuddyFeedLoading: isBuddyFeedLoading,
            isMyActivitiesLoading: isMyActivitiesLoading,
            upcomingTripBanner: upcomingTripBanner,
            showsStoredDiveEmptyState: showsStoredDiveEmptyState,
            bubbleAnimationPaused: bubbleAnimationPaused,
            scrollToTopNonce: scrollToTopNonce,
            buddyFeedAvatarLookupFingerprint: buddyFeedAvatarLookup.equatableFingerprint
        )
    }

    var body: some View {
        AppTopChromePage(headerClearance: $headerClearance) { metrics in
            ZStack(alignment: .top) {
                if !GoDiveUITestConfiguration.isActive {
                    WaterBubbleBackground(
                        animationPaused: bubbleAnimationPaused,
                        diagnosticsLabel: "Logbook"
                    )
                }

                logbookScrollSurface(topInset: metrics.topInset, bottomInset: metrics.bottomInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } chrome: { metrics in
            LogbookCollapsibleHeader(
                feedScope: $feedScopeSelection,
                myActivitiesKindFilter: $myActivitiesKindFilter,
                isCollapsed: isHeaderCollapsed,
                showsFeedScopeToggle: !isHeaderCollapsed,
                statusBarSafeAreaTop: metrics.safeAreaTop
            )
        }
        .onChange(of: scrollToTopNonce) { _, _ in
            expandHeaderForScrollToTop()
        }
    }

    private func expandHeaderForScrollToTop() {
        isHeaderCollapsed = false
    }

    private func handleScrollOffset(_ offset: CGFloat, for scope: LogbookFeedScope) {
        // Off-screen pager page scroll geometry must not collapse / expand the shared header.
        guard feedScopeSelection == scope else { return }
        isHeaderCollapsed = CollapsibleInlineTitleHeaderPresentation.isCollapsed(forScrollOffset: offset)
    }

    private func logbookScrollSurface(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        TabView(selection: $feedScopeSelection) {
            ForEach(LogbookFeedScopePagerPresentation.pages) { scope in
                PushedDetailContentPagerLayout.tabPage {
                    feedScopePage(scope, topInset: topInset, bottomInset: bottomInset)
                }
                .tag(scope)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Page TabView otherwise clips lists to the tab-bar safe area.
        .appFullBleedUnderTopChrome()
        .accessibilityIdentifier(LogbookFeedScopePagerPresentation.accessibilityIdentifier)
    }

    @ViewBuilder
    private func feedScopePage(
        _ scope: LogbookFeedScope,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> some View {
        // Both pages stay mounted (only two scopes) so interactive swipes never flash empty.
        switch scope {
        case .myActivities:
            logbookMyActivitiesSurface(topInset: topInset, bottomInset: bottomInset)
        case .buddyFeed:
            logbookBuddyFeedSurface(topInset: topInset, bottomInset: bottomInset)
        }
    }

    @ViewBuilder
    private func logbookMyActivitiesSurface(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        if showsStoredDiveEmptyState {
            logbookStoredEmptyState(topInset: topInset)
        } else if showsMyActivitiesKindFilterEmptyState {
            logbookMyActivitiesKindFilterEmptyState(topInset: topInset)
        } else if isMyActivitiesLoading {
            logbookMyActivitiesLoadingSurface(topInset: topInset)
        } else {
            logbookDiveList(topInset: topInset, bottomInset: bottomInset)
        }
    }

    private func logbookMyActivitiesLoadingSurface(topInset: CGFloat) -> some View {
        ScrollView {
            Color.clear.frame(height: topInset)
            GoDiveRotateLoadingIndicator()
                .frame(maxWidth: .infinity)
                .padding(.top, AppTheme.Spacing.lg)
                .accessibilityIdentifier(LogbookMyActivitiesSummaryPresentation.loadingAccessibilityIdentifier)
        }
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(edges: [.top, .bottom])
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { offset, _ in
            handleScrollOffset(offset, for: .myActivities)
        }
        .associatesRootTabBarMinimizeScroll(
            isActive: RootTabBarMinimizeScrollPresentation.shouldAssociate(
                pageScope: .myActivities,
                selectedScope: feedScopeSelection
            )
        )
    }

    private func logbookMyActivitiesKindFilterEmptyState(topInset: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.lg) {
                Color.clear
                    .frame(height: topInset)
                    .accessibilityHidden(true)

                LogbookMyActivitiesKindFilterEmptyState(filter: myActivitiesKindFilter)
            }
            .frame(maxWidth: .infinity)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { offset, _ in
            handleScrollOffset(offset, for: .myActivities)
        }
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(edges: [.top, .bottom])
        .associatesRootTabBarMinimizeScroll(
            isActive: RootTabBarMinimizeScrollPresentation.shouldAssociate(
                pageScope: .myActivities,
                selectedScope: feedScopeSelection
            )
        )
        .accessibilityIdentifier("Logbook.MyActivitiesKindFilter.Empty")
    }

    @ViewBuilder
    private func logbookBuddyFeedSurface(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        if isBuddyFeedLoading, buddyFeedRows.isEmpty {
            ScrollView {
                Color.clear.frame(height: topInset)
                GoDiveRotateLoadingIndicator()
                    .frame(maxWidth: .infinity)
                    .padding(.top, AppTheme.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .ignoresSafeArea(edges: [.top, .bottom])
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { offset, _ in
                handleScrollOffset(offset, for: .buddyFeed)
            }
            .associatesRootTabBarMinimizeScroll(
                isActive: RootTabBarMinimizeScrollPresentation.shouldAssociate(
                    pageScope: .buddyFeed,
                    selectedScope: feedScopeSelection
                )
            )
            .accessibilityIdentifier(LogbookBuddyFeedPresentation.buddyFeedRootAccessibilityIdentifier)
            .logbookBuddyFeedPullToRefresh(topInset: topInset, action: onBuddyFeedRefresh)
        } else if let emptyKind = buddyFeedEmptyKind {
            logbookBuddyFeedEmptyState(topInset: topInset, kind: emptyKind)
        } else {
            logbookBuddyFeedList(topInset: topInset, bottomInset: bottomInset)
        }
    }

    private func logbookBuddyFeedEmptyState(
        topInset: CGFloat,
        kind: LogbookBuddyFeedPresentation.EmptyKind
    ) -> some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.lg) {
                Color.clear
                    .frame(height: topInset)
                    .accessibilityHidden(true)

                LogbookBuddyFeedEmptyState(kind: kind)
            }
            .frame(maxWidth: .infinity)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { offset, _ in
            handleScrollOffset(offset, for: .buddyFeed)
        }
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(edges: [.top, .bottom])
        .associatesRootTabBarMinimizeScroll(
            isActive: RootTabBarMinimizeScrollPresentation.shouldAssociate(
                pageScope: .buddyFeed,
                selectedScope: feedScopeSelection
            )
        )
        .accessibilityIdentifier(LogbookBuddyFeedPresentation.buddyFeedRootAccessibilityIdentifier)
        .logbookBuddyFeedPullToRefresh(topInset: topInset, action: onBuddyFeedRefresh)
    }

    private var buddyFeedRowsByID: [String: LogbookBuddyFeedPresentation.Row] {
        Dictionary(uniqueKeysWithValues: buddyFeedRows.map { ($0.id, $0) })
    }

    @ViewBuilder
    private func buddyFeedEntryRow(_ entry: ActivityGroupMatching.FeedEntry, index: Int) -> some View {
        switch entry {
        case .group(let group):
            BuddyFeedFriendMatchSection(group: group) {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                    ForEach(group.participants) { participant in
                        if let row = buddyFeedRowsByID[participant.id] {
                            buddyFeedTile(row)
                        }
                    }
                }
            }
            .listRowInsets(
                EdgeInsets(
                    top: 0,
                    leading: AppTheme.Spacing.lg,
                    bottom: AppTheme.Spacing.sm,
                    trailing: AppTheme.Spacing.lg
                )
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .onAppear {
                buddyFeedRowDidAppear(at: index)
            }
        case .single(let id):
            if let row = buddyFeedRowsByID[id] {
                buddyFeedSingleRow(row, index: index)
            }
        }
    }

    /// Single-activity tiles from this list index downward. Group cards are skipped.
    private func buddyFeedUpcomingSingleRows(from index: Int) -> [LogbookBuddyFeedPresentation.Row] {
        guard index >= 0, index < buddyFeedEntries.count else { return [] }
        return buddyFeedEntries[index...].compactMap { entry in
            guard case .single(let id) = entry else { return nil }
            return buddyFeedRowsByID[id]
        }
    }

    private func buddyFeedSingleRow(_ row: LogbookBuddyFeedPresentation.Row, index: Int) -> some View {
        buddyFeedTile(row)
            .listRowInsets(
                EdgeInsets(
                    top: 0,
                    leading: AppTheme.Spacing.lg,
                    bottom: AppTheme.Spacing.sm,
                    trailing: AppTheme.Spacing.lg
                )
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .onAppear {
                buddyFeedRowDidAppear(at: index)
            }
    }

    private func buddyFeedTile(_ row: LogbookBuddyFeedPresentation.Row) -> some View {
        LogbookBuddyFeedNavigableTile(
            row: row,
            avatarLookup: buddyFeedAvatarLookup,
            onOpenFriendProfile: {
                onOpenFriendProfile(
                    GoDiveFriendGraphService.friendEdge(
                        friendUID: row.friendUID,
                        displayName: row.friendDisplayName,
                        photoURL: row.friendPhotoURL
                    )
                )
            },
            onToggleLike: {
                onBuddyFeedToggleLike(row)
            },
            onOpenComments: {
                onBuddyFeedOpenComments(row)
            },
            onOpenTaggedBuddies: {
                onBuddyFeedOpenTaggedBuddies(row)
            }
        ) {
            NavigationLink(
                value: LogbookRoute.buddySharedDive(
                    friendUID: row.friendUID,
                    diveDocumentID: row.dive.id
                )
            ) {
                LogbookBuddyFeedTileView(
                    row: row,
                    part: .caption,
                    avatarLookup: buddyFeedAvatarLookup
                )
            }
            .buttonStyle(.plain)
        }
        .buttonStyle(.plain)
        .navigationLinkIndicatorVisibility(.hidden)
    }

    private func buddyFeedRowDidAppear(at index: Int) {
        FriendSharedMediaPresentation.warmVideoHeadersIfAllowed(
            urls: FriendSharedMediaPresentation.buddyFeedVideoHeaderWarmupURLs(
                rows: buddyFeedUpcomingSingleRows(from: index),
                startIndex: 0,
                count: 3
            )
        )
        guard buddyFeedHasMoreRows else { return }
        guard LogbookBuddyFeedPresentation.shouldLoadNextPage(
            rowIndex: index,
            visibleRowCount: buddyFeedEntries.count,
            totalRowCount: buddyFeedTotalRowCount,
            displayedCount: buddyFeedEntries.count
        ) else { return }
        onBuddyFeedLoadMore()
    }

    private func logbookBuddyFeedList(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        List {
            Color.clear
                .frame(height: topInset)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityHidden(true)

            ForEach(Array(buddyFeedEntries.enumerated()), id: \.element.id) { index, entry in
                buddyFeedEntryRow(entry, index: index)
            }

            if buddyFeedHasMoreRows {
                GoDiveRotateLoadingIndicator()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppTheme.Spacing.md)
                    .listRowInsets(
                        EdgeInsets(
                            top: 0,
                            leading: AppTheme.Spacing.lg,
                            bottom: AppTheme.Spacing.sm,
                            trailing: AppTheme.Spacing.lg
                        )
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .onAppear {
                        onBuddyFeedLoadMore()
                    }
                    .accessibilityIdentifier(LogbookBuddyFeedPresentation.loadMoreAccessibilityIdentifier)
            }

            Color.clear
                .frame(height: bottomInset)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityHidden(true)
        }
        .listStyle(.plain)
        .listRowSpacing(AppTheme.Spacing.sm)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .appHidesSystemTopScrollEdge()
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(edges: [.top, .bottom])
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { offset, _ in
            handleScrollOffset(offset, for: .buddyFeed)
        }
        .associatesRootTabBarMinimizeScroll(
            isActive: RootTabBarMinimizeScrollPresentation.shouldAssociate(
                pageScope: .buddyFeed,
                selectedScope: feedScopeSelection
            )
        )
        .logbookListScrollToTopTrigger(nonce: scrollToTopNonce)
        .accessibilityIdentifier(LogbookBuddyFeedPresentation.buddyFeedRootAccessibilityIdentifier)
        .logbookBuddyFeedPullToRefresh(topInset: topInset, action: onBuddyFeedRefresh)
    }

    private func logbookStoredEmptyState(topInset: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.lg) {
                Color.clear
                    .frame(height: topInset)
                    .accessibilityHidden(true)

                if let upcomingTripBanner {
                    logbookUpcomingTripBannerLink(upcomingTripBanner)
                        .padding(.horizontal, AppTheme.Spacing.lg)
                }

                LogbookStoredEmptyState()
            }
            .frame(maxWidth: .infinity)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { offset, _ in
            handleScrollOffset(offset, for: .myActivities)
        }
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(edges: [.top, .bottom])
        .associatesRootTabBarMinimizeScroll(
            isActive: RootTabBarMinimizeScrollPresentation.shouldAssociate(
                pageScope: .myActivities,
                selectedScope: feedScopeSelection
            )
        )
    }

    private func logbookDiveList(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        List {
            Color.clear
                .frame(height: topInset)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityHidden(true)

            if let upcomingTripBanner {
                logbookUpcomingTripBannerRow(upcomingTripBanner)
            }

            if let pendingActivityShareInvite {
                activityShareInviteBanner(pendingActivityShareInvite)
            }

            ForEach(items) { item in
                logbookListItem(item)
            }

            Color.clear
                .frame(height: bottomInset)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityHidden(true)
        }
        .listStyle(.plain)
        .listRowSpacing(AppTheme.Spacing.sm)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .appHidesSystemTopScrollEdge()
        .animation(nil, value: items.count)
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(edges: [.top, .bottom])
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { offset, _ in
            handleScrollOffset(offset, for: .myActivities)
        }
        .associatesRootTabBarMinimizeScroll(
            isActive: RootTabBarMinimizeScrollPresentation.shouldAssociate(
                pageScope: .myActivities,
                selectedScope: feedScopeSelection
            )
        )
        .logbookListScrollToTopTrigger(nonce: scrollToTopNonce)
    }

    private func logbookUpcomingTripBannerRow(_ banner: LogbookUpcomingTripBannerData) -> some View {
        logbookUpcomingTripBannerLink(banner)
            .listRowInsets(
                EdgeInsets(
                    top: 0,
                    leading: AppTheme.Spacing.lg,
                    bottom: AppTheme.Spacing.sm,
                    trailing: AppTheme.Spacing.lg
                )
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private func activityShareInviteBanner(_ invite: ActivityShareInviteMapping.InviteSnapshot) -> some View {
        ActivityShareInvitePrompt(invite: invite, dismissesOnFinish: false) {
            await onAcceptActivityShareInvite(invite)
        } onDecline: {
            await onDeclineActivityShareInvite(invite)
        }
        .listRowInsets(
            EdgeInsets(
                top: 0,
                leading: AppTheme.Spacing.lg,
                bottom: AppTheme.Spacing.sm,
                trailing: AppTheme.Spacing.lg
            )
        )
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func logbookListItem(_ item: LogbookListDisplayItem) -> some View {
        switch item {
        case .standalone(let row):
            logbookDiveRow(row)
        case .tripGroup(let group):
            logbookTripGroup(group)
        }
    }

    private func logbookTripGroup(_ group: LogbookTripGroupDisplayData) -> some View {
        LogbookTripGroupedDivesView(
            group: group,
            onOpenTrip: onOpenTrip,
            onOpenDive: onOpenDive,
            onOpenSnorkel: onOpenSnorkel,
            onSelectMediaPreview: onSelectMediaPreview
        )
        .equatable()
        .listRowInsets(
            EdgeInsets(
                top: 0,
                leading: AppTheme.Spacing.lg,
                bottom: 0,
                trailing: AppTheme.Spacing.lg
            )
        )
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func logbookDiveRow(_ row: DiveLogbookRowDisplayData) -> some View {
        switch row.activityKind {
        case .scubaDive:
            logbookActivityRowLink(row: row, route: .diveDetail(row.id))
        case .snorkel:
            logbookActivityRowLink(row: row, route: .snorkelDetail(row.id))
        }
    }

    private func logbookActivityRowLink(row: DiveLogbookRowDisplayData, route: LogbookRoute) -> some View {
        NavigationLink(value: route) {
            LogbookActivityRow(
                data: row,
                onTapMediaPreview: row.previewMediaPhotoID == nil
                    ? nil
                    : { onSelectMediaPreview(row) }
            )
            .equatable()
        }
        .buttonStyle(.plain)
        .navigationLinkIndicatorVisibility(.hidden)
        .listRowInsets(
            EdgeInsets(
                top: 0,
                leading: AppTheme.Spacing.lg,
                bottom: 0,
                trailing: AppTheme.Spacing.lg
            )
        )
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func logbookUpcomingTripBannerLink(_ banner: LogbookUpcomingTripBannerData) -> some View {
        NavigationLink(value: LogbookRoute.tripDetail(banner.tripID)) {
            LogbookUpcomingTripBannerView(data: banner)
        }
        .buttonStyle(.plain)
        .navigationLinkIndicatorVisibility(.hidden)
    }
}

private struct LogbookMyActivitiesKindFilterEmptyState: View {
    let filter: LogbookMyActivitiesKindFilter

    var body: some View {
        VStack(spacing: AppTheme.Spacing.lg) {
            Spacer(minLength: AppTheme.Spacing.lg)

            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 48))
                .foregroundStyle(AppTheme.Colors.accent.opacity(0.85))

            Text(LogbookMyActivitiesKindFilterPresentation.emptyStateTitle(filter: filter))
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .multilineTextAlignment(.center)

            Text(LogbookMyActivitiesKindFilterPresentation.emptyStateMessage(filter: filter))
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppTheme.Spacing.lg)

            Spacer()
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
    }
}

private struct LogbookBuddyFeedEmptyState: View {
    let kind: LogbookBuddyFeedPresentation.EmptyKind

    var body: some View {
        VStack(spacing: AppTheme.Spacing.lg) {
            Spacer(minLength: AppTheme.Spacing.lg)

            Image(systemName: iconName)
                .font(.system(size: 48))
                .foregroundStyle(AppTheme.Colors.accent.opacity(0.85))

            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .multilineTextAlignment(.center)

            Text(message)
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppTheme.Spacing.lg)

            if let buttonTitle = LogbookBuddyFeedPresentation.openFriendsButtonTitle(for: kind) {
                NavigationLink(value: LogbookRoute.friends) {
                    Text(buttonTitle)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, AppTheme.Spacing.md)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .logYourFirstDiveGlassButtonChrome()
                .accessibilityIdentifier(LogbookBuddyFeedPresentation.openFriendsButtonAccessibilityIdentifier)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var iconName: String {
        switch kind {
        case .noFriends, .noSharedDives:
            "person.2.slash"
        case .unavailable:
            "wifi.exclamationmark"
        }
    }

    private var accessibilitySummary: String {
        if let buttonTitle = LogbookBuddyFeedPresentation.openFriendsButtonTitle(for: kind) {
            return "\(title). \(message). \(buttonTitle)."
        }
        return "\(title). \(message)"
    }

    private var title: String {
        switch kind {
        case .noFriends:
            LogbookBuddyFeedPresentation.noFriendsTitle
        case .noSharedDives:
            LogbookBuddyFeedPresentation.noActivitiesTitle
        case .unavailable:
            LogbookBuddyFeedPresentation.unavailableTitle
        }
    }

    private var message: String {
        switch kind {
        case .noFriends:
            LogbookBuddyFeedPresentation.noFriendsMessage
        case .noSharedDives:
            LogbookBuddyFeedPresentation.noActivitiesMessage
        case .unavailable:
            GoDiveFriendsPresentation.firebaseUnavailableMessage
        }
    }
}

private struct LogbookStoredEmptyState: View {
    var body: some View {
        VStack(spacing: AppTheme.Spacing.lg) {
            Spacer(minLength: AppTheme.Spacing.lg)

            Image(systemName: "water.waves")
                .font(.system(size: 48))
                .foregroundStyle(AppTheme.Colors.accent.opacity(0.85))

            Text("No dives in your log yet")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .multilineTextAlignment(.center)

            Text("Tap + in the corner to import a dive (.fit or .uddf). Other sources will list dives here the same way as we add them.")
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppTheme.Spacing.lg)

            NavigationLink(value: LogbookRoute.addActivity) {
                LogYourFirstDiveGlassButtonLabel()
            }
            .logYourFirstDiveGlassButtonChrome()
            .accessibilityIdentifier("Logbook.Empty.LogFirstDive")

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    LogbookView(ownerProfileID: nil)
        .environment(RootTabSelectionStore())
}
