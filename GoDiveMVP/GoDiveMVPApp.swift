//
//  GoDiveMVPApp.swift
//  GoDiveMVP
//
//  Created by André Dugas on 4/1/26.
//

import SwiftData
import SwiftUI
import UIKit

@main
struct GoDiveMVPApp: App {
    // Firebase is configured in GoDiveGoogleMapsAppDelegate.init(), which runs when this
    // adaptor creates the delegate instance — before init() body and before any Firebase
    // SDK method swizzling can trigger I-COR000003.
    #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(GoDiveGoogleMapsAppDelegate.self) private var googleMapsAppDelegate
    #endif

    @State private var accountSession: AccountSession
    @State private var productionContainer: ModelContainer?

    init() {
        // Firebase already configured by the adaptor's delegate init above.
        _accountSession = State(initialValue: AccountSession.shared)
        AppLaunchTimelineLog.processStart()
        AppUserSettings.registerDefaultValues()
        #if DEBUG
        if !GoDiveUnitTestHost.isActive() {
            GoDiveOneTimeSheetReplay.applyIfRequested()
        }
        #endif
        GoDiveMediaDiskMaintenance.installSharedURLCacheLimits()
        #if DEBUG
        let shouldOpenExploreMap = GoDiveUITestConfiguration.shouldOpenExploreMap
        #else
        let shouldOpenExploreMap = false
        #endif
        // The unit-test host must not open the on-disk store. That load starts
        // SwiftData work that deadlocks later in-memory containers on the simulator.
        if GoDiveUnitTestHost.isActive() {
            return
        }
        guard GoDiveUITestConfiguration.isActive, !shouldOpenExploreMap else {
            AppModelContainer.beginLoadingProductionIfNeeded()
            return
        }
        UIView.setAnimationsEnabled(false)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                let shouldOpenExploreMap = GoDiveUITestConfiguration.shouldOpenExploreMap
                #else
                let shouldOpenExploreMap = false
                #endif
                if GoDiveUnitTestHost.isActive() {
                    Color.clear
                } else if GoDiveUITestConfiguration.isActive, !shouldOpenExploreMap {
                    GoDiveUITestRootView()
                } else if let container = productionContainer {
                    ProductionAppRoot(
                        container: container,
                        onReplaceContainer: { productionContainer = $0 },
                        accountSession: accountSession
                    )
                    .environment(AppNetworkConnectivityMonitor.shared)
                } else {
                    AppLaunchOverlay()
                        .task { productionContainer = await AppModelContainer.loadProduction() }
                }
            }
            .onAppear {
                AppLaunchFirstFrameProbe.armIfNeeded()
            }
        }
    }

}

/// Production shell — scene lifecycle clears Home media warm caches when the app backgrounds.
private struct ProductionAppRoot: View {
    let container: ModelContainer
    let onReplaceContainer: (ModelContainer) -> Void
    @Bindable var accountSession: AccountSession
    @Environment(\.scenePhase) private var scenePhase
    @State private var didRunPostSignInCloudKitReconnect = false
    @State private var isSessionRestoreAllowed = false

    var body: some View {
        AppSessionRootView(isSessionRestoreAllowed: isSessionRestoreAllowed)
            .environment(accountSession)
            .modelContainer(container)
            .task(id: ObjectIdentifier(container)) {
                accountSession.registerActiveModelContainer(container)
                accountSession.cloudKitContainerReconnectHandler = {
                    await performModelContainerCloudKitReconnect()
                }
                clearStalePendingCloudKitReconnectIfAlreadyEnabled()
                // Allow session restore immediately — CloudKit kickstart must not serialize Gate 2.
                isSessionRestoreAllowed = true
                // Kick after Home chrome is ready (see onChange below) so main-context
                // fetchCounts do not contend with Gate 2 restore + Gate 3 @Query.
            }
            .onChange(of: scenePhase) { _, phase in
                CrashReportingService.updateSessionPhase(phase)
                if phase == .active {
                    AccountSessionCloudKitIdentityObserver.reconcileOnForegroundIfNeeded(container: container)
                    GoDiveCloudKitBackgroundSync.scheduleNextOpportunities()
                    GoDiveCloudKitForegroundImportWindow.runIfNeeded(
                        container: container,
                        ownerProfileID: accountSession.currentProfile?.id,
                        appleUserIdentifier: accountSession.currentProfile?.appleUserIdentifier
                            ?? GoDiveKeychainStore.string(for: .lastAppleUserIdentifier)
                    )
                    Task {
                        await GoDiveBuddyActivityPushPreferenceSync.uploadCurrentPreference()
                        await GoDiveFirebaseCloudMessaging.registerForFriendInvitePushesIfNeeded()
                    }
                    if let ownerID = accountSession.currentProfile?.id {
                        Task {
                            await GoDiveBuddyShareBackgroundUpload.resumePendingWork(
                                ownerProfileID: ownerID,
                                modelContext: ModelContext(container),
                                contentResume: .continueInterrupted
                            )
                        }
                        Task { @MainActor in
                            await EquipmentServiceReminderScheduler.resyncOwnedEquipment(
                                ownerProfileID: ownerID,
                                modelContext: ModelContext(container)
                            )
                            await DiveTripReminderScheduler.resyncOwnedTrips(
                                ownerProfileID: ownerID,
                                modelContext: ModelContext(container)
                            )
                            if let profile = accountSession.currentProfile {
                                let tripShareContext = ModelContext(container)
                                // Must use an owner registered in this context — cross-context
                                // DiveTripBuddyLink relationships fatalError (SwiftData).
                                if let ownerInContext = GoDiveTripShareMaterializer.ownerInSameContext(
                                    profile,
                                    modelContext: tripShareContext
                                ) {
                                    await GoDiveTripShareSync.reconcileIncoming(
                                        owner: ownerInContext,
                                        modelContext: tripShareContext
                                    )
                                    await GoDiveTripShareSync.reconcileOutgoingAcceptances(
                                        owner: ownerInContext,
                                        modelContext: tripShareContext
                                    )
                                }
                            }
                        }
                    }
                }
                if phase == .background {
                    GoDiveCloudKitBackgroundSync.scheduleNextOpportunities()
                    GoDiveBuddyShareBackgroundUpload.scheduleProcessingIfNeeded()
                    if let ownerID = accountSession.currentProfile?.id {
                        Task {
                            await GoDiveBuddyShareBackgroundUpload.resumePendingWork(
                                ownerProfileID: ownerID,
                                modelContext: ModelContext(container),
                                contentResume: .leaveUnfinished
                            )
                        }
                    }
                    Task { @MainActor in
                        DiveMediaReferenceLoader.clearSessionMediaCaches()
                    }
                    Task {
                        await GoDiveMediaDiskMaintenance.reclaimEphemeralMediaCaches()
                    }
                }
            }
            .task {
                CrashReportingService.startAtLaunch(container: container)
                GoDiveSecurityEventJournal.configure(container: container)
                // Identity observer stays early — it only registers for CK import notifications
                // (needed if restore/sign-in races an import). Heavy kick() is deferred.
                AccountSessionCloudKitIdentityObserver.startIfNeeded(container: container)
                AppLaunchMaintenance.runInBackground(container: container)
                GoDiveCloudKitBackgroundSync.scheduleNextOpportunities()
                if accountSession.pendingICloudDiveLogReconnectOnNextLaunch,
                   accountSession.showsMainAppShell,
                   !didRunPostSignInCloudKitReconnect
                {
                    didRunPostSignInCloudKitReconnect = true
                    await runPostSignInCloudKitReconnect()
                }
                if accountSession.showsMainAppShell {
                    HomeCarouselLaunchPreload.preloadStoredPicksIfCurrent(
                        ownerProfileID: accountSession.currentProfile?.id
                    )
                    await scheduleDeferredMapWarmupFallback()
                }
            }
            .onChange(of: accountSession.isRestoringSession) { _, restoring in
                guard !restoring else { return }
                // After Gate 2 — APNs registration no longer contends with store open / restore.
                GoDiveFirebaseCloudMessaging.registerForRemoteNotificationsIfNeeded()
            }
            .onChange(of: accountSession.isHomeLaunchChromeReady) { _, isReady in
                guard isReady else { return }
                // Quiet window so first Home taps are not sharing MainActor with fetchCount / CK.
                Task { @MainActor in
                    let deferNs =
                        AppLaunchPostOverlayPresentation.postChromeCloudKitKickDeferNanoseconds
                    if deferNs > 0 {
                        try? await Task.sleep(nanoseconds: deferNs)
                    }
                    guard accountSession.isHomeLaunchChromeReady else { return }
                    GoDiveCloudKitDiveLogSyncKickstart.kick(container: container)
                }
            }
            .onChange(of: accountSession.showsMainAppShell) { _, showsMain in
                guard showsMain else { return }
                if accountSession.pendingICloudDiveLogReconnectOnNextLaunch,
                   !didRunPostSignInCloudKitReconnect
                {
                    didRunPostSignInCloudKitReconnect = true
                    Task { @MainActor in
                        await runPostSignInCloudKitReconnect()
                    }
                }
                HomeCarouselLaunchPreload.preloadStoredPicksIfCurrent(
                    ownerProfileID: accountSession.currentProfile?.id
                )
                Task {
                    await GoDiveBuddyActivityPushPreferenceSync.uploadCurrentPreference()
                    await GoDiveFirebaseCloudMessaging.registerForFriendInvitePushesIfNeeded()
                }
                Task {
                    await scheduleDeferredMapWarmupFallback()
                }
            }
            #if DEBUG
            .task {
                if MockDataSeeding.isLaunchSeedingEnabled {
                    await seedMockDataIfNeeded(container: container)
                }
            }
            .task(id: accountSession.currentProfile?.id) {
                GoDiveFriendShareRefreshLaunchEnqueue.runOnceIfRequested(
                    profile: accountSession.currentProfile,
                    container: container
                )
            }
            #endif
    }

    @MainActor
    private func performModelContainerCloudKitReconnect() async {
        let newContainer = await AppModelContainer.reloadProductionAfterCloudKitReconnect()
        onReplaceContainer(newContainer)
        accountSession.registerActiveModelContainer(newContainer)
        AccountSessionCloudKitIdentityObserver.setActiveContainer(newContainer)
        GoDiveSecurityEventJournal.configure(container: newContainer)
        GoDiveCloudKitDiveLogSyncKickstart.kick(container: newContainer)
    }

    @MainActor
    private func runPostSignInCloudKitReconnect() async {
        await performModelContainerCloudKitReconnect()
        let context = accountSession.activeModelContainer?.mainContext ?? container.mainContext
        await accountSession.finishAfterScheduledCloudKitReconnect(modelContext: context)
    }

    @MainActor
    private func clearStalePendingCloudKitReconnectIfAlreadyEnabled() {
        guard accountSession.pendingICloudDiveLogReconnectOnNextLaunch else { return }
        guard GoDiveCloudKitDiveLogLocalStatus.readPrivateSyncState() == .enabled else { return }
        accountSession.acknowledgePendingICloudDiveLogReconnectReminder()
    }

    /// Late fallback if the user never opens Explore — prefer Explore-tab warm for first paint.
    private func scheduleDeferredMapWarmupFallback() async {
        let delay = AppLaunchPostOverlayPresentation.deferredMapWarmupDelaySeconds
        try? await Task.sleep(for: .seconds(delay))
        await MainActor.run {
            guard accountSession.showsMainAppShell else { return }
            MapKitWarmup.warmUpIfNeeded()
            #if canImport(GoogleMaps)
            GoogleMapsWarmup.warmUpIfNeeded()
            #endif
        }
    }

    #if DEBUG
    @MainActor
    private func seedMockDataIfNeeded(container: ModelContainer) async {
        let context = container.mainContext
        do {
            try MockDataSeeder.seedIfNeeded(
                context: context,
                resourceName: "dives_sample",
                resourceExtension: "json"
            )
            if let profile = accountSession.currentProfile {
                try DiveActivityOwnership.claimUnownedDives(for: profile, modelContext: context)
                try SnorkelActivityOwnership.claimUnownedSnorkels(for: profile, modelContext: context)
                try DiveBuddyOwnership.claimUnownedBuddies(for: profile, modelContext: context)
            }
        } catch {
            print("Mock data seeding failed: \(error)")
        }
    }
    #endif
}

