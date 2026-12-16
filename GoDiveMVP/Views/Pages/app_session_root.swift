import SwiftData
import SwiftUI

/// Gates **`ContentView`** behind Sign in with Apple when no local profile session exists.
struct AppSessionRootView: View {
    /// **`false`** until **`ProductionAppRoot`** registers the live container + CloudKit reconnect handler.
    var isSessionRestoreAllowed = true

    @Environment(AccountSession.self) private var accountSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    /// Defers hidden **`ContentView`** mount until after the celebration first frame paints.
    @State private var allowsCelebrationShellPrewarm = false
    @State private var pendingFriendInviteToken: String?
    @State private var didRunInitialSessionRestore = false
    @State private var showsSyncCompleteBanner = false
    @State private var didPingGarminThisSession = false
    @State private var garminSession = GarminConnectSession()
    @State private var garminImportBanner = GarminImportBannerCenter.shared
    @State private var pendingSharedFitURL: URL?
    @State private var isImportingSharedFit = false
    @State private var sharedFitImportMessage: String?
    @State private var releaseNotes: ReleaseNotesPresentationPage?
    @State private var catchUpPage: CatalogSubmissionCatchUp.Page?
    @State private var queuedCatchUp: CatalogSubmissionCatchUp.Page?
    @State private var didStartCatchUpLoad = false

    private var showsBootstrapOverlay: Bool {
        AppSessionBootstrapPresentation.showsLaunchOverlay(
            isRestoringSession: accountSession.isRestoringSession,
            isPopulatingRemoteAccountData: accountSession.isPopulatingRemoteAccountData,
            showsMainAppShell: accountSession.showsMainAppShell,
            isHomeLaunchChromeReady: accountSession.isHomeLaunchChromeReady
        )
    }

    private var showsAccountSyncOverlay: Bool {
        AppSessionBootstrapPresentation.showsAccountSyncOverlay(
            syncStatus: accountSession.syncState.status
        )
    }

    private var showsSyncBanner: Bool {
        AppSessionBootstrapPresentation.showsSyncBanner(
            syncStatus: accountSession.syncState.status
        )
    }

    private var shouldMountMainAppShellUnderlay: Bool {
        AccountSessionMainShellPresentation.shouldMountMainAppShellUnderlay(
            isRestoringSession: accountSession.isRestoringSession,
            isPopulatingRemoteAccountData: accountSession.isPopulatingRemoteAccountData,
            isSignedIn: accountSession.isSignedIn,
            showsNewAccountWelcome: accountSession.showsNewAccountWelcome,
            showsPostSignUpInterests: accountSession.showsPostSignUpInterests,
            showsPostSignUpProfileSetup: accountSession.showsPostSignUpProfileSetup,
            showsPostSignUpPermissions: accountSession.showsPostSignUpPermissions,
            showsPostSignUpImportOffer: accountSession.showsPostSignUpImportOffer,
            showsPostSignUpOnboardingImport: accountSession.showsPostSignUpOnboardingImport,
            showsSignInCelebration: accountSession.showsSignInCelebration,
            allowsCelebrationShellPrewarm: allowsCelebrationShellPrewarm
        )
    }

    private var isInNewAccountSetup: Bool {
        accountSession.showsNewAccountWelcome
            || accountSession.showsPostSignUpInterests
            || accountSession.showsPostSignUpProfileSetup
            || accountSession.showsPostSignUpPermissions
            || accountSession.showsPostSignUpImportOffer
            || accountSession.showsPostSignUpOnboardingImport
    }

    private func presentCatchUpIfNeeded() {
        guard !didStartCatchUpLoad, catchUpPage == nil else { return }
        guard accountSession.showsMainAppShell, !showsBootstrapOverlay else { return }
        guard !GoDiveUnitTestHost.isActive() else { return }
        if isInNewAccountSetup {
            CatalogSubmissionCatchUp.markCompleted()
            didStartCatchUpLoad = true
            return
        }
        if CatalogSubmissionCatchUp.isCompleted() {
            didStartCatchUpLoad = true
            return
        }
        didStartCatchUpLoad = true
        let container = modelContext.container
        let ownerProfileID = accountSession.currentProfile?.id
        Task { @MainActor in
            let items = await CatalogSubmissionCatchUp.load(
                container: container,
                ownerProfileID: ownerProfileID
            )
            guard CatalogSubmissionCatchUp.shouldPresent(
                isCompleted: false,
                isNewAccountSetup: false,
                itemCount: items.count
            ) else {
                CatalogSubmissionCatchUp.markCompleted()
                return
            }
            let page = CatalogSubmissionCatchUp.Page(items: items)
            if releaseNotes == nil {
                catchUpPage = page
            } else {
                queuedCatchUp = page
            }
        }
    }

    private func presentReleaseNotesIfNeeded() {
        guard releaseNotes == nil else { return }
        guard accountSession.showsMainAppShell, !showsBootstrapOverlay else { return }
        guard !GoDiveUnitTestHost.isActive() else { return }
        releaseNotes = ReleaseNotesPresentation.pendingNotes(
            marketingVersion: SettingsPresentation.VersionFooter.marketingVersion(),
            lastSeenVersion: UserDefaults.standard.string(forKey: ReleaseNotesPresentation.lastSeenKey),
            isNewAccountSetup: isInNewAccountSetup
        )
    }

    #if DEBUG
    private var effectivelySignedIn: Bool {
        GoDiveUITestConfiguration.shouldOpenExploreMap || accountSession.isSignedIn
    }
    #else
    private var effectivelySignedIn: Bool { accountSession.isSignedIn }
    #endif

    var body: some View {
        ZStack {
            Group {
                if effectivelySignedIn {
                    signedInShell
                } else if !accountSession.isRestoringSession {
                    if AppLoggedOutOnboardingPresentation.shouldPresentOnboarding() {
                        LoggedOutOnboardingView()
                    } else {
                        SignInView()
                    }
                } else {
                    Color.clear
                }
            }

            if showsBootstrapOverlay {
                AppLaunchOverlay()
                    .allowsHitTesting(
                        AppSessionBootstrapPresentation.launchOverlayAllowsHitTesting(
                            showsMainAppShell: accountSession.showsMainAppShell,
                            isHomeLaunchChromeReady: accountSession.isHomeLaunchChromeReady
                        )
                    )
                    .transition(.opacity)
            }

            if showsAccountSyncOverlay {
                AccountSyncLoadingOverlay(
                    progressMessage: accountSession.syncState.currentProgressMessage,
                    onRetry: accountSession.syncState.hasFailed ? {
                        retrySyncAfterFailure()
                    } : nil,
                    onContinue: accountSession.syncState.hasFailed ? {
                        accountSession.syncState.releaseAllGates()
                    } : nil,
                    failureReason: accountSession.syncState.failureReason
                )
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showsBootstrapOverlay)
        .animation(.easeInOut(duration: 0.2), value: showsAccountSyncOverlay)
        .onChange(of: showsBootstrapOverlay) { wasShowing, isShowing in
            if wasShowing, !isShowing {
                AppLaunchTimelineLog.splashOverlayHidden(
                    isRestoringSession: accountSession.isRestoringSession,
                    isPopulatingRemoteAccountData: accountSession.isPopulatingRemoteAccountData,
                    showsMainAppShell: accountSession.showsMainAppShell,
                    isHomeLaunchChromeReady: accountSession.isHomeLaunchChromeReady
                )
            }
        }
        .animation(.easeInOut(duration: 0.2), value: accountSession.showsNewAccountWelcome)
        .animation(.easeInOut(duration: 0.35), value: accountSession.showsPostSignUpInterests)
        .animation(.easeInOut(duration: 0.35), value: accountSession.showsPostSignUpProfileSetup)
        .animation(.easeInOut(duration: 0.35), value: accountSession.showsPostSignUpPermissions)
        .animation(.easeInOut(duration: 0.35), value: accountSession.showsPostSignUpImportOffer)
        .animation(.easeInOut(duration: 0.35), value: accountSession.showsPostSignUpOnboardingImport)
        .animation(nil, value: accountSession.showsSignInCelebration)
        .animation(.easeInOut(duration: 0.25), value: allowsCelebrationShellPrewarm)
        .task(id: isSessionRestoreAllowed) {
            guard isSessionRestoreAllowed else { return }
            guard !didRunInitialSessionRestore else { return }
            didRunInitialSessionRestore = true
            await accountSession.restoreSession(modelContext: modelContext)
            #if DEBUG
            await GoDiveEmulatorTestSignIn.runLaunchSignInIfNeeded(modelContext: modelContext)
            #endif
            presentPendingFriendInviteIfNeeded()
            startSharedFitImportIfReady()
        }
        .onOpenURL { url in
            if SharedFitFileImport.isIncomingFitFile(url) {
                pendingSharedFitURL = url
                startSharedFitImportIfReady()
                return
            }
            guard !GarminOAuthReturnRouter.shared.receive(url) else { return }
            GoDiveFriendInviteDeepLinkStore.shared.handleIncomingURL(url)
            presentPendingFriendInviteIfNeeded()
        }
        .alert("Import", isPresented: sharedFitImportAlertPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(sharedFitImportMessage ?? SharedFitFileImport.neitherMessage)
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            guard let url = activity.webpageURL else { return }
            guard !GarminOAuthReturnRouter.shared.receive(url) else { return }
            GoDiveFriendInviteDeepLinkStore.shared.handleIncomingURL(url)
            presentPendingFriendInviteIfNeeded()
        }
        .onChange(of: accountSession.showsMainAppShell) { _, showsShell in
            if showsShell {
                AppLaunchTimelineLog.splashMainShellVisible()
                presentPendingFriendInviteIfNeeded()
                checkGarminForNewActivities()
                presentReleaseNotesIfNeeded()
                presentCatchUpIfNeeded()
                startSharedFitImportIfReady()
            } else {
                garminImportBanner.resetSession()
            }
        }
        .onChange(of: isInNewAccountSetup) { _, isSetup in
            if isSetup {
                ReleaseNotesPresentation.markSeen(
                    marketingVersion: SettingsPresentation.VersionFooter.marketingVersion()
                )
                CatalogSubmissionCatchUp.markCompleted()
            }
        }
        .onChange(of: showsBootstrapOverlay) { _, isShowing in
            if !isShowing {
                presentReleaseNotesIfNeeded()
                presentCatchUpIfNeeded()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, accountSession.showsMainAppShell else { return }
            importStagedGarminFiles()
        }
        .sheet(item: Binding(
            get: { pendingFriendInviteToken.map(FriendInviteTokenBox.init) },
            set: { pendingFriendInviteToken = $0?.token }
        )) { box in
            FriendInviteRedeemSheet(token: box.token) {
                pendingFriendInviteToken = nil
                GoDiveFriendInviteDeepLinkStore.shared.clear()
            }
            .appSheetPresentationChrome()
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $releaseNotes, onDismiss: {
            ReleaseNotesPresentation.markSeen(
                marketingVersion: SettingsPresentation.VersionFooter.marketingVersion()
            )
            if let queuedCatchUp {
                self.queuedCatchUp = nil
                Task { @MainActor in
                    catchUpPage = queuedCatchUp
                }
            }
        }) { notes in
            ReleaseNotesSheet(page: notes) {
                releaseNotes = nil
            }
        }
        .fullScreenCover(item: $catchUpPage, onDismiss: {
            CatalogSubmissionCatchUp.markCompleted()
        }) { page in
            CatalogSubmissionCatchUpSheet(page: page) {
                catchUpPage = nil
            }
        }
        .onChange(of: accountSession.showsSignInCelebration) { _, showsCelebration in
            if showsCelebration {
                SignInCelebrationTransitionDiagnostics.mark("AppSessionRoot_showsSignInCelebration_true")
                #if canImport(GoogleMaps)
                GoogleMapsWarmup.warmUpIfNeeded(includeHiddenMapView: false)
                #endif
                scheduleCelebrationShellPrewarm()
            } else {
                allowsCelebrationShellPrewarm = false
                SignInCelebrationTransitionDiagnostics.mark("AppSessionRoot_showsSignInCelebration_false")
            }
        }
    }

    @ViewBuilder
    private var signedInShell: some View {
        ZStack {
            if shouldMountMainAppShellUnderlay {
                ContentView()
                    .environment(
                        \.isCelebrationShellPrewarmActive,
                        accountSession.showsSignInCelebration
                    )
                    .opacity(accountSession.showsSignInCelebration ? 0 : 1)
                    .animation(nil, value: accountSession.showsSignInCelebration)
                    .allowsHitTesting(!accountSession.showsSignInCelebration)
                    .accessibilityHidden(accountSession.showsSignInCelebration)
                    .onAppear {
                        SignInCelebrationTransitionDiagnostics.mark("ContentView_onAppear")
                    }
                    .overlay(alignment: .top) {
                        VStack(spacing: AppTheme.Spacing.sm) {
                            if showsSyncBanner || showsSyncCompleteBanner {
                                AccountSyncBanner(
                                    message: showsSyncCompleteBanner
                                        ? AccountSyncLoadingPresentation.syncCompleteBannerMessage
                                        : AccountSyncLoadingPresentation.stillSyncingBannerMessage,
                                    isComplete: showsSyncCompleteBanner,
                                    onDismiss: {
                                        showsSyncCompleteBanner = false
                                    }
                                )
                            }
                            if let phase = garminImportBanner.phase {
                                GarminImportBanner(phase: phase) {
                                    openGarminImportedActivity()
                                } onDismiss: {
                                    garminImportBanner.dismiss()
                                }
                            }
                        }
                        .padding(.top, 60)
                        .animation(.easeOut(duration: 0.2), value: garminImportBanner.phase)
                    }
                    .onChange(of: accountSession.syncState.status) { oldStatus, newStatus in
                        if case .timedOut = oldStatus, case .ready = newStatus {
                            withAnimation {
                                showsSyncCompleteBanner = true
                            }
                        }
                    }
            }

            postSignUpOverlay
        }
    }

    @ViewBuilder
    private var postSignUpOverlay: some View {
        if accountSession.showsPostSignUpInterests {
            PostSignUpInterestsView { selection in
                try? accountSession.completePostSignUpInterests(
                    selection: selection,
                    modelContext: modelContext
                )
            }
            .transition(.opacity)
        } else if accountSession.showsPostSignUpProfileSetup {
            PostSignUpProfileSetupView(
                onComplete: {
                    accountSession.completePostSignUpProfileSetup()
                }
            )
            .transition(.opacity)
        } else if accountSession.showsPostSignUpPermissions {
            PostSignUpPermissionsView {
                accountSession.completePostSignUpPermissions()
            }
            .transition(.opacity)
        } else if accountSession.showsPostSignUpImportOffer {
            PostSignUpImportOfferView(
                onImport: {
                    accountSession.completePostSignUpImportOffer(choseImport: true)
                },
                onSkip: {
                    accountSession.completePostSignUpImportOffer(choseImport: false)
                }
            )
            .transition(.opacity)
        } else if accountSession.showsPostSignUpOnboardingImport {
            PostSignUpOnboardingImportView(
                onComplete: { followsBulkImport in
                    accountSession.completePostSignUpOnboardingImport(followsBulkImport: followsBulkImport)
                }
            )
            .transition(.opacity)
        } else if accountSession.showsSignInCelebration {
            SignInCelebrationView {
                accountSession.completeSignInCelebration()
            }
            .transition(.opacity)
        } else if accountSession.showsNewAccountWelcome {
            NewAccountWelcomeView(
                displayName: accountSession.currentProfile?.displayName,
                onContinue: {
                    accountSession.completeNewAccountWelcome()
                }
            )
        }
    }

    private func scheduleCelebrationShellPrewarm() {
        allowsCelebrationShellPrewarm = false
        let delayNanoseconds = accountSession.celebrationFollowsBulkImport
            ? CelebrationShellPrewarmPresentation.postBulkImportDelayNanoseconds
            : CelebrationShellPrewarmPresentation.defaultDelayNanoseconds
        let delayMs = Double(delayNanoseconds) / 1_000_000
        SignInCelebrationTransitionDiagnostics.mark(
            "celebration_shell_prewarm_scheduled delayMs=\(Int(delayMs)) bulkImport=\(accountSession.celebrationFollowsBulkImport)"
        )

        Task { @MainActor in
            let signpostID = SignInCelebrationTransitionDiagnostics.begin(.celebrationShellPrewarm)
            await Task.yield()
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard accountSession.showsSignInCelebration else {
                SignInCelebrationTransitionDiagnostics.end(.celebrationShellPrewarm, signpostID: signpostID)
                return
            }
            allowsCelebrationShellPrewarm = true
            SignInCelebrationTransitionDiagnostics.mark("celebration_shell_prewarm_enabled")
            SignInCelebrationTransitionDiagnostics.end(.celebrationShellPrewarm, signpostID: signpostID)
        }
    }

    private func openGarminImportedActivity() {
        guard let route = garminImportBanner.openFront() else { return }
        NotificationCenter.default.post(
            name: GarminImportBannerPresentation.openNotification,
            object: nil,
            userInfo: [GarminImportBannerPresentation.routeUserInfoKey: route]
        )
    }

    private func checkGarminForNewActivities() {
        guard !didPingGarminThisSession else { return }
        guard !GoDiveUITestConfiguration.isActive else { return }
        guard UserDefaults.standard.bool(forKey: AppUserSettings.garminConnectedKey) else { return }
        didPingGarminThisSession = true
        let context = modelContext
        Task {
            await garminSession.pingNewActivities()
            await GarminInboxImportSync.importStagedFiles(modelContext: context)
        }
    }

    private func importStagedGarminFiles() {
        let context = modelContext
        Task { await GarminInboxImportSync.importStagedFiles(modelContext: context) }
    }

    private var sharedFitImportAlertPresented: Binding<Bool> {
        Binding(
            get: { sharedFitImportMessage != nil },
            set: { isPresented in
                if !isPresented { sharedFitImportMessage = nil }
            }
        )
    }

    /// Imports a `.fit` file opened from another app once a profile is available.
    private func startSharedFitImportIfReady() {
        guard !isImportingSharedFit, let url = pendingSharedFitURL else { return }
        guard accountSession.currentProfile != nil else {
            if !accountSession.isRestoringSession, !accountSession.isSignedIn, sharedFitImportMessage == nil {
                sharedFitImportMessage = SharedFitFileImport.signInMessage
            }
            return
        }
        pendingSharedFitURL = nil
        isImportingSharedFit = true
        let context = modelContext
        let attachMedia = UserDefaults.standard.bool(forKey: AppUserSettings.autoUploadMediaToActivitiesKey)
        Task {
            let result = await SharedFitFileImport.importFile(
                at: url,
                modelContext: context,
                attachMedia: attachMedia
            )
            isImportingSharedFit = false
            if let inserted = result.inserted {
                garminImportBanner.noteImportFinished(inserted: [inserted])
            } else if !result.userMessage.isEmpty {
                sharedFitImportMessage = result.userMessage
            }
            startSharedFitImportIfReady()
        }
    }

    private func presentPendingFriendInviteIfNeeded() {
        guard accountSession.isSignedIn,
              accountSession.showsMainAppShell,
              pendingFriendInviteToken == nil
        else { return }
        if let token = GoDiveFriendInviteDeepLinkStore.shared.consumePendingToken() {
            pendingFriendInviteToken = token
        }
    }

    private func retrySyncAfterFailure() {
        guard let appleID = accountSession.currentProfile?.appleUserIdentifier else { return }
        Task {
            await accountSession.retrySyncAfterFailure(
                appleUserIdentifier: appleID,
                modelContext: modelContext
            )
        }
    }
}

private struct FriendInviteTokenBox: Identifiable {
    var id: String { token }
    let token: String
}

#Preview {
    AppSessionRootView()
        .environment(AccountSession.shared)
        .modelContainer(try! AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true))
}
