import SwiftData
import SwiftUI

struct ExploreView: View {
    @Environment(AccountSession.self) private var accountSession
    @Environment(\.modelContext) private var modelContext

    /// Snapshot from **`OwnerDiveActivitiesQueryBridge`** — only live while Explore is selected.
    @State private var ownerDiveActivities: [DiveActivity] = []
    @State private var latchedHasLoggedActivities = false
    @State private var hasReceivedLiveDiveSnapshot = false

    @State private var diveSites: [DiveSite] = []
    @State private var userDiveSites: [UserDiveSite] = []
    @State private var hasLoadedDiveSiteCatalog = false
    @State private var marineLifeCatalog: [MarineLife] = []
    @State private var hasLoadedMarineLifeCatalog = false
    @State private var didScheduleEmptyDiveSiteCatalogRetry = false

    @State private var path: [ExploreRoute] = []
    @State private var viewMode: ExploreViewMode = .map
    @State private var siteScope: ExploreSiteScope = .allSites
    @State private var hasAppliedDefaultSiteScope = false
    @State private var mapFocusedSelection: ExploreMapSiteSelection?
    @State private var mapFocusRequest: ExploreCatalogMapFocusRequest?
    @State private var exploreTopChromeHeight: CGFloat = AppTheme.Layout.appHeaderClearanceFallback
    @State private var listScrollToTopNonce = 0
    @State private var scopeCache = ExploreSiteScopeCache.Snapshot.empty
    @State private var displayedPlottableSites: [ExploreCatalogMapPresentation.PlottedSite] = []
    @State private var displayedPlottableSignature = ""
    @State private var displayedListRows: [ExploreDiveSiteRowDisplayData] = []

    private var displayedListSections: [ExploreDiveSiteListSection] {
        ExploreDiveSiteListPresentation.sections(from: displayedListRows)
    }
    @State private var scopeCacheRebuildTask: Task<Void, Never>?
    @State private var scopeCacheRebuildGeneration: UInt64 = 0
    @State private var isScopeCacheRebuildInFlight = false
    @State private var listRowsRefreshTask: Task<Void, Never>?
    @State private var showsAddDiveSiteSheet = false
    @State private var appliedScopeCacheSyncToken: String?

    /// Store is only read in appear / notification handlers — never in **`body`**.
    @Environment(RootTabSelectionStore.self) private var rootTabSelection
    /// Local mirror so tab **`body`** does not observe **`RootTabSelectionStore.selected`**.
    @State private var isExploreTabSelected = false

    private let ownerProfileID: UUID?

    private var shouldMountLiveDiveQuery: Bool {
        RootTabOwnerDiveQueryPresentation.shouldMountLiveOwnerDiveQuery(
            isTabSelected: isExploreTabSelected
        )
    }

    init(ownerProfileID: UUID?) {
        self.ownerProfileID = ownerProfileID
    }

    private var referenceCatalog: [DiveSiteReferenceSnapshot] {
        DiveSiteReferenceCatalog.bundledReference()
    }

    private var isExploreNavigationStackAtRoot: Bool {
        RootStackReturnNavigationPresentation.isStackAtRoot(pathCount: path.count)
    }

    private var ownerDiveActivitiesForScope: [DiveActivity] {
        ownerDiveActivities
    }

    private var hasLoggedActivities: Bool {
        ExploreScopeCacheRebuildPresentation.hasLoggedActivities(
            shouldMountLiveDiveQuery: shouldMountLiveDiveQuery,
            hasReceivedLiveDiveSnapshot: hasReceivedLiveDiveSnapshot,
            liveActivityCount: ownerDiveActivitiesForScope.count,
            latchedHasLoggedActivities: latchedHasLoggedActivities
        )
    }

    private var scopeCacheSyncToken: String {
        ExploreSiteScopeCache.syncToken(
            ownerProfileID: accountSession.currentProfile?.id ?? ownerProfileID,
            catalogSiteCount: diveSites.count,
            userSiteCount: userDiveSites.count,
            ownerActivitySiteLinkSignature: ExploreSiteScopeCache.ownerActivitySiteLinkSignature(
                ownerDiveActivitiesForScope
            )
        )
    }

    private var mapPlottableSites: [ExploreCatalogMapPresentation.PlottedSite] {
        guard viewMode == .map, let mapFocusedSelection else { return displayedPlottableSites }
        return displayedPlottableSites.filter { $0.selection == mapFocusedSelection }
    }

    private var mapPlottableSignature: String {
        displayedPlottableSignature
    }

    private var showsSiteScopeToggle: Bool {
        scopeCache.showsSiteScopeToggle
    }

    private var showsScopedSiteContent: Bool {
        scopeCache.hasScopedContent(for: siteScope)
    }

    var body: some View {
        NavigationStack(path: $path) {
            AppHeaderlessPage {
                explorePageContent
            }
            .toolbar(.hidden, for: .navigationBar)
            .restoresRootTabBarWhenStackIsEmpty(isExploreNavigationStackAtRoot)
            .coalescesNavigationStackPathDuplicates($path)
            .animation(nil, value: path.count)
            .navigationDestination(for: ExploreRoute.self, destination: exploreNavigationDestination)
        }
        .environment(\.openCatalogDiveSiteDetail) { siteID in
            pushExplore(.siteDetail(siteID))
            TripDetailMapNavigationDebug.parentStackAppendedRoute(
                stack: .explore,
                siteID: siteID,
                pathCountAfterAppend: path.count
            )
        }
        .environment(\.openCatalogMarineLifeDetail) { marineLifeUUID in
            pushExplore(.speciesDetail(marineLifeUUID))
        }
        .environment(\.openTripDetail) { tripID in
            pushExplore(.tripDetail(tripID))
        }
        .environment(\.openTripDetailMedia) { launch in
            pushExplore(.tripDetailMedia(tripID: launch.tripID, mediaID: launch.mediaID))
        }
        .onChange(of: path) { oldPath, newPath in
            DiveActivityOverviewUIStatePresentation.discardSessionsLeavingStack(
                previousDiveIDs: DiveActivityOverviewUIStatePresentation.diveActivityIDs(
                    inExplorePath: oldPath
                ),
                currentDiveIDs: DiveActivityOverviewUIStatePresentation.diveActivityIDs(
                    inExplorePath: newPath
                )
            )
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: ActivityDeleteSuccessPresentation.didDeleteNotification
            )
        ) { notification in
            guard let activityID = ActivityDeleteSuccessPresentation.activityID(from: notification) else {
                return
            }
            path = ActivityDeleteSuccessPresentation.explorePathByRemovingActivity(
                path,
                activityID: activityID
            )
        }
        .navigationInteractivePopGestureForHiddenNavBar()
        .rootTabReselectObserver(notification: .exploreTabReselected)
        .onReceive(NotificationCenter.default.publisher(for: .exploreTabReselected)) { _ in
            handleExploreTabReselect()
        }
        .onChange(of: viewMode) { _, mode in
            if mode == .list {
                clearMapSiteFocus()
            }
        }
        .onChange(of: siteScope) { _, _ in
            clearMapSiteFocus()
            applyScopePresentation()
            if viewMode == .list {
                RootTabListScrollSupport.scheduleScrollToTop { listScrollToTopNonce += 1 }
            }
        }
        .onChange(of: scopeCacheSyncToken) { _, _ in
            guard isExploreTabSelected else { return }
            scheduleScopeCacheRebuild()
        }
        .onChange(of: hasLoggedActivities) { _, hasActivities in
            guard isExploreTabSelected else { return }
            applyPreferredSiteScope(hasLoggedActivities: hasActivities)
        }
        .onAppear {
            // First select often posts selection **before** this body mounts — seed from store.
            applyExploreTabSelection(
                RootTabSelectionPresentation.localSelectionAfterMount(
                    tab: .explore,
                    storeSelected: rootTabSelection.selected
                ),
                source: "onAppear"
            )
            CatalogTabLoadDiagnostics.note(
                "explore.onAppear selected=\(isExploreTabSelected) display=\(displayedPlottableSites.count) inFlight=\(isScopeCacheRebuildInFlight)"
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .rootTabBarDidSelect)) { notification in
            guard let selected = RootTabSelectionPresentation.localSelection(
                tab: .explore,
                from: notification
            ) else { return }
            applyExploreTabSelection(selected, source: "uitabbar")
        }
        .onReceive(NotificationCenter.default.publisher(for: .rootTabSelectionDidChange)) { notification in
            guard let selected = RootTabSelectionPresentation.localSelection(
                tab: .explore,
                from: notification
            ) else { return }
            applyExploreTabSelection(selected, source: "selectionDidChange")
        }
        .background {
            if shouldMountLiveDiveQuery {
                OwnerDiveActivitiesQueryBridge(ownerProfileID: ownerProfileID) { activities in
                    applyOwnerDiveActivitiesFromBridge(activities)
                }
            }
        }
        // Idle bind waits for Home chrome + quiet window; opening Explore binds now.
        .task {
            CatalogTabLoadDiagnostics.note(
                "explore.task wait selected=\(isExploreTabSelected) chrome=\(accountSession.isHomeLaunchChromeReady) hasLoadedSites=\(hasLoadedDiveSiteCatalog)"
            )
            await LazyRootTabPresentation.waitUntilCatalogBindAllowed(
                isTabSelected: { isExploreTabSelected },
                isHomeLaunchChromeReady: { accountSession.isHomeLaunchChromeReady }
            )
            guard !Task.isCancelled else { return }
            CatalogTabLoadDiagnostics.note(
                "explore.task bind selected=\(isExploreTabSelected) chrome=\(accountSession.isHomeLaunchChromeReady)"
            )
            async let loadedMarineLife = loadMarineLifeCatalogIfNeeded()
            async let loadedDiveSites = loadDiveSiteCatalogIfNeeded()
            _ = await (loadedMarineLife, loadedDiveSites)
            CatalogTabLoadDiagnostics.note(
                "explore.task.bindFinished diveSites=\(diveSites.count) marine=\(marineLifeCatalog.count) cancelled=\(Task.isCancelled)"
            )
            if isExploreTabSelected || displayedPlottableSites.isEmpty {
                rebuildScopeCacheOnAppearIfNeeded()
            }
        }
        .onDisappear {
            // Do **not** cancel `scopeCacheRebuildTask` here — TabView / NavigationStack can
            // fire a spurious disappear while Explore is still selected, which previously
            // aborted the detached ODM pin rebuild and left the map blank.
            listRowsRefreshTask?.cancel()
            listRowsRefreshTask = nil
        }
        .sheet(isPresented: $showsAddDiveSiteSheet) {
            ExploreCatalogDiveSiteAddSheet { siteID in
                siteScope = .allSites
                pushExplore(.siteDetail(siteID))
            }
        }
    }

    private var explorePageContent: some View {
        GeometryReader { proxy in
            let topInset = proxy.safeAreaInsets.top + exploreTopChromeHeight
            let bottomInset = proxy.safeAreaInsets.bottom + AppTheme.Spacing.md

            ZStack(alignment: .top) {
                if viewMode == .list, !GoDiveUITestConfiguration.isActive {
                    WaterBubbleBackground(
                        animationPaused: !isExploreTabSelected,
                        diagnosticsLabel: "Explore"
                    )
                }

                Group {
                    switch viewMode {
                    case .map:
                        // Mount the map engine only once pins exist so makeUIView gets a real
                        // site set + camera fit — avoids empty world map then recenter.
                        // Spinner only while a rebuild is in flight (or cache cold) — never
                        // forever when My Sites stays empty after a completed rebuild.
                        if ExploreScopeCacheRebuildPresentation.shouldShowMapLoadingPlaceholder(
                            displayedPlottableCount: displayedPlottableSites.count,
                            isScopeCacheRebuildInFlight: isScopeCacheRebuildInFlight,
                            isCacheEmpty: scopeCache == .empty
                        ) {
                            ExploreCatalogMapLoadingPlaceholder()
                                .ignoresSafeArea()
                                .onAppear {
                                    CatalogTabLoadDiagnostics.note(
                                        "explore.ui SPINNER display=\(displayedPlottableSites.count) inFlight=\(isScopeCacheRebuildInFlight) cacheEmpty=\(scopeCache == .empty) scope=\(siteScope) allSites=\(scopeCache.allSitesPlottableSites.count) logbook=\(scopeCache.logbookPlottableSites.count) logbookIDs=\(scopeCache.logbookSiteIDs.count) diveSites=\(diveSites.count) hasLoadedSites=\(hasLoadedDiveSiteCatalog)"
                                    )
                                }
                        } else if displayedPlottableSites.isEmpty {
                            exploreSiteListEmptyState
                                .padding(.horizontal, AppTheme.Spacing.lg)
                                .padding(.top, topInset)
                                .onAppear {
                                    CatalogTabLoadDiagnostics.note(
                                        "explore.ui EMPTY display=0 inFlight=\(isScopeCacheRebuildInFlight) cacheEmpty=\(scopeCache == .empty) scope=\(siteScope) allSites=\(scopeCache.allSitesPlottableSites.count) diveSites=\(diveSites.count)"
                                    )
                                }
                        } else {
                            ExploreCatalogMapView(
                                sites: mapPlottableSites,
                                sitesChangeSignature: mapPlottableSignature,
                                siteScope: siteScope,
                                focusRequest: mapFocusRequest
                            ) { selection in
                                openExploreSiteSelection(selection)
                            }
                            .ignoresSafeArea()
                            .onAppear {
                                CatalogTabLoadDiagnostics.note(
                                    "explore.ui MAP display=\(displayedPlottableSites.count) scope=\(siteScope) inFlight=\(isScopeCacheRebuildInFlight)"
                                )
                            }
                        }
                    case .list:
                        exploreSiteList(topInset: topInset, bottomInset: bottomInset)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if viewMode == .list, showsScopedSiteContent {
                    LogbookTopChromeScrim(
                        topObstructionHeight: topInset,
                        featherHeight: CollapsibleInlineTitleHeaderPresentation.listScrollFadeFeatherHeight
                    )
                    .padding(.top, -proxy.safeAreaInsets.top)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                    .zIndex(0.5)
                }

                if viewMode == .map {
                    ExploreMapTopChromeScrim(topObstructionHeight: topInset)
                        .padding(.top, -proxy.safeAreaInsets.top)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                        .zIndex(0.5)
                }

                // Absorbs map / list pans in the chrome band so My Sites | All Sites stays tappable.
                Color.clear
                    .frame(height: topInset)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                    .zIndex(0.75)

                ExploreTopChrome(
                    viewMode: $viewMode,
                    siteScope: $siteScope,
                    showsSiteScopeToggle: showsSiteScopeToggle && isExploreNavigationStackAtRoot,
                    statusBarSafeAreaTop: proxy.safeAreaInsets.top,
                    statusBarScrimIsProvidedExternally: true,
                    onAddDiveSite: { showsAddDiveSiteSheet = true }
                )
                .frame(maxWidth: .infinity, alignment: .top)
                .zIndex(1)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .ignoresSafeArea(edges: .bottom)
        }
        .onPreferenceChange(AppHeaderMetrics.HeightKey.self) { height in
            if height > 0 { exploreTopChromeHeight = height }
        }
    }

    @ViewBuilder
    private func exploreNavigationDestination(for route: ExploreRoute) -> some View {
        switch route {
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
        case .siteDetail(let siteID):
            ExploreDiveSiteDetailHost(
                siteID: siteID,
                ownerProfileID: accountSession.currentProfile?.id,
                onOpenDive: { pushExplore(.diveDetail($0)) }
            )
        case .referenceSiteDetail(let referenceID):
            if let snapshot = referenceCatalog.first(where: { $0.id == referenceID }) {
                ExploreReferenceSiteDetailView(snapshot: snapshot)
            } else {
                Text("This dive site is no longer in the reference catalog.")
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .padding()
            }
        case .speciesDetail(let marineLifeUUID):
            if let species = marineLifeCatalog.first(where: { $0.uuid == marineLifeUUID }) {
                FieldGuideMarineLifeDetailView(
                    species: species,
                    ownerProfileID: accountSession.currentProfile?.id
                ) { activityID in
                    pushExplore(.diveDetail(activityID))
                }
            } else {
                Text("This species is no longer in the catalog.")
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .padding()
            }
        case .diveDetail(let id):
            OwnerDiveActivityDestinationView(activityID: id) {
                path = ActivityDeleteSuccessPresentation.explorePathByRemovingActivity(
                    path,
                    activityID: id
                )
            }
        }
    }

    private func openExploreSiteSelection(_ selection: ExploreMapSiteSelection) {
        switch selection {
        case .catalog(let siteID):
            pushExplore(.siteDetail(siteID))
        case .reference(let referenceID):
            pushExplore(.referenceSiteDetail(referenceID))
        }
    }

    private func openExploreSiteRow(_ row: ExploreDiveSiteRowDisplayData) {
        openExploreSiteSelection(ExploreSiteScopePresentation.rowSelection(for: row))
    }

    private func clearMapSiteFocus() {
        mapFocusedSelection = nil
        mapFocusRequest = nil
    }

    private func handleExploreTabReselect() {
        path.removeAll()
        guard viewMode == .list else { return }
        RootTabListScrollSupport.scheduleScrollToTop { listScrollToTopNonce += 1 }
    }

    @ViewBuilder
    private func exploreSiteList(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        if !showsScopedSiteContent {
            exploreSiteListEmptyState
                .padding(.top, topInset)
                .padding(.horizontal, AppTheme.Spacing.lg)
        } else {
            List {
                Color.clear
                    .frame(height: topInset)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .accessibilityHidden(true)

                ForEach(displayedListSections) { section in
                    Section {
                        ForEach(section.rows) { row in
                            Button {
                                openExploreSiteRow(row)
                            } label: {
                                ExploreDiveSiteRow(data: row)
                                    .equatable()
                            }
                            .buttonStyle(.plain)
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
                            .accessibilityIdentifier(exploreSiteRowAccessibilityIdentifier(for: row))
                        }
                    } header: {
                        ExploreDiveSiteListSectionHeader(title: section.title)
                            .accessibilityIdentifier("Explore.SiteSection.\(section.title)")
                    }
                }

                Color.clear
                    .frame(height: bottomInset)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .accessibilityHidden(true)
            }
            .listStyle(.plain)
            .listRowSpacing(AppTheme.Spacing.md)
            .scrollContentBackground(.hidden)
            .appHidesSystemTopScrollEdge()
            .scrollDismissesKeyboard(.interactively)
            .background(Color.clear)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: [.top, .bottom])
            .listScrollToTopTrigger(nonce: listScrollToTopNonce)
        }
    }

    private var prefersLogbookDefault: Bool {
        ExploreSiteScopePresentation.defaultScope(hasLoggedActivities: hasLoggedActivities) == .logbook
    }

    /// Home (or a one-row fetch) often knows about activities before the Explore dive bridge mounts.
    private func primeLoggedActivityLatchFromKnownStateIfNeeded() {
        guard !latchedHasLoggedActivities else {
            if !hasAppliedDefaultSiteScope, prefersLogbookDefault, siteScope != .logbook {
                siteScope = .logbook
            }
            return
        }
        let profileID = accountSession.currentProfile?.id ?? ownerProfileID
        if let profileID,
           let index = OwnerDiveIndexSessionCache.resolve(ownerProfileID: profileID),
           !index.numberingRows.isEmpty {
            latchedHasLoggedActivities = true
            if !hasAppliedDefaultSiteScope {
                siteScope = .logbook
            }
            ExplorePinsDiagnostics.note("primed My Sites from OwnerDiveIndexSessionCache")
            return
        }
        guard let profileID else { return }
        var descriptor = FetchDescriptor<DiveActivity>(
            predicate: #Predicate<DiveActivity> { $0.ownerProfileID == profileID }
        )
        descriptor.fetchLimit = 1
        if let rows = try? modelContext.fetch(descriptor), !rows.isEmpty {
            latchedHasLoggedActivities = true
            if !hasAppliedDefaultSiteScope {
                siteScope = .logbook
            }
            ExplorePinsDiagnostics.note("primed My Sites from DiveActivity fetchLimit=1")
        }
    }

    private func applyDefaultSiteScopeIfNeeded() {
        // Prefer My Sites as soon as we know activities exist (latch / Home index) — do not
        // wait for the live bridge if that would flash All Sites first.
        if !hasAppliedDefaultSiteScope, prefersLogbookDefault, siteScope != .logbook {
            siteScope = .logbook
        }
        guard ExploreScopeCacheRebuildPresentation.shouldApplyDefaultSiteScope(
            hasAppliedDefaultSiteScope: hasAppliedDefaultSiteScope,
            hasReceivedLiveDiveSnapshot: hasReceivedLiveDiveSnapshot || latchedHasLoggedActivities
        ) else { return }
        applyPreferredSiteScope(hasLoggedActivities: hasLoggedActivities)
    }

    /// Applies All Sites / My Sites preference without blanking the map when My Sites pins
    /// are not ready yet (defers the toggle until the activity-aware cache has logbook sites).
    private func applyPreferredSiteScope(hasLoggedActivities: Bool) {
        let desired = ExploreSiteScopePresentation.defaultScope(
            hasLoggedActivities: hasLoggedActivities
        )
        if ExploreScopeCacheRebuildPresentation.shouldDeferDefaultLogbookScope(
            desiredScope: desired,
            logbookPlottableCount: scopeCache.plottableSites(for: .logbook).count
        ) {
            // Still show My Sites on the toggle while pins catch up.
            if desired == .logbook, siteScope != .logbook {
                siteScope = .logbook
            }
            return
        }
        hasAppliedDefaultSiteScope = true
        guard siteScope != desired else { return }
        siteScope = desired
        applyScopePresentation()
    }

    /// Instant All Sites paint from launch prewarm — only when All Sites is the preferred default.
    @discardableResult
    private func seedPinsFromSessionCacheIfNeeded() -> Bool {
        guard displayedPlottableSites.isEmpty else { return true }
        if scopeCache != .empty {
            applyScopePresentation()
            if !displayedPlottableSites.isEmpty { return true }
        }
        guard let warm = ExploreSiteScopeSessionCache.cachedReferenceSnapshot() else {
            return false
        }
        scopeCache = warm
        guard ExploreScopeCacheRebuildPresentation.shouldPaintAllSitesSessionSeed(
            prefersLogbookDefault: prefersLogbookDefault
        ) else {
            ExplorePinsDiagnostics.note(
                "session cache held for My Sites default allSites=\(warm.allSitesPlottableSites.count)"
            )
            return false
        }
        applyScopePresentation()
        ExplorePinsDiagnostics.note(
            "seed from session cache allSites=\(warm.allSitesPlottableSites.count) display=\(displayedPlottableSites.count)"
        )
        return !displayedPlottableSites.isEmpty
    }

    private func rebuildScopeCacheOnAppearIfNeeded() {
        // Blank map is always a rebuild — do not trust a stale applied sync token while
        // `displayedPlottableSites` is empty (idle-tab regressions left the map at sites=0).
        if displayedPlottableSites.isEmpty {
            if seedPinsFromSessionCacheIfNeeded() {
                // Still refresh logbook/visited tint in the background.
                scheduleScopeCacheRebuild()
                return
            }
            scheduleScopeCacheRebuild()
            return
        }
        let token = scopeCacheSyncToken
        guard ExploreScopeCacheAppearPresentation.shouldRebuildScopeCacheOnAppear(
            isCacheEmpty: scopeCache == .empty,
            appliedSyncToken: appliedScopeCacheSyncToken,
            currentSyncToken: token
        ) else {
            ExplorePinsDiagnostics.note(
                "appear rebuild skipped cacheEmpty=\(scopeCache == .empty) display=\(displayedPlottableSites.count)"
            )
            return
        }
        scheduleScopeCacheRebuild()
    }

    private func applyOwnerDiveActivitiesFromBridge(_ activities: [DiveActivity]) {
        ownerDiveActivities = activities
        // Never clear the latch on a transient empty delivery — that re-defaults to All Sites.
        if !activities.isEmpty {
            latchedHasLoggedActivities = true
        }
        let wasFirstSnapshot = !hasReceivedLiveDiveSnapshot
        hasReceivedLiveDiveSnapshot = true
        if RootTabOwnerDiveQueryPresentation.shouldPublishOwnerDiveIndex(
            isTabSelected: isExploreTabSelected,
            activityCount: activities.count
        ), let profileID = accountSession.currentProfile?.id ?? ownerProfileID {
            OwnerDiveIndexSessionCache.publish(
                activities: activities,
                ownerProfileID: profileID
            )
        }
        // Rebuild whenever the bridge delivers — first paint often raced an empty activity set.
        scheduleScopeCacheRebuild()
        if wasFirstSnapshot {
            applyDefaultSiteScopeIfNeeded()
        } else {
            applyPreferredSiteScope(hasLoggedActivities: !activities.isEmpty)
        }
    }

    /// Soft-first reference pins off-main, then full catalog/user overlay also off-main
    /// (background **`ModelContext`**). Never run ~3k-site `make()` on MainActor.
    private func scheduleScopeCacheRebuild() {
        // Do not require RootTabSelectionStore — iOS 26 can show Explore while selected lags.
        // Prefer live session profile; fall back to the tab's owner ID so logbook site IDs
        // are not wiped to [] when `currentProfile` is briefly nil.
        let profileID = accountSession.currentProfile?.id ?? ownerProfileID
        let catalogPersistentIDs = diveSites.map(\.persistentModelID)
        let userSitePersistentIDs = userDiveSites.map(\.persistentModelID)
        let activities = ownerDiveActivitiesForScope
        let logbookSiteIDs = ExploreSiteScopePresentation.logbookSiteIDs(
            ownerActivities: activities,
            ownerProfileID: profileID
        )
        let syncToken = scopeCacheSyncToken
        let container = modelContext.container
        // When the dive bridge has not delivered yet, background build can still resolve
        // My Sites IDs from the owner profile (see **`ExploreSiteScopeCacheBackgroundBuild`**).
        let ownerIDForLogbookFallback =
            (logbookSiteIDs.isEmpty && (latchedHasLoggedActivities || prefersLogbookDefault))
            ? profileID
            : nil
        scopeCacheRebuildTask?.cancel()
        scopeCacheRebuildGeneration &+= 1
        let generation = scopeCacheRebuildGeneration
        isScopeCacheRebuildInFlight = true

        if scopeCache == .empty {
            ExplorePinsDiagnostics.resetSession()
        }
        ExplorePinsDiagnostics.note(
            "rebuild start gen=\(generation) cacheEmpty=\(scopeCache == .empty) catalog=\(catalogPersistentIDs.count) userSites=\(userSitePersistentIDs.count) logbookIDs=\(logbookSiteIDs.count)"
        )

        scopeCacheRebuildTask = Task(priority: .userInitiated) {
            defer {
                if ExploreScopeCacheRebuildPresentation.shouldClearRebuildInFlight(
                    taskGeneration: generation,
                    activeGeneration: scopeCacheRebuildGeneration
                ) {
                    isScopeCacheRebuildInFlight = false
                    // Cancelled predecessors used to leave inFlight stuck true → endless spinner.
                    if displayedPlottableSites.isEmpty, scopeCache != .empty {
                        applyScopePresentation()
                    }
                }
            }
            // Reference-only soft paint (no SwiftData) so the map is not blank while full build runs.
            let referenceSnapshot = await Task.detached(priority: .userInitiated) {
                ExploreSiteScopeCache.make(
                    catalog: [],
                    userSites: [],
                    logbookSiteIDs: logbookSiteIDs
                )
            }.value
            guard !Task.isCancelled else {
                ExplorePinsDiagnostics.note("rebuild cancelled after reference gen=\(generation)")
                return
            }
            scopeCache = referenceSnapshot
            ExploreSiteScopeSessionCache.storeReferenceSnapshot(referenceSnapshot)
            applyScopePresentation()
            ExplorePinsDiagnostics.note(
                "rebuild reference gen=\(generation) allSites=\(referenceSnapshot.allSitesPlottableSites.count) display=\(displayedPlottableSites.count)"
            )

            let fullSnapshot = await Task.detached(priority: .userInitiated) {
                ExploreSiteScopeCacheBackgroundBuild.makeSnapshot(
                    container: container,
                    catalogPersistentIDs: catalogPersistentIDs,
                    userSitePersistentIDs: userSitePersistentIDs,
                    logbookSiteIDs: logbookSiteIDs,
                    ownerProfileID: ownerIDForLogbookFallback
                )
            }.value
            guard !Task.isCancelled else {
                ExplorePinsDiagnostics.note("rebuild cancelled before full apply gen=\(generation)")
                return
            }
            scopeCache = fullSnapshot
            ExploreSiteScopeSessionCache.storeReferenceSnapshot(fullSnapshot)
            appliedScopeCacheSyncToken = syncToken
            if let profileID {
                OwnerDiveIndexSessionCache.publish(
                    activities: activities,
                    ownerProfileID: profileID
                )
            }
            applyScopePresentation()
            applyDefaultSiteScopeIfNeeded()
            ExplorePinsDiagnostics.note(
                "rebuild done gen=\(generation) allSites=\(fullSnapshot.allSitesPlottableSites.count) logbook=\(fullSnapshot.logbookPlottableSites.count) display=\(displayedPlottableSites.count) scope=\(siteScope)"
            )
        }
    }

    private func applyScopePresentation() {
        // Never publish pins from an uninitialized cache (map wipe).
        guard ExploreScopeCacheRebuildPresentation.shouldApplyScopePresentation(
            isCacheEmpty: scopeCache == .empty
        ) else {
            ExplorePinsDiagnostics.note("apply skipped — cache empty")
            return
        }
        let expectsLogbookPins = !scopeCache.logbookSiteIDs.isEmpty
        let scopedSites = scopeCache.plottableSites(for: siteScope)
        let decision = ExploreScopeCacheRebuildPresentation.plottableSitesForDisplay(
            siteScope: siteScope,
            scopedSitesCount: scopedSites.count,
            allSitesCount: scopeCache.allSitesPlottableSites.count,
            currentlyDisplayingSites: !displayedPlottableSites.isEmpty,
            prefersLogbookDefault: prefersLogbookDefault,
            isScopeCacheRebuildInFlight: isScopeCacheRebuildInFlight,
            expectsLogbookPins: expectsLogbookPins
        )
        switch decision {
        case .keepWaitingForLogbook:
            ExplorePinsDiagnostics.note("apply waiting for My Sites pins (rebuild in flight)")
            scheduleDisplayedListRowsRefresh(immediate: true)
            return
        case .keepCurrentDisplay:
            ExplorePinsDiagnostics.note(
                "apply keepCurrent scoped=0 all=\(scopeCache.allSitesPlottableSites.count)"
            )
            scheduleDisplayedListRowsRefresh(immediate: true)
            return
        case .useAllSitesFallback:
            guard ExploreScopeCacheRebuildPresentation.shouldFallbackToAllSitesWhileLogbookEmpty(
                prefersLogbookDefault: prefersLogbookDefault,
                isScopeCacheRebuildInFlight: isScopeCacheRebuildInFlight,
                expectsLogbookPins: expectsLogbookPins
            ) else {
                ExplorePinsDiagnostics.note("apply skip All Sites fallback — rebuild in flight")
                scheduleDisplayedListRowsRefresh(immediate: true)
                return
            }
            displayedPlottableSites = scopeCache.allSitesPlottableSites
            displayedPlottableSignature = scopeCache.allSitesPlottableSignature
            if siteScope != .allSites {
                siteScope = .allSites
            }
            ExplorePinsDiagnostics.note(
                "apply fallback allSites=\(displayedPlottableSites.count)"
            )
            scheduleDisplayedListRowsRefresh(immediate: true)
            return
        case .useScopedSites:
            break
        }
        displayedPlottableSites = scopedSites
        displayedPlottableSignature = scopeCache.plottableSignature(for: siteScope)
        if siteScope == .logbook, !scopedSites.isEmpty {
            hasAppliedDefaultSiteScope = true
        }
        ExplorePinsDiagnostics.note(
            "apply display=\(scopedSites.count) scope=\(siteScope)"
        )
        scheduleDisplayedListRowsRefresh(immediate: true)
    }

    private func scheduleDisplayedListRowsRefresh(immediate: Bool = false) {
        listRowsRefreshTask?.cancel()
        let scope = siteScope
        let rows = scopeCache.listRows(for: scope)
        let debounceNanoseconds = immediate
            ? UInt64(0)
            : CatalogSearchPresentation.debounceNanoseconds

        listRowsRefreshTask = Task {
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled else { return }

            let filteredRows = await Task.detached {
                ExploreSiteScopeCache.filteringListRows(rows, scope: scope, query: "")
            }.value

            guard !Task.isCancelled else { return }
            displayedListRows = filteredRows
        }
    }

    private func exploreSiteRowAccessibilityIdentifier(for row: ExploreDiveSiteRowDisplayData) -> String {
        if let referenceID = row.referenceID {
            return "Explore.ReferenceSiteRow.\(referenceID)"
        }
        return "Explore.SiteRow.\(row.id.uuidString)"
    }

    private var exploreSiteListEmptyState: some View {
        VStack(spacing: AppTheme.Spacing.lg) {
            Spacer(minLength: AppTheme.Spacing.lg)

            Image(systemName: siteScope == .logbook ? "book.closed" : "globe.americas")
                .font(.system(size: 48))
                .foregroundStyle(AppTheme.Colors.accent.opacity(0.85))

            Text(siteScope == .logbook ? "No sites yet" : "No dive sites available")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .multilineTextAlignment(.center)

            Text(
                siteScope == .logbook
                    ? "Sites appear here after you log or import dives linked to a dive site. Switch to All Sites to browse the full catalog."
                    : "The bundled dive site catalog could not be loaded."
            )
            .font(.body)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .multilineTextAlignment(.center)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func applyExploreTabSelection(_ selected: Bool, source: String) {
        let becameSelected = selected && !isExploreTabSelected
        isExploreTabSelected = selected
        CatalogTabLoadDiagnostics.note("explore.selection source=\(source) selected=\(selected)")
        guard selected else { return }
        // Always re-prime on select — first mount often races the dive bridge.
        primeLoggedActivityLatchFromKnownStateIfNeeded()
        applyDefaultSiteScopeIfNeeded()
        warmMapsIfExploreSelected()
        seedPinsFromSessionCacheIfNeeded()
        if becameSelected || displayedPlottableSites.isEmpty || scopeCache.logbookPlottableSites.isEmpty {
            rebuildScopeCacheOnAppearIfNeeded()
        }
    }

    private func warmMapsIfExploreSelected() {
        guard isExploreTabSelected else { return }
        MapKitWarmup.warmUpIfNeeded()
        #if canImport(GoogleMaps)
        GoogleMapsWarmup.warmUpIfNeeded()
        #endif
    }

    private func loadMarineLifeCatalogIfNeeded(force: Bool = false) async {
        let shouldFetch = LazyRootTabPresentation.shouldFetchCatalog(
            hasLoadedCatalog: hasLoadedMarineLifeCatalog,
            force: force
        )
        CatalogTabLoadDiagnostics.note(
            "explore.marine gate shouldFetch=\(shouldFetch) force=\(force) hasLoaded=\(hasLoadedMarineLifeCatalog)"
        )
        guard shouldFetch else { return }
        CatalogTabLoadDiagnostics.note("explore.marine.start")
        let loaded = await MarineLifeCatalogLoader.loadSortedCatalog(modelContext: modelContext)
        CatalogTabLoadDiagnostics.note(
            "explore.marine.fetched count=\(loaded.count) cancelled=\(Task.isCancelled)"
        )
        guard !Task.isCancelled else { return }
        marineLifeCatalog = loaded
        hasLoadedMarineLifeCatalog = true
    }

    private func loadDiveSiteCatalogIfNeeded(force: Bool = false) async {
        let shouldFetch = LazyRootTabPresentation.shouldFetchCatalog(
            hasLoadedCatalog: hasLoadedDiveSiteCatalog,
            force: force
        )
        CatalogTabLoadDiagnostics.note(
            "explore.sites gate shouldFetch=\(shouldFetch) force=\(force) hasLoaded=\(hasLoadedDiveSiteCatalog)"
        )
        guard shouldFetch else { return }
        CatalogTabLoadDiagnostics.note("explore.sites.start")
        let loadedSites = await DiveSiteCatalogLoader.loadSortedCatalog(modelContext: modelContext)
        let loadedUserSites = (try? modelContext.fetch(
            FetchDescriptor<UserDiveSite>(sortBy: [SortDescriptor(\.siteName)])
        )) ?? []
        let storeSiteCount = (try? modelContext.fetchCount(FetchDescriptor<DiveSite>())) ?? -1
        let referenceCount = DiveSiteReferenceCatalog.bundledReference().count
        CatalogTabLoadDiagnostics.note(
            "explore.sites.fetched bound=\(loadedSites.count) store=\(storeSiteCount) user=\(loadedUserSites.count) reference=\(referenceCount) cancelled=\(Task.isCancelled)"
        )
        guard !Task.isCancelled else { return }
        diveSites = loadedSites
        userDiveSites = loadedUserSites
        hasLoadedDiveSiteCatalog = true
        scheduleEmptyDiveSiteCatalogRetryIfNeeded()
    }

    /// Catalog store / hydrate may finish after the first empty bind — one catch-up only.
    private func scheduleEmptyDiveSiteCatalogRetryIfNeeded() {
        guard hasLoadedDiveSiteCatalog, diveSites.isEmpty, !didScheduleEmptyDiveSiteCatalogRetry else {
            return
        }
        didScheduleEmptyDiveSiteCatalogRetry = true
        CatalogTabLoadDiagnostics.note("explore.sites.emptyRetry.scheduled")
        Task {
            try? await Task.sleep(
                nanoseconds: LazyRootTabPresentation.emptyCatalogRetryNanoseconds
            )
            guard !Task.isCancelled else {
                CatalogTabLoadDiagnostics.note("explore.sites.emptyRetry.cancelled")
                return
            }
            CatalogTabLoadDiagnostics.note("explore.sites.emptyRetry.fire")
            await loadDiveSiteCatalogIfNeeded(force: true)
        }
    }

    private func pushExplore(_ route: ExploreRoute) {
        NavigationStackPushCoalescing.append(route, to: &path)
    }
}

private struct ExploreDiveSiteListSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.tabUnselected)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, AppTheme.Spacing.sm)
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview {
    ExploreView(ownerProfileID: nil)
        .environment(RootTabSelectionStore())
        .modelContainer(try! AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true))
}
