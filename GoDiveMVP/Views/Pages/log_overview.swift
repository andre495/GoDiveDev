import Combine
import SwiftData
import SwiftUI

struct LogOverviewView: View {
    @Environment(AccountSession.self) private var accountSession
    @Environment(\.diveDisplayUnitSystem) private var diveDisplayUnitSystem
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.isCelebrationShellPrewarmActive) private var isCelebrationShellPrewarmActive

    @Query private var ownerDiveActivities: [DiveActivity]
    @Query private var ownerSnorkelActivities: [SnorkelActivity]
    @Query private var ownerDiveBuddies: [DiveBuddy]

    /// Owner-tagged species only (overlays / leaderboard) — not the full Field Guide catalog.
    @State private var marineLifeCatalog: [MarineLife] = []
    /// Off-main uuid→commonName map for enrich capture (avoids binding thousands of **`MarineLife`** rows).
    @State private var marineLifeCommonNameByUUID: [String: String] = [:]
    @State private var diveSiteCatalog: [DiveSite] = []
    @State private var userDiveSites: [UserDiveSite] = []
    @State private var hasLoadedNavigationCatalogs = false

    private let ownerProfileID: UUID?

    @Binding private var pendingRoute: HomeRoute?

    @State private var path: [HomeRoute] = []
    @State private var carouselHighlights: [HomeMediaHighlight] = []
    @State private var homeAggregate = HomeOverviewAggregate.empty
    @State private var lastCarouselFingerprint = 0
    @State private var lastCarouselTagFingerprint = 0
    @State private var hasCarouselSessionWarmCompleted = false
    /// False until the launch media-index pass finishes — avoids a false “Add Media…” CTA flash.
    @State private var hasResolvedLaunchCarousel = false
    @State private var hasPerformedInitialHomeBuild = false
    @State private var homeOverviewRebuildGeneration = 0
    @State private var selfBuddyID: UUID?
    @State private var homeHeroInteractionOverlayActive = false
    @State private var homeMarineLifeOverlayActive = false
    @State private var homeMarineLifeOverlayCloseRequestID = 0
    @State private var frozenHomeRootViewportHeight: CGFloat?
    @State private var homeNotificationItems: [HomeNotificationsPresentation.Item] = []
    @State private var hasFetchedNotificationsBadge = false
    @AppStorage(AppUserSettings.automaticallyRenumberDivesKey) private var automaticallyRenumberDives = true

    private var buddyRosterFingerprint: Int {
        HomeBuddyRosterRefreshToken.fingerprint(
            buddies: ownerDiveBuddies.map {
                HomeBuddyRosterRefreshToken.BuddyRow(
                    id: $0.id,
                    displayName: $0.displayName,
                    profilePhoto: $0.profilePhoto,
                    userUploadedProfilePhoto: $0.userUploadedProfilePhoto,
                    linkedPhotoURL: $0.linkedPhotoURL
                )
            }
        )
    }

    private var isHomeNavigationStackAtRoot: Bool {
        path.isEmpty
    }

    private enum Layout {
        static let profileAvatarDiameter = BlueSheetTopChromePresentation.homeProfileAvatarDiameter
    }

    /// Sentinel owner id so **`@Query`** returns no rows when signed out (matches Logbook).
    private static let noOwnerQueryToken = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    init(
        ownerProfileID: UUID?,
        pendingRoute: Binding<HomeRoute?> = .constant(nil)
    ) {
        self.ownerProfileID = ownerProfileID
        _pendingRoute = pendingRoute
        let filterOwnerID = ownerProfileID ?? Self.noOwnerQueryToken
        _ownerDiveActivities = Query(
            filter: #Predicate<DiveActivity> { $0.ownerProfileID == filterOwnerID },
            sort: [
                SortDescriptor(\DiveActivity.startTime, order: .reverse),
                SortDescriptor(\DiveActivity.id, order: .forward),
            ]
        )
        _ownerSnorkelActivities = Query(
            filter: #Predicate<SnorkelActivity> { $0.ownerProfileID == filterOwnerID },
            sort: [
                SortDescriptor(\SnorkelActivity.startTime, order: .reverse),
                SortDescriptor(\SnorkelActivity.id, order: .forward),
            ]
        )
        _ownerDiveBuddies = Query(
            filter: #Predicate<DiveBuddy> { $0.ownerProfileID == filterOwnerID },
            sort: [SortDescriptor(\DiveBuddy.displayName, order: .forward)]
        )
    }

    private var showsHomeBuddyLeaderboard: Bool {
        HomeBuddyLeaderboardPresentation.shouldShow(
            diveCount: homeAggregate.diveStatsInputs.count,
            entries: homeAggregate.buddyLeaderboard
        )
    }

    @ViewBuilder
    private func homeDashboard() -> some View {
        let seamInputs = HomeTabRootLayoutPresentation.seamInputs(
            showsBuddyLeaderboard: showsHomeBuddyLeaderboard
        )
        let statsContentHeight = seamInputs.statsPanelContentHeight

        BlueSheetTabRootPage(
            configuration: .tabRoot(accessibilityRootIdentifier: "GoDive.Home"),
            seamInputs: seamInputs,
            isNavigationStackAtRoot: isHomeNavigationStackAtRoot,
            allowsTopChromeHitTesting: HomeMediaCarouselPresentation.allowsHomeTopChromeHitTesting(
                showsMarineLifeOverlay: homeMarineLifeOverlayActive,
                homeHeroInteractionOverlayActive: homeHeroInteractionOverlayActive
            ),
            onLayoutResolved: { layout in
                HomeOverviewLayoutAnchor.publishHomeTabRootLayout(
                    layout,
                    statsPanelContentHeight: statsContentHeight,
                    showsBuddyLeaderboard: seamInputs.showsBuddyLeaderboard
                )
            },
            frozenRootViewportHeight: $frozenHomeRootViewportHeight
        ) { context in
            homeTabRootHeroBand(context: context)
        } heroOverlay: { _ in
            EmptyView()
        } panelContent: { _ in
            homeStatsPanelContent
        } topChrome: { safeTop, topInset, _ in
            BlueSheetHomeTopChrome(
                safeTop: safeTop,
                topInset: topInset,
                title: "Home",
                trailingContent: { homeProfileHeaderButton },
                leadingContent: {
                    if HomeMediaCarouselPresentation.shouldShowHomeNotificationsBell(
                        showsMarineLifeOverlay: homeMarineLifeOverlayActive
                    ) {
                        homeNotificationsBellButton
                    } else {
                        homeMarineLifeOverlayCloseButton
                    }
                }
            )
        }
        .animation(nil, value: carouselHighlights.isEmpty)
        .animation(nil, value: showsHomeBuddyLeaderboard)
        .animation(.snappy(duration: 0.18), value: homeMarineLifeOverlayActive)
    }

    var body: some View {
        NavigationStack(path: $path) {
            homeDashboard()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onPreferenceChange(HomeHeroInteractionOverlayKey.self) { homeHeroInteractionOverlayActive = $0 }
            .onPreferenceChange(HomeMarineLifeOverlayActiveKey.self) { homeMarineLifeOverlayActive = $0 }
            .toolbar(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationInteractivePopGestureForHiddenNavBar()
            .navigationDestination(for: HomeRoute.self, destination: homeDestination)
            .restoresRootTabBarWhenStackIsEmpty(isHomeNavigationStackAtRoot)
            .coalescesNavigationStackPathDuplicates($path)
            .animation(nil, value: path.count)
            .modifier(
                HomePendingRouteAndAppearModifier(
                    pendingRoute: $pendingRoute,
                    path: $path,
                    onAppearHome: handleHomeRootAppear
                )
            )
            .task(id: ownerProfileID) {
                // Defer name-map + dive-site bind — full MarineLife bind is Field Guide / on-demand only.
                let catalogDefer = AppLaunchPostOverlayPresentation.postChromeCatalogBindDeferNanoseconds
                if catalogDefer > 0 {
                    try? await Task.sleep(nanoseconds: catalogDefer)
                }
                guard !Task.isCancelled else { return }
                AppLaunchTimelineLog.event(
                    "home.catalog_names_deferred_begin",
                    "deferMs=\(catalogDefer / 1_000_000)"
                )
                let neededEnrichRebuild = marineLifeCommonNameByUUID.isEmpty
                await reloadHomeNavigationCatalogsIfNeeded()
                guard !Task.isCancelled else { return }
                if neededEnrichRebuild, !marineLifeCommonNameByUUID.isEmpty {
                    scheduleHomeOverviewRebuild(immediate: true)
                }
            }
            .task(id: ownerProfileID) {
                await refreshNotificationsBadgeIfNeeded()
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: GoDiveSharedMediaUploadFailureBellStore.didChangeNotification
                )
            ) { _ in
                let ownerUID = GoDiveFirestoreUserProfileMapping.loadCachedFirebaseUID() ?? ""
                homeNotificationItems = HomeNotificationsPresentation.replacingSharedMediaUploadFailures(
                    GoDiveSharedMediaUploadFailureBellStore.records(ownerUID: ownerUID),
                    in: homeNotificationItems
                )
            }
            .onChange(of: path.count) { oldCount, newCount in
                if newCount == 0, oldCount > 0 {
                    handleReturnToHomeRoot()
                }
            }
            .onChange(of: path) { oldPath, newPath in
                DiveActivityOverviewUIStatePresentation.discardSessionsLeavingStack(
                    previousDiveIDs: DiveActivityOverviewUIStatePresentation.diveActivityIDs(
                        inHomePath: oldPath
                    ),
                    currentDiveIDs: DiveActivityOverviewUIStatePresentation.diveActivityIDs(
                        inHomePath: newPath
                    )
                )
            }
            .onChange(of: ownerDiveActivities.count, handleOwnerDiveActivityCountChange)
            .onChange(of: automaticallyRenumberDives) { _, _ in scheduleHomeOverviewRebuild() }
            .onChange(of: buddyRosterFingerprint) { _, _ in scheduleHomeOverviewRebuild() }
            .onReceive(
                NotificationCenter.default
                    .publisher(for: .diveBuddyRosterDidChange)
                    .receive(on: RunLoop.main)
            ) { _ in
                scheduleHomeOverviewRebuild()
            }
            .onReceive(
                NotificationCenter.default
                    .publisher(for: .diveSiteLinksDidChange)
                    .receive(on: RunLoop.main)
            ) { _ in
                scheduleHomeOverviewRebuild(immediate: true)
            }
            .onReceive(
                NotificationCenter.default
                    .publisher(for: .diveActivityMediaDidChange)
                    .receive(on: RunLoop.main)
            ) { _ in
                scheduleHomeOverviewRebuild()
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    handleHomeForegroundActivation()
                default:
                    break
                }
            }
        }
        .environment(\.openCatalogDiveSiteDetail) { siteID in
            pushHome(.diveSite(siteID))
            TripDetailMapNavigationDebug.parentStackAppendedRoute(
                stack: .home,
                siteID: siteID,
                pathCountAfterAppend: path.count
            )
        }
        .environment(\.openCatalogMarineLifeDetail) { marineLifeUUID in
            pushHome(.marineLife(marineLifeUUID))
        }
        .environment(\.openTripPlanner) {
            pushHome(.tripPlanner)
        }
        .environment(\.openTripDetail) { tripID in
            pushHome(.tripDetail(tripID))
        }
        .environment(\.openTripDetailMedia) { launch in
            pushHome(.tripDetailMedia(tripID: launch.tripID, mediaID: launch.mediaID))
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: ActivityDeleteSuccessPresentation.didDeleteNotification
            )
        ) { notification in
            guard let activityID = ActivityDeleteSuccessPresentation.activityID(from: notification) else {
                return
            }
            path = ActivityDeleteSuccessPresentation.homePathByRemovingActivity(
                path,
                activityID: activityID
            )
        }
    }

    private var profilePhotoForHeader: Data? {
        accountSession.currentProfile?.profilePhoto
    }

    private var hasUnreadNotifications: Bool {
        HomeNotificationsPresentation.hasUnread(
            items: homeNotificationItems,
            lastSeenAt: ownerProfileID.flatMap {
                HomeNotificationsLastSeenStore.lastSeenAt(ownerProfileID: $0)
            }
        )
    }

    private var homeNotificationsBellButton: some View {
        Button {
            pushHome(.notifications)
        } label: {
            Image(systemName: "bell")
                .appToolbarIconButtonLabel()
                .overlay(alignment: .topTrailing) {
                    if hasUnreadNotifications {
                        Circle()
                            .fill(AppTheme.Colors.accent)
                            .frame(width: 9, height: 9)
                            .offset(x: 2, y: -2)
                    }
                }
        }
        .appStandaloneIconButtonStyle()
        .foregroundStyle(.white)
        .accessibilityLabel("Notifications")
        .accessibilityIdentifier(HomeNotificationsPresentation.bellAccessibilityIdentifier)
    }

    private var homeMarineLifeOverlayCloseButton: some View {
        Button {
            homeMarineLifeOverlayCloseRequestID += 1
        } label: {
            Image(systemName: "xmark")
                .appToolbarIconButtonLabel()
        }
        .appStandaloneIconButtonStyle()
        .foregroundStyle(.white)
        .accessibilityLabel("Close marine life overview")
        .accessibilityIdentifier("Home.MediaCarousel.MarineLifeOverlay.Close")
    }

    /// One deferred fetch per profile session so the bell badge reflects unseen
    /// buddy notifications without blocking Home's first frame.
    private func refreshNotificationsBadgeIfNeeded() async {
        guard ownerProfileID != nil, !hasFetchedNotificationsBadge else { return }
        hasFetchedNotificationsBadge = true
        try? await Task.sleep(for: .seconds(1.5))
        guard !Task.isCancelled else {
            hasFetchedNotificationsBadge = false
            return
        }
        async let ownedSocialTask = HomeNotificationsOwnedSocialSync.fetchEvents()
        // Await on the main actor (not `async let`) so `ModelContext` is not sent across isolation.
        let snapshot = await GoDiveSharedDiveProjectionSync.fetchBuddyFeedSnapshot(
            modelContext: modelContext
        )
        async let mentionTask = HomeNotificationsMentionSync.fetchEvents(feedRows: snapshot.rows)
        let ownedSocial = await ownedSocialTask
        let mentions = await mentionTask
        let firebaseUID = GoDiveFirestoreUserProfileMapping.loadCachedFirebaseUID()
        homeNotificationItems = HomeNotificationsPresentation.items(
            friends: snapshot.friends,
            activityRows: snapshot.rows,
            ownedSocialEvents: ownedSocial,
            mentionEvents: mentions,
            sharedMediaUploadFailures: GoDiveSharedMediaUploadFailureBellStore.records(
                ownerUID: firebaseUID ?? ""
            ),
            currentFirebaseUID: firebaseUID
        )
    }

    private var homeProfileHeaderButton: some View {
        Button {
            pushHome(.profile)
        } label: {
            ProfileAvatarView(
                profilePhoto: profilePhotoForHeader,
                diameter: Layout.profileAvatarDiameter
            )
            .frame(width: Layout.profileAvatarDiameter, height: Layout.profileAvatarDiameter)
            .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Profile")
        .accessibilityIdentifier("Home.ProfileLink")
    }

    @ViewBuilder
    private func homeTabRootHeroBand(context: BlueSheetHeaderPageLayoutContext) -> some View {
        BlueSheetDetailHeroBandFill(
            accessibilityIdentifier: carouselHighlights.isEmpty
                ? "Home.MediaCarousel.Empty.Hero"
                : "Home.MediaCarousel.Hero"
        ) {
            if carouselHighlights.isEmpty {
                // Until the launch index resolves, keep a quiet gradient (no spinner / false empty CTA).
                if HomeLaunchCarouselHeroPresentation.showsQuietUnresolvedHero(
                    hasResolvedLaunchCarousel: hasResolvedLaunchCarousel,
                    hasLoggedActivities: !ownerDiveActivities.isEmpty,
                    hasCarouselHighlights: false
                ) {
                    HomeMediaCarouselQuietHeroFill(
                        containerWidth: context.geometryWidth,
                        topSafeAreaInset: context.heroTopSafeAreaInset,
                        headerOverlayHeight: context.topInset,
                        heroBandHeight: context.heroHeight
                    )
                } else {
                    HomeMediaCarouselEmptyPlaceholder(
                        containerWidth: context.geometryWidth,
                        topSafeAreaInset: context.heroTopSafeAreaInset,
                        headerOverlayHeight: context.topInset,
                        heroBandHeight: context.heroHeight,
                        context: ownerDiveActivities.isEmpty ? .noLoggedActivities : .noMediaYet
                    )
                }
            } else {
                homeCarouselContent(context: context)
            }
        }
    }

    @ViewBuilder
    private func homeCarouselContent(context: BlueSheetHeaderPageLayoutContext) -> some View {
        HomeMediaCarouselSection(
            highlights: carouselHighlights,
            mediaByID: homeAggregate.mediaByID,
            sightings: homeAggregate.ownerSightings,
            marineLifeCatalog: marineLifeCatalog,
            taggedBuddyRowsByMediaID: homeAggregate.taggedBuddyRowsByMediaID,
            ownerProfileID: ownerProfileID,
            containerWidth: context.geometryWidth,
            topSafeAreaInset: context.heroTopSafeAreaInset,
            headerOverlayHeight: context.topInset,
            heroBandHeight: context.heroHeight,
            appliesTopSafeAreaBleed: false,
            selfBuddyID: selfBuddyID,
            isHeroPlaybackActive: isHomeNavigationStackAtRoot,
            marineLifeOverlayCloseRequestID: homeMarineLifeOverlayCloseRequestID,
            onOpenDive: { pushHome(.diveDetail($0)) },
            onOpenMedia: { diveID, mediaID in pushHome(.diveMedia(diveID: diveID, mediaID: mediaID)) },
            onOpenBuddy: openBuddyOrProfile
        )
    }

    private func openBuddyOrProfile(buddyID: UUID) {
        if DiveBuddySelfRepresentation.isSelfBuddyID(buddyID, selfBuddyID: selfBuddyID) {
            pushHome(.profile)
        } else {
            pushHome(.diveBuddy(buddyID))
        }
    }

    @ViewBuilder
    private var homeStatsPanelContent: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            HomeLifetimeStatsSection(
                stats: homeAggregate.lifetimeStats,
                myActivitiesSummary: homeAggregate.myActivitiesSummary,
                buddyLeaderboard: homeAggregate.buddyLeaderboard,
                unitSystem: diveDisplayUnitSystem,
                onOpenLeaderboard: { pushHome(.lifetimeStatsLeaderboard($0)) },
                onOpenBuddy: openBuddyOrProfile
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func ownedSharedActivityDestination(
        activityID: UUID,
        activityKind: FriendSharedActivityKind,
        opensComments: Bool
    ) -> some View {
        switch activityKind {
        case .scubaDive:
            if let activity = ownerDiveActivities.first(where: { $0.id == activityID }) {
                ViewSingleActivity(
                    activity: activity,
                    opensCommentsOnAppear: opensComments
                )
            } else {
                ActivityMissingDestinationPopView {
                    path = ActivityDeleteSuccessPresentation.homePathByRemovingActivity(
                        path,
                        activityID: activityID
                    )
                }
            }
        case .snorkel:
            if let activity = ownerSnorkelActivities.first(where: { $0.id == activityID }) {
                ViewSingleSnorkelActivity(
                    activity: activity,
                    opensCommentsOnAppear: opensComments
                )
            } else {
                ActivityMissingDestinationPopView {
                    path = ActivityDeleteSuccessPresentation.homePathByRemovingActivity(
                        path,
                        activityID: activityID
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func homeDestination(for route: HomeRoute) -> some View {
        switch route {
        case .profile:
            ProfileView(ownerProfileID: ownerProfileID)
        case .tripPlanner:
            TripPlannerView()
        case .tripDetail(let tripID):
            TripDetailStackNavigationPresentation.tripDetailDestination(tripID: tripID)
        case .tripDetailMedia(let tripID, let mediaID):
            TripDetailStackNavigationPresentation.tripDetailDestination(
                tripID: tripID,
                initialContentPage: .media,
                initialSelectedMediaID: mediaID
            )
        case .diveDetail(let id):
            if let activity = ownerDiveActivities.first(where: { $0.id == id }) {
                ViewSingleActivity(activity: activity)
            } else {
                ActivityMissingDestinationPopView {
                    path = ActivityDeleteSuccessPresentation.homePathByRemovingActivity(
                        path,
                        activityID: id
                    )
                }
            }
        case .diveMedia(let diveID, let mediaID):
            if let activity = ownerDiveActivities.first(where: { $0.id == diveID }) {
                ViewSingleActivity(activity: activity, initialMediaFocusID: mediaID)
            } else {
                ActivityMissingDestinationPopView {
                    path = ActivityDeleteSuccessPresentation.homePathByRemovingActivity(
                        path,
                        activityID: diveID
                    )
                }
            }
        case .diveSite(let siteID):
            ExploreDiveSiteDetailHost(
                siteID: siteID,
                ownerProfileID: ownerProfileID,
                onOpenDive: { pushHome(.diveDetail($0)) }
            )
        case .marineLife(let uuid):
            if let species = marineLifeCatalog.first(where: { $0.uuid == uuid })
                ?? MarineLifeCatalogLoader.bindModel(uuid: uuid, modelContext: modelContext) {
                FieldGuideMarineLifeDetailView(
                    species: species,
                    ownerProfileID: ownerProfileID
                ) { activityID in
                    pushHome(.diveDetail(activityID))
                }
            } else {
                missingDestinationLabel("This species is no longer in the catalog.")
            }
        case .diveBuddy(let buddyID):
            if DiveBuddySelfRepresentation.isSelfBuddyID(buddyID, selfBuddyID: selfBuddyID) {
                ProfileView(ownerProfileID: ownerProfileID)
            } else if let buddy = ownerDiveBuddies.first(where: { $0.id == buddyID }) {
                DiveBuddyOrFriendDetailView(buddy: buddy)
                    .hidesBottomTabBarWhenPushed()
            } else {
                missingDestinationLabel("This buddy is no longer on your roster.")
            }
        case .notifications:
            HomeNotificationsView(
                ownerProfileID: ownerProfileID,
                onOpenFriend: { pushHome(.friendProfile($0)) },
                onOpenActivity: { pushHome(.buddySharedActivity($0)) },
                onOpenOwnedActivity: { target in
                    pushHome(
                        .ownedSharedActivity(
                            activityID: target.activityID,
                            activityKind: target.activityKind,
                            opensComments: target.opensComments
                        )
                    )
                },
                onOpenMention: { target in
                    switch target.destination {
                    case .owned(let owned):
                        pushHome(
                            .ownedSharedActivity(
                                activityID: owned.activityID,
                                activityKind: owned.activityKind,
                                opensComments: owned.opensComments
                            )
                        )
                    case .shared(let row):
                        pushHome(.buddySharedActivity(row, opensComments: true))
                    }
                },
                onOpenTripShareInvite: { target in
                    pushHome(.tripDetail(target.localTripID))
                },
                onOpenSharedMediaUploadSettings: { activityID in
                    let isScubaDive = ownerDiveActivities.contains { $0.id == activityID }
                    let isSnorkel = ownerSnorkelActivities.contains { $0.id == activityID }
                    guard let kind = GoDiveSharedMediaUploadFailureNotificationPresentation.activityKind(
                        isScubaDive: isScubaDive,
                        isSnorkel: isSnorkel
                    ) else { return }
                    GoDiveActivitySettingsDeepLinkStore.shared.setPending(activityID: activityID)
                    let route = HomeRoute.ownedSharedActivity(
                        activityID: activityID,
                        activityKind: kind
                    )
                    let pushed = NavigationStackPushCoalescing.append(route, to: &path)
                    if !pushed {
                        NotificationCenter.default.post(
                            name: GoDiveSharedMediaUploadFailureNotificationPresentation.openActivitySettingsNotification,
                            object: activityID
                        )
                    }
                }
            )
        case .friendProfile(let friend):
            FriendProfileView(
                friend: friend,
                onAcceptedActivityShare: openAcceptedActivityShare
            )
        case .equipmentDetail(let equipmentID):
            HomeEquipmentDetailDestination(
                equipmentID: equipmentID,
                ownerProfileID: ownerProfileID
            )
        case .buddySharedActivity(let row, let opensComments):
            FriendSharedDiveDetailView(
                dive: row.dive,
                friendName: row.friendDisplayName,
                friendPhotoURL: row.friendPhotoURL,
                friendUID: row.friendUID,
                opensCommentsOnAppear: opensComments,
                onOpenFriendProfile: {
                    pushHome(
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
        case .ownedSharedActivity(let activityID, let activityKind, let opensComments):
            ownedSharedActivityDestination(
                activityID: activityID,
                activityKind: activityKind,
                opensComments: opensComments
            )
        case .lifetimeStatsLeaderboard(let kind):
            HomeLifetimeStatsLeaderboardView(
                kind: kind,
                diveStatsInputs: homeAggregate.diveStatsInputs,
                activities: ownerDiveActivities,
                diveSites: diveSiteCatalog,
                userDiveSites: userDiveSites,
                marineLifeCatalog: marineLifeCatalog,
                unitSystem: diveDisplayUnitSystem,
                automaticallyRenumberDives: automaticallyRenumberDives,
                sightings: homeAggregate.sightingCountInputs,
                onOpenDive: { pushHome(.diveDetail($0)) },
                onOpenSite: { pushHome(.diveSite($0)) },
                onOpenSpecies: { pushHome(.marineLife($0)) }
            )
        }
    }


    private func missingDestinationLabel(_ message: String) -> some View {
        Text(message)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding()
    }

    private func handleHomeRootAppear() {
        switch HomeRootAppearPresentation.handleRootAppearAction(
            hasPerformedInitialHomeBuild: hasPerformedInitialHomeBuild
        ) {
        case .scheduleImmediateInitialRebuild:
            AppLaunchTimelineLog.homeRootAppear(
                initialBuild: true,
                ownerDiveQueryCount: ownerDiveActivities.count
            )
            if isCelebrationShellPrewarmActive {
                SignInCelebrationTransitionDiagnostics.mark("Home_handleHomeRootAppear_initial_rebuild_during_prewarm")
            } else {
                SignInCelebrationTransitionDiagnostics.mark("Home_handleHomeRootAppear_initial_rebuild")
            }
            // Mark warm only after the first rebuild finishes — marking early let return/foreground
            // skip while Home still showed **`HomeOverviewAggregate.empty`**.
            scheduleHomeOverviewRebuild(immediate: true, source: .initialRootAppear)
            scheduleHomeChromeReadyFailsafeIfNeeded()
        case .handleReturnToRoot:
            AppLaunchTimelineLog.homeRootAppear(
                initialBuild: false,
                ownerDiveQueryCount: ownerDiveActivities.count
            )
            handleReturnToHomeRoot()
        }
    }

    private func handleReturnToHomeRoot() {
        let hasWarmAggregate = HomeReturnNavigationPresentation.hasWarmAggregate(
            hasPerformedInitialBuild: hasPerformedInitialHomeBuild
        )
        if HomeReturnNavigationPresentation.shouldSkipFullRebuildOnReturn(
            hasPerformedInitialBuild: hasPerformedInitialHomeBuild,
            hasWarmAggregate: hasWarmAggregate
        ) {
            scheduleCarouselWarmupIfNeeded(using: homeAggregate)
            return
        }
        scheduleHomeOverviewRebuild(immediate: true)
    }

    private func handleHomeForegroundActivation() {
        guard hasPerformedInitialHomeBuild else {
            scheduleHomeOverviewRebuild(immediate: true)
            return
        }
        let hasWarmAggregate = HomeReturnNavigationPresentation.hasWarmAggregate(
            hasPerformedInitialBuild: hasPerformedInitialHomeBuild
        )
        if HomeReturnNavigationPresentation.shouldSkipFullRebuildOnForegroundActivation(
            hasPerformedInitialBuild: hasPerformedInitialHomeBuild,
            hasWarmAggregate: hasWarmAggregate
        ) {
            scheduleCarouselWarmupIfNeeded(using: homeAggregate)
            return
        }
        scheduleHomeOverviewRebuild()
    }

    private func handleOwnerDiveActivityCountChange(oldCount: Int, newCount: Int) {
        AppLaunchTimelineLog.homeOwnerQueryCountChanged(from: oldCount, to: newCount)
        // Ownership heal after splash can populate an empty Home — rebuild immediately.
        let immediate = oldCount == 0 && newCount > 0
        scheduleHomeOverviewRebuild(immediate: immediate)
    }

    private func scheduleHomeOverviewRebuild(
        debounceNanoseconds: UInt64 = 80_000_000,
        immediate: Bool = false,
        source: HomeOverviewRebuildPresentation.Source = .incidental
    ) {
        if HomeOverviewRebuildPresentation.shouldSkipSchedule(
            isCelebrationShellPrewarmActive: isCelebrationShellPrewarmActive,
            hasPerformedInitialHomeBuild: hasPerformedInitialHomeBuild,
            source: source
        ) {
            AppLaunchTimelineLog.event(
                "home.rebuild_skipped",
                "source=\(source) prewarm=\(isCelebrationShellPrewarmActive) hadInitial=\(hasPerformedInitialHomeBuild)"
            )
            return
        }
        AppLaunchTimelineLog.homeRebuildScheduled(
            source: "\(source)",
            immediate: immediate,
            queryDives: ownerDiveActivities.count
        )
        homeOverviewRebuildGeneration += 1
        let generation = homeOverviewRebuildGeneration

        let launchDefer = HomeOverviewRebuildPresentation.initialLaunchDebounceNanoseconds(
            immediate: immediate,
            source: source
        )
        Task {
            if immediate, launchDefer == 0 {
                await HomeOverviewRebuildScheduler.shared.runImmediately {
                    await performHomeOverviewRebuild(generation: generation)
                }
            } else {
                let nanos = launchDefer > 0 ? launchDefer : debounceNanoseconds
                await HomeOverviewRebuildScheduler.shared.schedule(
                    debounceNanoseconds: nanos
                ) {
                    await performHomeOverviewRebuild(generation: generation)
                }
            }
        }
    }

    @MainActor
    private func performHomeOverviewRebuild(generation: Int) async {
        guard generation == homeOverviewRebuildGeneration else { return }
        let signpostID = SignInCelebrationTransitionDiagnostics.begin(.homeOverviewRebuild)
        await rebuildHomeOverviewAsync(generation: generation)
        SignInCelebrationTransitionDiagnostics.end(.homeOverviewRebuild, signpostID: signpostID)
    }

    @MainActor
    private func rebuildHomeOverviewAsync(generation: Int) async {
        // Do **not** await the full marine-life catalog before the first aggregate — that blocked
        // stats + carousel (empty Home) while thousands of catalog rows bound on the main actor.
        let ownerProfile = accountSession.currentProfile
        selfBuddyID = DiveBuddySelfRepresentation.resolveSelfBuddyID(
            owner: ownerProfile,
            modelContext: modelContext
        )

        let wasInitial = !hasPerformedInitialHomeBuild
        let useLaunchPath = HomeOverviewFirstPaintPresentation.shouldUseTwoPhaseInitialRebuild(
            hasPerformedInitialHomeBuild: hasPerformedInitialHomeBuild,
            ownerDiveActivityCount: ownerDiveActivities.count
        )

        if useLaunchPath {
            // Top Species / Top Buddies paint with first chrome — denormalized sightings + thin name map.
            let launch = await HomeOverviewAggregateBuilder.buildLaunchAsync(
                activities: ownerDiveActivities,
                buddyRoster: ownerDiveBuddies,
                automaticallyRenumberDives: automaticallyRenumberDives,
                displayUnits: diveDisplayUnitSystem,
                ownerProfileID: ownerProfileID,
                ownerProfile: ownerProfile,
                modelContext: modelContext,
                commonNameByUUID: marineLifeCommonNameByUUID
            )
            guard generation == homeOverviewRebuildGeneration else { return }
            homeAggregate = launch.aggregate
            if !launch.commonNameByUUID.isEmpty {
                marineLifeCommonNameByUUID.merge(launch.commonNameByUUID) { _, new in new }
            }
            // Keep **`hasPerformedInitialHomeBuild`** false until chrome is marked ready so incidental
            // rebuilds stay skipped and cannot cancel this path before splash dismiss.
            if let ownerProfileID {
                OwnerDiveIndexSessionCache.publish(
                    activities: ownerDiveActivities,
                    ownerProfileID: ownerProfileID
                )
            }
            AppLaunchTimelineLog.homeStatsApplied(
                queryDives: ownerDiveActivities.count,
                aggregateDives: launch.aggregate.diveStatsInputs.count
            )

            // Start media-index fetch under splash so soft previews can paint ASAP after chrome.
            let launchAggregate = launch.aggregate
            let ownerDiveIDs = Set(ownerDiveActivities.map(\.id))
            let container = modelContext.container
            if ownerDiveActivities.isEmpty {
                hasResolvedLaunchCarousel = true
            }
            let mediaSeedsTask = Task.detached(priority: .userInitiated) {
                let context = ModelContext(container)
                let idList = Array(ownerDiveIDs)
                let diveDescriptor = FetchDescriptor<DiveActivity>(
                    predicate: #Predicate<DiveActivity> { idList.contains($0.id) }
                )
                let backgroundActivities = (try? context.fetch(diveDescriptor)) ?? []
                return HomeDiveScalarSeeding.mediaPhotoSeeds(
                    ownerDiveIDs: ownerDiveIDs,
                    activities: backgroundActivities,
                    modelContext: context
                )
            }

            await Task.yield()
            guard generation == homeOverviewRebuildGeneration else { return }

            // Dismiss splash after lifetime stats — soft carousel previews apply when the index returns.
            if HomeLaunchChromePresentation.shouldMarkChromeReadyAfterLaunchStats(
                isAlreadyReady: accountSession.isHomeLaunchChromeReady
            ) {
                accountSession.markHomeLaunchChromeReady()
            }
            hasPerformedInitialHomeBuild = true
            await Task.yield()
            guard generation == homeOverviewRebuildGeneration else { return }

            let activities = ownerDiveActivities
            let buddies = ownerDiveBuddies
            let commonNames = marineLifeCommonNameByUUID
            let renumber = automaticallyRenumberDives
            let units = diveDisplayUnitSystem
            let ownerID = ownerProfileID
            let profile = ownerProfile

            Task { @MainActor in
                let carouselDefer =
                    AppLaunchPostOverlayPresentation.postChromeLaunchCarouselDeferNanoseconds
                if carouselDefer > 0 {
                    try? await Task.sleep(nanoseconds: carouselDefer)
                }
                guard generation == homeOverviewRebuildGeneration else {
                    hasResolvedLaunchCarousel = true
                    return
                }
                AppLaunchTimelineLog.event(
                    "home.carousel_seed_begin",
                    "queryDives=\(ownerDiveIDs.count) deferMs=\(carouselDefer / 1_000_000)"
                )
                let mediaSeeds = await mediaSeedsTask.value
                guard generation == homeOverviewRebuildGeneration else {
                    hasResolvedLaunchCarousel = true
                    return
                }
                applyLaunchCarousel(
                    mediaSeeds: mediaSeeds,
                    aggregate: launchAggregate,
                    generation: generation
                )
            }

            // Full media / media-buddy enrich after a quiet interactive window — stats already painted.
            Task { @MainActor in
                let enrichDefer = AppLaunchPostOverlayPresentation.postChromeHomeEnrichDeferNanoseconds
                if enrichDefer > 0 {
                    try? await Task.sleep(nanoseconds: enrichDefer)
                }
                guard generation == homeOverviewRebuildGeneration else { return }
                // Prefer the launch thin map; only fetch the full catalog map when still empty
                // (covers species tagged after launch before the deferred catalog task).
                var names = commonNames
                if names.isEmpty {
                    names = await MarineLifeCatalogLoader.fetchCommonNameByUUID(
                        container: modelContext.container
                    )
                    guard generation == homeOverviewRebuildGeneration else { return }
                    if !names.isEmpty, marineLifeCommonNameByUUID.isEmpty {
                        marineLifeCommonNameByUUID = names
                    }
                }
                AppLaunchTimelineLog.event(
                    "home.enrich_deferred_begin",
                    "queryDives=\(activities.count) deferMs=\(enrichDefer / 1_000_000)"
                )
                let built = await HomeOverviewAggregateBuilder.buildAsync(
                    activities: activities,
                    commonNameByUUID: names,
                    automaticallyRenumberDives: renumber,
                    displayUnits: units,
                    ownerProfileID: ownerID,
                    ownerProfile: profile,
                    modelContext: modelContext,
                    buddyRoster: buddies
                )
                guard generation == homeOverviewRebuildGeneration else { return }
                applyHomeAggregateEnrichment(built, generation: generation, wasInitial: wasInitial)
            }
            return
        }

        let built = await HomeOverviewAggregateBuilder.buildAsync(
            activities: ownerDiveActivities,
            commonNameByUUID: marineLifeCommonNameByUUID,
            automaticallyRenumberDives: automaticallyRenumberDives,
            displayUnits: diveDisplayUnitSystem,
            ownerProfileID: ownerProfileID,
            ownerProfile: ownerProfile,
            modelContext: modelContext,
            buddyRoster: ownerDiveBuddies
        )
        guard generation == homeOverviewRebuildGeneration else { return }
        homeAggregate = built
        bindOwnerTaggedMarineLifeCatalog(from: built)
        if let ownerProfileID {
            OwnerDiveIndexSessionCache.publish(
                activities: ownerDiveActivities,
                ownerProfileID: ownerProfileID
            )
        }
        refreshCarouselHighlightsIfNeeded(using: built)
        // Always mark when splash is still up — not only **`wasInitial`** (superseded launch race).
        markHomeLaunchChromeReadyIfNeeded()
        hasPerformedInitialHomeBuild = true
        AppLaunchTimelineLog.homeRebuildApplied(
            queryDives: ownerDiveActivities.count,
            aggregateDives: built.diveStatsInputs.count,
            carouselHighlights: carouselHighlights.count,
            catalogSpecies: marineLifeCatalog.count,
            isInitial: wasInitial
        )
        // Name-map / dive-site load run from the deferred Home `.task`.
    }

    @MainActor
    private func markHomeLaunchChromeReadyIfNeeded() {
        guard HomeLaunchChromePresentation.shouldMarkChromeReady(
            isAlreadyReady: accountSession.isHomeLaunchChromeReady
        ) else { return }
        accountSession.markHomeLaunchChromeReady()
    }

    /// Dismiss splash even if a rebuild generation was cancelled mid-flight or hung.
    private func scheduleHomeChromeReadyFailsafeIfNeeded() {
        guard HomeLaunchChromePresentation.shouldMarkChromeReady(
            isAlreadyReady: accountSession.isHomeLaunchChromeReady
        ) else { return }
        Task { @MainActor in
            let nanos = AppLaunchPostOverlayPresentation.homeChromeReadyFailsafeNanoseconds
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            guard HomeLaunchChromePresentation.shouldMarkChromeReady(
                isAlreadyReady: accountSession.isHomeLaunchChromeReady
            ) else { return }
            AppLaunchTimelineLog.event(
                "splash.home_chrome_ready_failsafe",
                "afterMs=\(nanos / 1_000_000)"
            )
            accountSession.markHomeLaunchChromeReady()
            hasPerformedInitialHomeBuild = true
        }
    }

    /// Applies post-launch enrich aggregate + binds only owner-tagged species for overlays.
    @MainActor
    private func applyHomeAggregateEnrichment(
        _ built: HomeOverviewAggregate,
        generation: Int,
        wasInitial: Bool
    ) {
        guard generation == homeOverviewRebuildGeneration else { return }
        let previousCarouselFingerprint = homeAggregate.carouselFingerprint
        homeAggregate = built
        bindOwnerTaggedMarineLifeCatalog(from: built)
        if built.carouselFingerprint == previousCarouselFingerprint, !carouselHighlights.isEmpty {
            carouselHighlights = refreshCarouselHighlightTagCounts(
                carouselHighlights,
                using: built
            )
            lastCarouselTagFingerprint = built.carouselTagFingerprint
        } else {
            refreshCarouselHighlightsIfNeeded(using: built)
        }
        AppLaunchTimelineLog.homeRebuildApplied(
            queryDives: ownerDiveActivities.count,
            aggregateDives: built.diveStatsInputs.count,
            carouselHighlights: carouselHighlights.count,
            catalogSpecies: marineLifeCatalog.count,
            isInitial: wasInitial
        )
    }

    /// Small MainActor bind — UUIDs the owner has tagged, not the full catalog.
    @MainActor
    private func bindOwnerTaggedMarineLifeCatalog(from aggregate: HomeOverviewAggregate) {
        let uuids = Set(aggregate.sightingCountInputs.map(\.marineLifeUUID))
        guard !uuids.isEmpty else {
            marineLifeCatalog = []
            return
        }
        marineLifeCatalog = MarineLifeCatalogLoader.bindModels(
            uuids: uuids,
            modelContext: modelContext
        )
    }

    /// Picks 3 carousel slides from the media **index**, paints soft previews immediately,
    /// then upgrades via deferred PhotoKit warm (app stays interactive).
    @MainActor
    private func applyLaunchCarousel(
        mediaSeeds: [HomeOverviewMediaPhotoSeed],
        aggregate: HomeOverviewAggregate,
        generation: Int
    ) {
        guard generation == homeOverviewRebuildGeneration else { return }
        defer { hasResolvedLaunchCarousel = true }
        guard let ownerProfileID else {
            carouselHighlights = []
            return
        }

        let sources = HomeMediaHighlightWarmup.highlightSources(from: mediaSeeds)
        let candidates = HomeMediaHighlightPresentation.buildCandidates(
            mediaPhotos: sources,
            dives: aggregate.diveStatsInputs
        )
        let picks = HomeMediaHighlightPresentation.highlightsForOwner(
            ownerProfileID: ownerProfileID,
            candidates: candidates
        )
        let pickIDs = picks.map(\.mediaID)
        let pickPhotos = HomeDiveScalarSeeding.fetchMediaPhotos(ids: pickIDs, modelContext: modelContext)
        homeAggregate = aggregate.withCarouselMedia(pickPhotos, mediaPhotoSeeds: mediaSeeds)
        lastCarouselFingerprint = aggregate.carouselFingerprint
        lastCarouselTagFingerprint = aggregate.carouselTagFingerprint
        hasCarouselSessionWarmCompleted = false
        // Soft `previewJPEGData` paints via the carousel views immediately; PhotoKit upgrades later.
        carouselHighlights = picks

        #if canImport(UIKit)
        let storedPreviewCount = pickPhotos.filter { DiveMediaPreviewStorage.hasStoredPreview(for: $0) }.count
        // Decode soft JPEGs off-main so the first interactive frames stay snappy.
        let seededAggregate = homeAggregate
        Task(priority: .utility) { @MainActor in
            guard generation == homeOverviewRebuildGeneration else { return }
            await seedCarouselSessionCacheAsync(highlights: picks, using: seededAggregate)
        }
        #else
        let storedPreviewCount = 0
        #endif

        scheduleCarouselWarmupIfNeeded(using: homeAggregate, seedSoftSessionCache: false)
        AppLaunchTimelineLog.homeCarouselPreviewsSeeded(
            queryDives: ownerDiveActivities.count,
            carouselHighlights: carouselHighlights.count,
            storedPreviewCount: storedPreviewCount
        )
    }

    private func reloadHomeNavigationCatalogsIfNeeded(force: Bool = false) async {
        guard force || !hasLoadedNavigationCatalogs || marineLifeCommonNameByUUID.isEmpty else { return }
        let container = modelContext.container
        // The enrich pass usually loaded the name map already — do not re-fetch thousands of rows.
        if force || marineLifeCommonNameByUUID.isEmpty {
            marineLifeCommonNameByUUID = await MarineLifeCatalogLoader.fetchCommonNameByUUID(
                container: container
            )
        }
        let diveSiteIDs = await DiveSiteCatalogLoader.fetchSortedPersistentIDs(container: container)
        guard !Task.isCancelled else { return }
        diveSiteCatalog = DiveSiteCatalogLoader.bindModels(
            persistentIDs: diveSiteIDs,
            modelContext: modelContext
        )
        if let ownerProfileID {
            let ownerID = ownerProfileID
            userDiveSites = (try? modelContext.fetch(
                FetchDescriptor<UserDiveSite>(
                    predicate: #Predicate { $0.ownerProfileID == ownerID },
                    sortBy: [SortDescriptor(\.siteName)]
                )
            )) ?? []
        } else {
            userDiveSites = []
        }
        guard !Task.isCancelled else { return }
        hasLoadedNavigationCatalogs = true
    }

    private func refreshCarouselHighlightsIfNeeded(using aggregate: HomeOverviewAggregate) {
        guard let ownerProfileID else {
            carouselHighlights = []
            lastCarouselFingerprint = 0
            lastCarouselTagFingerprint = 0
            hasCarouselSessionWarmCompleted = false
            return
        }

        let fingerprintChanged = aggregate.carouselFingerprint != lastCarouselFingerprint
        let tagFingerprintChanged = aggregate.carouselTagFingerprint != lastCarouselTagFingerprint

        if fingerprintChanged || carouselHighlights.isEmpty {
            lastCarouselFingerprint = aggregate.carouselFingerprint
            lastCarouselTagFingerprint = aggregate.carouselTagFingerprint
            hasCarouselSessionWarmCompleted = false
            carouselHighlights = buildCarouselHighlights(from: aggregate, ownerProfileID: ownerProfileID)
        } else if tagFingerprintChanged {
            lastCarouselTagFingerprint = aggregate.carouselTagFingerprint
            carouselHighlights = refreshCarouselHighlightTagCounts(
                carouselHighlights,
                using: aggregate
            )
        }

        guard !carouselHighlights.isEmpty else {
            hasCarouselSessionWarmCompleted = false
            return
        }

        scheduleCarouselWarmupIfNeeded(using: aggregate)
    }

    private func carouselSlidesAreDisplayable(using aggregate: HomeOverviewAggregate) -> Bool {
        guard !carouselHighlights.isEmpty else { return false }
        return HomeMediaHighlightWarmup.carouselHighlightsAreDisplayable(
            carouselHighlights,
            mediaByID: aggregate.mediaByID
        )
    }

    private func scheduleCarouselWarmupIfNeeded(
        using aggregate: HomeOverviewAggregate,
        seedSoftSessionCache: Bool = true
    ) {
        guard !carouselHighlights.isEmpty else {
            hasCarouselSessionWarmCompleted = false
            return
        }

        #if canImport(UIKit)
        if seedSoftSessionCache {
            seedCarouselSessionCache(using: aggregate)
        }
        #endif

        if let ownerProfileID {
            HomeCarouselLaunchPreload.storeTodaysPicks(
                ownerProfileID: ownerProfileID,
                highlights: carouselHighlights,
                mediaByID: aggregate.mediaByID
            )
        }

        let allDisplayable = carouselSlidesAreDisplayable(using: aggregate)
        if !allDisplayable {
            hasCarouselSessionWarmCompleted = false
        }

        HomeMediaCarouselDebug.warmupScheduled(
            alreadyWarmed: hasCarouselSessionWarmCompleted,
            displayableBeforeWarm: allDisplayable
        )

        // Soft previews already paint from `previewJPEGData` — PhotoKit upgrades stay deferred.
        guard !hasCarouselSessionWarmCompleted else { return }

        let limitedHighlights = Array(
            carouselHighlights.prefix(HomeMediaHighlightPresentation.carouselLimit)
        )
        let mediaByID = aggregate.mediaByID

        Task(priority: .utility) { @MainActor in
            // Own the serial video gate for the whole defer + warm window so page `.task`s do not double-queue.
            HomeMediaHighlightWarmup.beginLaunchWarmGateOwnership()
            defer { HomeMediaHighlightWarmup.endLaunchWarmGateOwnership() }

            let warmDefer = AppLaunchPostOverlayPresentation.postChromeCarouselWarmDeferNanoseconds
            if warmDefer > 0 {
                try? await Task.sleep(nanoseconds: warmDefer)
            }
            guard !Task.isCancelled else { return }
            AppLaunchTimelineLog.event(
                "home.carousel_warm_deferred_begin",
                "carousel=\(limitedHighlights.count) deferMs=\(warmDefer / 1_000_000)"
            )

            #if canImport(UIKit)
            let mediaRows = limitedHighlights.compactMap { mediaByID[$0.mediaID] }
            #endif
            await HomeMediaHighlightWarmup.warmHighlights(
                carouselHighlights,
                mediaByID: mediaByID
            )
            hasCarouselSessionWarmCompleted = true
            let displayable = Dictionary(
                uniqueKeysWithValues: limitedHighlights.map { highlight in
                    let media = mediaByID[highlight.mediaID]
                    let ready = media.map {
                        HomeMediaHighlightWarmup.isHighlightDisplayable(highlight, media: $0)
                    } ?? false
                    return (highlight.mediaID, ready)
                }
            )
            HomeMediaCarouselDebug.warmupFinished(
                mediaIDs: limitedHighlights.map(\.mediaID),
                displayableByMediaID: displayable
            )

            // Persist missing soft JPEGs later — do not contend with first interactive window.
            #if canImport(UIKit)
            let previewRows = mediaRows
            let previewContext = modelContext
            Task(priority: .utility) { @MainActor in
                let previewDefer = AppLaunchPostOverlayPresentation.postChromePreviewPersistDeferNanoseconds
                if previewDefer > 0 {
                    try? await Task.sleep(nanoseconds: previewDefer)
                }
                guard !Task.isCancelled else { return }
                AppLaunchTimelineLog.event(
                    "home.preview_persist_deferred_begin",
                    "rows=\(previewRows.count) deferMs=\(previewDefer / 1_000_000)"
                )
                await DiveMediaPreviewStorage.ensureStoredPreviews(
                    for: previewRows,
                    modelContext: previewContext
                )
            }
            #endif
        }
    }

    #if canImport(UIKit)
    private func seedCarouselSessionCache(using aggregate: HomeOverviewAggregate) {
        let limited = Array(carouselHighlights.prefix(HomeMediaHighlightPresentation.carouselLimit))
        let mediaRows = limited.compactMap { aggregate.mediaByID[$0.mediaID] }
        DiveMediaPreviewStorage.seedSessionCache(for: mediaRows)
        HomeMediaHighlightWarmup.repinCarouselSessionCache(
            highlights: carouselHighlights,
            mediaByID: aggregate.mediaByID
        )
    }

    /// Launch path: decode soft JPEGs off the main actor, then pin into the session cache.
    private func seedCarouselSessionCacheAsync(
        highlights: [HomeMediaHighlight],
        using aggregate: HomeOverviewAggregate
    ) async {
        let limited = Array(highlights.prefix(HomeMediaHighlightPresentation.carouselLimit))
        let mediaRows = limited.compactMap { aggregate.mediaByID[$0.mediaID] }
        await DiveMediaPreviewStorage.seedSessionCacheAsync(for: mediaRows)
        HomeMediaHighlightWarmup.repinCarouselSessionCache(
            highlights: limited,
            mediaByID: aggregate.mediaByID
        )
    }
    #endif

    private func buildCarouselHighlights(
        from aggregate: HomeOverviewAggregate,
        ownerProfileID: UUID
    ) -> [HomeMediaHighlight] {
        let taggedSpeciesCountByMediaID = HomeMediaHighlightPresentation.taggedSpeciesCountByMediaID(
            sightings: aggregate.mediaHighlightSightings,
            ownerDiveIDs: aggregate.ownerDiveIDs
        )
        let taggedBuddyCountByMediaID = HomeMediaHighlightPresentation.taggedBuddyCountByMediaID(
            buddyTags: aggregate.mediaHighlightBuddyTags,
            ownerDiveIDs: aggregate.ownerDiveIDs
        )
        let candidates = HomeMediaHighlightPresentation.buildCandidates(
            mediaPhotos: HomeMediaHighlightWarmup.highlightSources(from: aggregate.mediaPhotoSeeds),
            dives: aggregate.diveStatsInputs,
            taggedSpeciesCountByMediaID: taggedSpeciesCountByMediaID,
            taggedBuddyCountByMediaID: taggedBuddyCountByMediaID
        )
        return HomeMediaHighlightPresentation.highlightsForOwner(
            ownerProfileID: ownerProfileID,
            candidates: candidates
        )
    }

    private func refreshCarouselHighlightTagCounts(
        _ highlights: [HomeMediaHighlight],
        using aggregate: HomeOverviewAggregate
    ) -> [HomeMediaHighlight] {
        let taggedSpeciesCountByMediaID = HomeMediaHighlightPresentation.taggedSpeciesCountByMediaID(
            sightings: aggregate.mediaHighlightSightings,
            ownerDiveIDs: aggregate.ownerDiveIDs
        )
        let taggedBuddyCountByMediaID = HomeMediaHighlightPresentation.taggedBuddyCountByMediaID(
            buddyTags: aggregate.mediaHighlightBuddyTags,
            ownerDiveIDs: aggregate.ownerDiveIDs
        )
        return HomeMediaHighlightPresentation.highlightsByRefreshingTagCounts(
            highlights,
            taggedSpeciesCountByMediaID: taggedSpeciesCountByMediaID,
            taggedBuddyCountByMediaID: taggedBuddyCountByMediaID
        )
    }

    private func pushHome(_ route: HomeRoute) {
        NavigationStackPushCoalescing.append(route, to: &path)
    }

    private func openAcceptedActivityShare(activityID: UUID, kind: FriendSharedActivityKind) {
        path = ActivityShareInviteAcceptedNavigation.homePath(
            current: path,
            activityID: activityID,
            kind: kind
        )
    }
}

/// Keeps Home `body` smaller for the type checker; applies pending deep-link routes.
private struct HomePendingRouteAndAppearModifier: ViewModifier {
    @Binding var pendingRoute: HomeRoute?
    @Binding var path: [HomeRoute]
    let onAppearHome: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear {
                onAppearHome()
                consumePendingHomeRouteIfNeeded()
            }
            .onChange(of: pendingRoute) { _, _ in
                consumePendingHomeRouteIfNeeded()
            }
    }

    private func consumePendingHomeRouteIfNeeded() {
        guard let route = pendingRoute else { return }
        pendingRoute = nil
        path = [route]
    }
}

/// Isolated equipment lookup so Home does not need a full locker `@Query`.
private struct HomeEquipmentDetailDestination: View {
    let equipmentID: UUID
    let ownerProfileID: UUID?

    @Query private var ownedEquipment: [EquipmentItem]

    init(equipmentID: UUID, ownerProfileID: UUID?) {
        self.equipmentID = equipmentID
        self.ownerProfileID = ownerProfileID
        let filterOwnerID = ownerProfileID
            ?? UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        _ownedEquipment = Query(
            filter: #Predicate<EquipmentItem> { $0.ownerProfileID == filterOwnerID },
            sort: [
                SortDescriptor(\EquipmentItem.manufacturer, order: .forward),
                SortDescriptor(\EquipmentItem.model, order: .forward),
            ]
        )
    }

    var body: some View {
        if let item = ownedEquipment.first(where: { $0.id == equipmentID }) {
            ViewEquipmentDetails(item: item)
        } else {
            ContentUnavailableView(
                "Equipment unavailable",
                systemImage: "archivebox",
                description: Text("This equipment item is no longer in your locker.")
            )
        }
    }
}

#Preview {
    LogOverviewView(ownerProfileID: nil)
}
