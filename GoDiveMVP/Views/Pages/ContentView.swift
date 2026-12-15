//
//  ContentView.swift
//  GoDiveMVP
//
//  Created by André Dugas on 4/1/26.
//

import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(AccountSession.self) private var accountSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppUserSettings.useImperialDisplayUnitsKey) private var useImperialDisplayUnits = true

    /// Selection binding is required for tab re-tap scroll-to-top / pop-to-root (see Apple Developer Forums thread 773497).
    @State private var selectedTab: RootTab = Self.initialTab

    #if DEBUG
    private static var initialTab: RootTab {
        GoDiveUITestConfiguration.shouldOpenExploreMap ? .explore : .home
    }
    #else
    private static let initialTab: RootTab = .home
    #endif
    /// Live selection for tab content (bubbles / warm-up) — see **`RootTabSelectionStore`**.
    @State private var rootTabSelectionStore = RootTabSelectionStore()
    @State private var searchQuery = ""
    @State private var searchContextTokens: [GlobalSearchPresentation.ContextToken] = []
    /// System search field. Arrival uses **`.searchTabSelection`**. After the X, this stays false until the search icon is tapped.
    @State private var isSearchPresented = false
    /// **`false`** only while putting the category page back after the X. Leaving it off keeps the search icon inside the tab group.
    @State private var searchActivatesOnSelection = true
    @State private var userChoseNonSearchTab = false
    @State private var tabBeforeSearch: RootTab = .home
    /// True while the system search field is up. The X clears it; a later deep link can then leave Search.
    @State private var searchInterfaceIsActive = false
    @State private var searchDismissRequested = false
    @State private var isRestoringSearchPage = false
    /// True while a search-field dismiss is being put back onto the category page.
    @State private var isKeepingSearchPage = false
    /// True while a search-icon tap is selecting Search again so the field can open.
    @State private var isReopeningSearchField = false
    @State private var suppressSearchPresentation = false
    @State private var suppressSearchPresentationTask: Task<Void, Never>?
    @State private var searchPageRestoreID = UUID()
    @State private var restoreSearchPageTask: Task<Void, Never>?
    @State private var logbookTabSelectionGeneration = 0
    @State private var pendingLogbookRoute: LogbookRoute?
    @State private var pendingHomeRoute: HomeRoute?
    /// Set when GoDive leaves the foreground while upload progress is showing or about to show.
    @State private var uploadLiveActivityWasInBackground = false
    @State private var showsActivityDeleteSuccessCheckmark = false
    @State private var activityDeleteSuccessHideTask: Task<Void, Never>?

    /// Tabs plus the system search field. Split from **`body`** so the deep-link chain stays type-checkable.
    private var rootTabShell: some View {
        // Prefer `$selectedTab` over a custom Binding — iOS 26 TabView has failed to call
        // custom setters while still changing the visible UIKit tab.
        TabView(selection: $selectedTab) {
            // Do **not** wrap tabs in LazyRootTabContent: iOS 26 TabView can freeze unselected
            // tab bodies, so Color.clear placeholders never swap after the first tab change.
            // Idle-tab cost is cut via selection-gated catalog `.task`s / dive bridges instead.
            Tab("Home", systemImage: "house", value: RootTab.home) {
                LogOverviewView(
                    ownerProfileID: accountSession.currentProfile?.id,
                    pendingRoute: $pendingHomeRoute
                )
                    .id(accountSession.currentProfile?.id)
            }

            Tab("Logbook", systemImage: "book.closed", value: RootTab.logbook) {
                LogbookView(
                    ownerProfileID: accountSession.currentProfile?.id,
                    pendingRoute: $pendingLogbookRoute,
                    logbookTabSelectionGeneration: logbookTabSelectionGeneration
                )
                    .id(accountSession.currentProfile?.id)
            }

            Tab("Field Guide", systemImage: "leaf", value: RootTab.fieldGuide) {
                FieldGuideView(ownerProfileID: accountSession.currentProfile?.id)
                    .id(accountSession.currentProfile?.id)
            }

            Tab("Explore", systemImage: "map", value: RootTab.explore) {
                ExploreView(ownerProfileID: accountSession.currentProfile?.id)
                    .id(accountSession.currentProfile?.id)
            }

            Tab(value: RootTab.search, role: .search) {
                GlobalSearchView(
                    ownerProfileID: accountSession.currentProfile?.id,
                    query: $searchQuery,
                    activeContextTokens: $searchContextTokens
                )
            }
        }
        .searchable(
            text: $searchQuery,
            tokens: $searchContextTokens,
            isPresented: $isSearchPresented,
            prompt: Text(GlobalSearchPresentation.searchPrompt)
        ) { token in
            Label(token.title, systemImage: token.systemImage)
        }
        .tabViewSearchActivation(
            (GlobalSearchTabActivationPresentation.usesSearchTabSelection && searchActivatesOnSelection)
                ? .searchTabSelection
                : .automatic
        )
        .id(accountSession.currentProfile?.id)
        .accessibilityIdentifier("GoDive.RootTabs")
        .tint(AppTheme.Colors.tabSelected)
        .goDiveRootTabBarChrome()
        .modifier(TabBarMinimizeWhenNotUITesting())
        .background { RootTabBarSelectionSyncInstaller() }
        .environment(rootTabSelectionStore)
        .environment(\.diveDisplayUnitSystem, useImperialDisplayUnits ? .imperial : .metric)
        .environment(\.openDiveImport) {
            selectedTab = .logbook
            pendingLogbookRoute = .addActivity
        }
        .onAppear {
            applyRootTabSelection(selectedTab, source: "onAppear")
            startFriendShareSaveObserverIfNeeded()
            // Cold start: notification tap often sets pending stores before this view exists
            // (NC posts are lost). Flush here — do not rely only on onChange(shell).
            openAllPendingDeepLinksIfNeeded()
        }
        .onChange(of: selectedTab) { previousTab, tab in
            handleSelectedTabChange(from: previousTab, to: tab)
        }
        .onChange(of: isSearchPresented) { _, isPresented in
            handleSearchPresentedChange(isPresented)
        }
        .onReceive(NotificationCenter.default.publisher(for: .rootTabBarUserWillSelect)) { notification in
            handleUserWillSelectTab(notification)
        }
        // Authoritative when SwiftUI selection binding stalls (device console: only logbook).
        .onReceive(NotificationCenter.default.publisher(for: .rootTabBarDidSelect)) { notification in
            handleTabBarDidSelect(notification)
        }
    }

    var body: some View {
        rootTabShell
        .onChange(of: accountSession.currentProfile?.id) { _, _ in
            startFriendShareSaveObserverIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                uploadLiveActivityWasInBackground = GoDiveBuddyShareContinuedUpload.mayPresentSystemProgress
            case .active:
                guard uploadLiveActivityWasInBackground else { return }
                uploadLiveActivityWasInBackground = false
                openUploadLiveActivitySettingsIfNeeded()
            default:
                break
            }
        }
        .onChange(of: accountSession.showsMainAppShell) { _, showsMain in
            guard showsMain else { return }
            openAllPendingDeepLinksIfNeeded()
        }
        .onChange(of: accountSession.isHomeLaunchChromeReady) { _, isReady in
            guard isReady else { return }
            openAllPendingDeepLinksIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: GarminImportBannerPresentation.openNotification)
        ) { note in
            guard canOpenPendingPushDeepLinks else { return }
            guard let route = note.userInfo?[GarminImportBannerPresentation.routeUserInfoKey] as? LogbookRoute else {
                return
            }
            selectedTab = .logbook
            pendingLogbookRoute = route
        }
        .onReceive(NotificationCenter.default.publisher(for: GoDiveFirebaseCloudMessaging.openFriendsListNotification)) { _ in
            guard canOpenPendingPushDeepLinks else { return }
            selectedTab = .logbook
            pendingLogbookRoute = .friends
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveFirebaseCloudMessaging.openBuddySharedActivityNotification
            )
        ) { _ in
            openPendingBuddySharedActivityFromPushIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveFirebaseCloudMessaging.openOwnedActivityFromLikeNotification
            )
        ) { _ in
            openPendingOwnedActivityFromLikePushIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveFirebaseCloudMessaging.openActivityFromMentionNotification
            )
        ) { _ in
            openPendingMentionFromPushIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: EquipmentServiceReminderSchedule.openEquipmentDetailNotification
            )
        ) { _ in
            openPendingEquipmentDetailFromReminderIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveSharedMediaUploadFailureNotificationPresentation.openActivitySettingsNotification
            )
        ) { _ in
            openPendingSharedMediaUploadSettingsIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: DiveTripReminderSchedule.openTripDetailNotification
            )
        ) { _ in
            openPendingTripDetailFromReminderIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveActivityShareInvitePushPresentation.openNotification
            )
        ) { _ in
            openPendingActivityShareInviteFromPushIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: ActivityShareInviteAcceptedNavigationStore.openNotification
            )
        ) { _ in
            openAcceptedActivityShareIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveTripSharePushPresentation.openTripShareInviteNotification
            )
        ) { _ in
            openPendingTripShareInviteFromPushIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveTripShareInviteAcceptedPushPresentation.openTripShareAcceptedNotification
            )
        ) { _ in
            openPendingTripShareAcceptedFromPushIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveFriendInvitePostRedeemNavigation.openFriendProfileNotification
            )
        ) { _ in
            openPendingFriendProfileAfterInviteRedeemIfNeeded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: ActivityDeleteSuccessPresentation.didDeleteNotification
            )
        ) { _ in
            handleActivityDeletedSuccessfully()
        }
        .overlay {
            if showsActivityDeleteSuccessCheckmark {
                ActivityDeleteSuccessCheckmarkOverlay()
            }
        }
    }

    private func handleSelectedTabChange(from previousTab: RootTab, to tab: RootTab) {
        if isRestoringSearchPage {
            isRestoringSearchPage = false
            applyRootTabSelection(tab, source: "swiftUI")
            return
        }
        if isReopeningSearchField, tab != .search, !userChoseNonSearchTab {
            return
        }
        if isKeepingSearchPage, tab != .search, !userChoseNonSearchTab {
            return
        }
        applyRootTabSelection(tab, source: "swiftUI")
        if tab == .logbook {
            logbookTabSelectionGeneration += 1
        }
        let searchWasDismissed = searchInterfaceIsActive || searchDismissRequested
        if GlobalSearchTabActivationPresentation.shouldKeepSearchPage(
            previousTab: previousTab,
            newTab: tab,
            tabBeforeSearch: tabBeforeSearch,
            userChoseTab: userChoseNonSearchTab,
            searchWasDismissed: searchWasDismissed
        ) {
            searchInterfaceIsActive = false
            searchDismissRequested = false
            keepSearchPageAfterFieldDismiss()
            return
        }
        if previousTab != .search, tab == .search {
            tabBeforeSearch = previousTab
            if searchActivatesOnSelection {
                searchInterfaceIsActive = true
            }
        }
        if tab != .search {
            searchInterfaceIsActive = false
            searchDismissRequested = false
        }
        cancelSearchPageRestore()
        allowSearchPresentation()
        userChoseNonSearchTab = false
        searchActivatesOnSelection = true
    }

    private func handleSearchPresentedChange(_ isPresented: Bool) {
        if isPresented {
            searchInterfaceIsActive = true
            searchDismissRequested = false
        } else if searchInterfaceIsActive {
            searchDismissRequested = true
        }
        guard isPresented, suppressSearchPresentation else { return }
        isSearchPresented = false
    }

    private func handleUserWillSelectTab(_ notification: Notification) {
        guard let tab = RootTabBarSelectionSync.tab(from: notification) else { return }
        if tab == .search {
            cancelSearchPageRestore()
            allowSearchPresentation()
            searchActivatesOnSelection = true
            if GlobalSearchTabActivationPresentation.shouldReopenSearchField(
                tappedTab: tab,
                searchFieldIsPresented: isSearchPresented
            ) {
                reopenSearchField()
            }
        } else {
            isReopeningSearchField = false
            userChoseNonSearchTab = true
            cancelSearchPageRestore()
            allowSearchPresentation()
        }
    }

    private func handleTabBarDidSelect(_ notification: Notification) {
        guard let tab = RootTabBarSelectionSync.tab(from: notification) else { return }
        if isReopeningSearchField, tab != .search, !userChoseNonSearchTab {
            return
        }
        if isKeepingSearchPage, tab != .search, !userChoseNonSearchTab {
            snapSearchPageBack()
            return
        }
        applyRootTabSelection(tab, source: "uitabbar")
        if selectedTab != tab {
            selectedTab = tab
        }
    }

    /// The search field's X leaves the Search tab. Put the category page back without reopening the keyboard.
    private func keepSearchPageAfterFieldDismiss() {
        let restoreID = UUID()
        searchPageRestoreID = restoreID
        isKeepingSearchPage = true
        userChoseNonSearchTab = false
        searchActivatesOnSelection = false
        isSearchPresented = false
        suppressSearchPresentation = true
        suppressSearchPresentationTask?.cancel()
        suppressSearchPresentationTask = Task { @MainActor in
            try? await Task.sleep(
                nanoseconds: GlobalSearchTabActivationPresentation.dismissKeepsPageSuppressNanoseconds
            )
            guard !Task.isCancelled, searchPageRestoreID == restoreID else { return }
            suppressSearchPresentation = false
            searchActivatesOnSelection = true
            isKeepingSearchPage = false
        }
        snapSearchPageBack()
    }

    /// UIKit can report the pre-search tab after the X. Write Search again once activation is automatic.
    private func snapSearchPageBack() {
        let restoreID = searchPageRestoreID
        restoreSearchPageTask?.cancel()
        restoreSearchPageTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, searchPageRestoreID == restoreID, isKeepingSearchPage else { return }
            guard !userChoseNonSearchTab else { return }
            if selectedTab != .search {
                isRestoringSearchPage = true
                selectedTab = .search
            } else {
                selectedTab = tabBeforeSearch
                await Task.yield()
                guard searchPageRestoreID == restoreID, isKeepingSearchPage, !userChoseNonSearchTab else { return }
                isRestoringSearchPage = true
                selectedTab = .search
            }
            await Task.yield()
            guard searchPageRestoreID == restoreID, !userChoseNonSearchTab else { return }
            searchActivatesOnSelection = true
        }
    }

    /// Search icon tapped while the field is closed. Select the separated search tab again so Apple opens the field.
    private func reopenSearchField() {
        cancelSearchPageRestore()
        allowSearchPresentation()
        searchActivatesOnSelection = true
        isReopeningSearchField = true
        isSearchPresented = true
        Task { @MainActor in
            await Task.yield()
            guard isReopeningSearchField else { return }
            RootTabBarSearchFieldReactivation.reactivate()
            isSearchPresented = true
            if selectedTab != .search {
                isRestoringSearchPage = true
                selectedTab = .search
            }
            try? await Task.sleep(
                nanoseconds: GlobalSearchTabActivationPresentation.dismissKeepsPageSuppressNanoseconds
            )
            guard !Task.isCancelled else { return }
            isReopeningSearchField = false
        }
    }

    private func cancelSearchPageRestore() {
        searchPageRestoreID = UUID()
        isKeepingSearchPage = false
        restoreSearchPageTask?.cancel()
        restoreSearchPageTask = nil
    }

    private func allowSearchPresentation() {
        suppressSearchPresentationTask?.cancel()
        suppressSearchPresentationTask = nil
        suppressSearchPresentation = false
    }

    private func applyRootTabSelection(_ tab: RootTab, source: String) {
        let previous = rootTabSelectionStore.selected
        let shouldPublish = RootTabSelectionPresentation.shouldPublishSelectionChange(
            previous: previous,
            next: tab
        )
        if shouldPublish {
            rootTabSelectionStore.selected = tab
            RootTabBarSelectionSync.postSelectionDidChange(tab)
        }
        CrashBreadcrumbTrail.noteRootTab(tab)
        #if DEBUG
        print("[WaterBubbles] root_tab_selected=\(tab) source=\(source) published=\(shouldPublish)")
        #endif
    }

    private func handleActivityDeletedSuccessfully() {
        selectedTab = .logbook
        showsActivityDeleteSuccessCheckmark = true
        activityDeleteSuccessHideTask?.cancel()
        activityDeleteSuccessHideTask = Task { @MainActor in
            try? await Task.sleep(for: ActivityDeleteSuccessPresentation.overlayDuration)
            guard !Task.isCancelled else { return }
            showsActivityDeleteSuccessCheckmark = false
        }
    }

    private var canOpenPendingPushDeepLinks: Bool {
        GoDiveRootPushDeepLinkFlushPresentation.canOpenPendingRoutes(
            showsMainAppShell: accountSession.showsMainAppShell,
            isHomeLaunchChromeReady: accountSession.isHomeLaunchChromeReady
        )
    }

    private func openAllPendingDeepLinksIfNeeded() {
        openPendingFriendProfileAfterInviteRedeemIfNeeded()
        openPendingBuddySharedActivityFromPushIfNeeded()
        openPendingOwnedActivityFromLikePushIfNeeded()
        openPendingMentionFromPushIfNeeded()
        openPendingEquipmentDetailFromReminderIfNeeded()
        openPendingTripDetailFromReminderIfNeeded()
        openPendingSharedMediaUploadSettingsIfNeeded()
        openPendingTripShareInviteFromPushIfNeeded()
        openPendingTripShareAcceptedFromPushIfNeeded()
        openPendingActivityShareInviteFromPushIfNeeded()
        openAcceptedActivityShareIfNeeded()
    }

    private func openPendingBuddySharedActivityFromPushIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let target = GoDiveBuddyActivityPushNavigationStore.shared.consumePendingTarget() else {
            return
        }
        selectedTab = .logbook
        pendingLogbookRoute = .buddySharedDive(
            friendUID: target.friendUID,
            diveDocumentID: target.activityID
        )
    }

    private func openPendingOwnedActivityFromLikePushIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let target = GoDiveBuddyActivityLikedPushNavigationStore.shared.consumePendingTarget()
        else { return }
        selectedTab = .logbook
        pendingLogbookRoute = GoDiveBuddyActivityLikedPushPresentation.logbookRoute(for: target)
    }

    private func openPendingMentionFromPushIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let target = GoDiveBuddyActivityMentionedPushNavigationStore.shared.consumePendingTarget()
        else { return }
        selectedTab = .logbook
        let currentUID = GoDiveFirebaseAuthSession.currentFirebaseUID()
        if GoDiveBuddyActivityMentionedPushPresentation.isOwnedActivity(
            target: target,
            currentFirebaseUID: currentUID
        ) {
            GoDiveOwnedActivityCommentsDeepLinkStore.shared.setPending(activityID: target.activityID)
            pendingLogbookRoute = GoDiveBuddyActivityMentionedPushPresentation.ownedLogbookRoute(
                for: target
            )
        } else {
            GoDiveOwnedActivityCommentsDeepLinkStore.shared.clear()
            pendingLogbookRoute = GoDiveBuddyActivityMentionedPushPresentation.sharedLogbookRoute(
                for: target
            )
        }
    }

    private func openUploadLiveActivitySettingsIfNeeded() {
        guard GoDiveBuddyShareLiveActivityTapPresentation.shouldOpenActivitySettings(
            returnedFromBackground: true,
            systemProgressVisible: GoDiveBuddyShareContinuedUpload.isSystemProgressVisible
        ) else { return }
        guard let activityID = GoDiveBuddyShareContinuedUpload.systemProgressActivityID else { return }
        GoDiveSharedMediaUploadRetryStore.shared.setPending(activityID: activityID)
        openPendingSharedMediaUploadSettingsIfNeeded()
    }

    private func openPendingSharedMediaUploadSettingsIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard accountSession.currentProfile != nil else { return }
        guard let activityID = GoDiveSharedMediaUploadRetryStore.shared.consumePendingActivityID()
        else { return }
        let isScubaDive = OwnerDiveActivityLookup.dive(id: activityID, modelContext: modelContext) != nil
        let isSnorkel = !isScubaDive
            && OwnerDiveActivityLookup.snorkel(id: activityID, modelContext: modelContext) != nil
        guard let kind = GoDiveSharedMediaUploadFailureNotificationPresentation.activityKind(
            isScubaDive: isScubaDive,
            isSnorkel: isSnorkel
        ) else { return }
        GoDiveActivitySettingsDeepLinkStore.shared.setPending(activityID: activityID)
        selectedTab = .logbook
        pendingLogbookRoute = GoDiveSharedMediaUploadFailureNotificationPresentation.logbookRoute(
            activityID: activityID,
            kind: kind
        )
    }

    private func openPendingEquipmentDetailFromReminderIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let equipmentID = EquipmentServiceReminderNavigationStore.shared.consumePendingEquipmentID()
        else { return }
        selectedTab = .home
        pendingHomeRoute = .equipmentDetail(equipmentID)
    }

    private func openPendingTripDetailFromReminderIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let tripID = DiveTripReminderNavigationStore.shared.consumePendingTripID() else { return }
        selectedTab = .home
        pendingHomeRoute = .tripDetail(tripID)
    }

    private func openPendingActivityShareInviteFromPushIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let target = GoDiveActivityShareInvitePushNavigationStore.shared.consumePending()
        else { return }
        selectedTab = .logbook
        pendingLogbookRoute = .buddySharedDive(
            friendUID: target.sharerUID,
            diveDocumentID: target.sourceActivityID
        )
    }

    private func openAcceptedActivityShareIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let target = ActivityShareInviteAcceptedNavigationStore.shared.consumePending()
        else { return }
        selectedTab = .logbook
        pendingLogbookRoute = ActivityShareInviteAcceptedNavigation.logbookRoute(
            activityID: target.activityID,
            kind: target.kind
        )
    }

    private func openPendingTripShareInviteFromPushIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let target = GoDiveTripSharePushNavigationStore.shared.consumePending() else { return }
        guard let owner = accountSession.currentProfile else {
            GoDiveTripSharePushNavigationStore.shared.setPending(target)
            return
        }
        Task { @MainActor in
            let localTripID = await GoDiveTripShareSync.ensureMaterializedTrip(
                inviteID: target.inviteID,
                sharerUID: target.sharerUID,
                tripID: target.tripID,
                owner: owner,
                modelContext: modelContext
            )
            guard let localTripID else { return }
            selectedTab = .home
            pendingHomeRoute = .tripDetail(localTripID)
        }
    }

    private func openPendingTripShareAcceptedFromPushIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let target = GoDiveTripShareInviteAcceptedPushNavigationStore.shared.consumePending()
        else { return }
        guard let owner = accountSession.currentProfile else {
            GoDiveTripShareInviteAcceptedPushNavigationStore.shared.setPending(target)
            return
        }
        _ = GoDiveTripShareSync.applyAcceptedPush(
            tripID: target.tripID,
            friendUID: target.friendUID,
            ownerProfileID: owner.id,
            modelContext: modelContext
        )
        selectedTab = .home
        pendingHomeRoute = .tripDetail(target.tripID)
    }

    private func openPendingFriendProfileAfterInviteRedeemIfNeeded() {
        guard canOpenPendingPushDeepLinks else { return }
        guard let friend = GoDiveFriendInvitePostRedeemNavigationStore.shared.consumePendingFriend() else {
            return
        }
        selectedTab = .logbook
        pendingLogbookRoute = .friendProfile(friend)
    }

    private func startFriendShareSaveObserverIfNeeded() {
        guard accountSession.isSignedIn, let ownerID = accountSession.currentProfile?.id else {
            GoDiveFriendShareRefreshCoordinator.stopObservingSaves()
            return
        }
        GoDiveFriendShareRefreshCoordinator.startObservingSaves(
            ownerProfileID: ownerID,
            modelContext: modelContext
        )
        GoDiveFriendShareProfileTrackRepublish.scheduleOneTimeRepublishIfNeeded(
            ownerProfileID: ownerID,
            modelContext: modelContext
        )
        Task {
            await GoDiveBuddyShareBackgroundUpload.resumePendingWork(
                ownerProfileID: ownerID,
                modelContext: modelContext,
                contentResume: .continueInterrupted
            )
        }
        if let profile = accountSession.currentProfile {
            Task { @MainActor in
                await GoDiveTripShareSync.reconcileIncoming(
                    owner: profile,
                    modelContext: modelContext
                )
                await GoDiveTripShareSync.reconcileOutgoingAcceptances(
                    owner: profile,
                    modelContext: modelContext
                )
            }
        }
    }
}

private struct TabBarMinimizeWhenNotUITesting: ViewModifier {
    func body(content: Content) -> some View {
        if GoDiveUITestConfiguration.isActive {
            content
        } else {
            content.tabBarMinimizeBehavior(.onScrollDown)
        }
    }
}

#Preview {
    ContentView()
}
