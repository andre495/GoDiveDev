import SwiftUI
import SwiftData
import PhotosUI

struct ViewSingleSnorkelActivity: View {
    private struct DerivedSnorkelData {
        var sortedProfileSnapshots: [SnorkelDerivedProfilePointSnapshot] = []
        var heartRateSamples: [SnorkelHeartRateProfileSample] = []
        var trackCoordinates: [DiveCoordinate] = []
        var sortedMediaItems: [SnorkelMediaPhoto] = []
        var mediaPhotosByID: [UUID: SnorkelMediaPhoto] = [:]
        var heartRateStats = SnorkelHeartRatePanelSummary.ProfileHeartRateStats(
            sampleCount: 0,
            minBPM: nil,
            maxBPM: nil
        )
    }

    @Bindable var activity: SnorkelActivity
    var initialMediaFocusID: UUID? = nil
    /// Comment push deep link — present the comments sheet once after Map social mounts.
    var opensCommentsOnAppear: Bool = false

    init(
        activity: SnorkelActivity,
        initialMediaFocusID: UUID? = nil,
        opensCommentsOnAppear: Bool = false
    ) {
        self._activity = Bindable(wrappedValue: activity)
        self.initialMediaFocusID = initialMediaFocusID
        self.opensCommentsOnAppear = opensCommentsOnAppear
        _pendingInitialMediaFocusID = State(initialValue: initialMediaFocusID)
        if initialMediaFocusID != nil {
            _selectedActivityTab = State(initialValue: .camera)
            _overviewSheetDetent = State(initialValue: .large)
            _selectedMediaPhotoID = State(initialValue: initialMediaFocusID)
            _isOverviewPanelPresented = State(initialValue: true)
        }
    }

    @State private var didConsumeOpenCommentsOnAppear = false
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diveDisplayUnitSystem) private var diveDisplayUnitSystem
    @Environment(\.openCatalogDiveSiteDetail) private var openCatalogDiveSiteDetail
    @Environment(AccountSession.self) private var accountSession

    @State private var selectedActivityTab: SnorkelActivityTab = .map
    @State private var overviewSheetDetent = DiveActivityOverviewDetent.defaultSelection
    @State private var overviewPanelLiveHeightFraction = DiveActivityOverviewDetent.defaultSelection.heightFraction
    @State private var isOverviewPanelPresented = true
    @State private var selectedMediaPhotoID: UUID?
    @State private var pendingInitialMediaFocusID: UUID?
    @State private var didApplyInitialMediaFocus = false
    @State private var derivedSnorkelData = DerivedSnorkelData()
    @State private var catalogSitesForMapResolution: [DiveSite] = []
    @State private var overviewPanelScrollOffsetY: CGFloat = 0
    @State private var marineLifeCatalog: [MarineLife] = []
    @State private var snorkelMediaPickerItems: [PhotosPickerItem] = []
    @State private var showsActivityCamera = false
    @State private var showsCameraUnavailableAlert = false
    @State private var mediaImportOverlay: DiveMediaImportOverlayState = .hidden
    @State private var mediaPresentationEpoch = 0
    @State private var marineLifeTagMediaID: UUID?
    @State private var buddyTagMediaID: UUID?
    @State private var fishialIdentifyMediaID: UUID?
    @State private var showsFriendShareSettings = false
    /// Landscape Media: tab picker and trailing menu follow play/pause chrome. Back stays.
    @State private var showsLandscapeMediaNavigationMenu = true
    @State private var showsActivitySiteEditSheet = false
    @State private var showsMapStatsEditSheet = false
    @State private var showsMapNotesEditSheet = false
    @State private var showsMapBuddiesEditSheet = false
    @State private var showsMapMarineLifeTagSheet = false
    @State private var showsTagsEditSheet = false
    /// Local-first publish checkpoint banner — pending + friends + global share (detent gated in overlay).
    @State private var showsPublishCheckpointBanner = false
    @State private var publishCheckpointBannerExitDirection =
        ActivityPublishCheckpointBannerPresentation.ExitDirection.down
    @State private var hasFriendsInNetwork = false

    var body: some View {
        AppHeaderlessPage {
            ZStack(alignment: .top) {
                snorkelOverviewHeroLayer
                activityTopChrome
                    .zIndex(1_000)
                mediaImportOverlayIfNeeded
            }
            .onPreferenceChange(LandscapeMediaNavigationMenuVisibilityKey.self) { isVisible in
                showsLandscapeMediaNavigationMenu = isVisible
            }
        }
        .diveActivityLandscapeOrientation()
        .hidesBottomTabBarWhenPushed()
        .onAppear(perform: handleSnorkelActivityAppear)
        .task(id: activity.id) {
            await presentActivitySettingsIfPending()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: GoDiveSharedMediaUploadFailureNotificationPresentation.openActivitySettingsNotification
            )
        ) { note in
            guard (note.object as? UUID) == activity.id else { return }
            Task { await presentActivitySettingsIfPending() }
        }
        .onDisappear {
            persistSnorkelOverviewUIState()
        }
        .onChange(of: showsFriendShareSettings) { _, isPresented in
            // Visiting Activity Settings permanently dismisses the publish-checkpoint banner.
            if isPresented {
                dismissPublishCheckpointBannerIfNeeded()
            } else {
                refreshPublishCheckpointBannerVisibility()
            }
        }
        .task(id: activity.id) {
            await refreshHasFriendsInNetwork()
        }
        .onChange(of: initialMediaFocusID) { _, _ in
            didApplyInitialMediaFocus = false
            applyInitialMediaFocusIfNeeded()
        }
        .onChange(of: overviewPanelScrollOffsetY) { _, offset in
            guard offset > 4 else { return }
            persistSnorkelOverviewUIState()
        }
        .onChange(of: selectedActivityTab) { _, _ in
            overviewPanelScrollOffsetY = 0
        }
        .task(id: derivedDataRefreshToken) {
            await refreshDerivedSnorkelDataAsync()
        }
        .task(id: catalogSiteMapLookupToken) {
            await loadCatalogSitesForMapResolutionIfNeeded()
        }
        .task(id: selectedActivityTab) {
            guard selectedActivityTab == .camera else { return }
            await loadMarineLifeCatalogIfNeeded()
        }
        .sheet(isPresented: marineLifeTagSheetPresented) {
            if let media = marineLifeTagTargetMedia {
                SnorkelMarineLifeTagPickerSheet(
                    media: media,
                    snorkel: activity,
                    onTagged: {}
                )
            }
        }
        .sheet(isPresented: buddyTagSheetPresented) {
            if let media = buddyTagTargetMedia {
                SnorkelMediaBuddyTagPickerSheet(
                    media: media,
                    snorkel: activity,
                    onTagged: {}
                )
            }
        }
        .sheet(isPresented: fishialIdentifySheetPresented) {
            if let media = fishialIdentifyTargetMedia {
                SnorkelMediaFishialIdentifySheet(
                    media: media,
                    snorkel: activity,
                    catalogSites: catalogSitesForMapResolution
                )
            }
        }
        .sheet(isPresented: $showsFriendShareSettings) {
            SnorkelActivityFriendShareSettingsView(
                activity: activity,
                onDeleted: { dismiss() }
            )
        }
        .sheet(isPresented: $showsActivitySiteEditSheet) {
            ActivitySiteEditSheet(
                initialSiteName: siteHeaderTitle,
                initialSiteID: activity.diveSiteID
            ) { change in
                applyActivitySiteEdit(change)
            }
        }
        .sheet(isPresented: $showsMapStatsEditSheet) {
            SnorkelActivityMapStatsEditSheet(
                activity: activity,
                displayUnits: diveDisplayUnitSystem
            )
        }
        .sheet(isPresented: $showsMapNotesEditSheet) {
            SnorkelActivityNotesEditSheet(activity: activity)
        }
        .sheet(isPresented: $showsMapBuddiesEditSheet) {
            SnorkelActivityBuddiesEditSheet(activity: activity)
        }
        .sheet(isPresented: $showsMapMarineLifeTagSheet) {
            SnorkelActivityMarineLifeTagPickerSheet(snorkel: activity, onTagged: {})
        }
        .sheet(isPresented: $showsTagsEditSheet) {
            if let ownerProfileID = accountSession.currentProfile?.id {
                SnorkelActivityTagsEditSheet(
                    activity: activity,
                    ownerProfileID: ownerProfileID
                )
            }
        }
        .onChange(of: snorkelMediaPickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importSnorkelMediaPickerItems(items) }
        }
        .activitySystemCameraCapture(
            isPresented: $showsActivityCamera,
            isUnavailableAlertPresented: $showsCameraUnavailableAlert,
            onCapture: { capture in
                Task { await importCapturedCameraMedia(capture) }
            },
            onFailure: {
                mediaImportOverlay = .failed(ActivityMediaAddMenuPresentation.cameraSaveFailureMessage)
            }
        )
    }

    @ViewBuilder
    private var mediaImportOverlayIfNeeded: some View {
        if mediaImportOverlay != .hidden {
            DiveMediaImportProgressOverlay(state: mediaImportOverlay) {
                mediaImportOverlay = .hidden
            }
        }
    }

    private var catalogSiteMapLookupToken: String {
        "\(activity.id.uuidString)-\(activity.diveSiteID?.uuidString ?? "none")"
    }

    private var derivedDataRefreshToken: String {
        "\(activity.id.uuidString)-\(activity.mediaPhotos.count)-\(activity.marineLifeSightings.count)-\(activity.mediaBuddyTags.count)-\(activity.buddies.count)-\(activity.activityTags.count)"
    }

    private var activityTopChrome: some View {
        GlassEffectContainer {
            ZStack {
                HStack {
                    SecondaryDestinationBackButton()
                    Spacer(minLength: 0)
                    activityFriendShareEditButton
                        .landscapeMediaNavigationMenuChrome(isVisible: showsLandscapeMediaNavigationMenu)
                }
                SnorkelActivityIconTabBar(
                    selection: $selectedActivityTab,
                    onSelect: selectSnorkelActivityTab
                )
                .landscapeMediaNavigationMenuChrome(isVisible: showsLandscapeMediaNavigationMenu)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, AppTheme.Spacing.md)
        .padding(.top, AppTheme.Spacing.sm)
        .animation(nil, value: overviewSheetDetent)
        .animation(.easeInOut(duration: 0.18), value: showsLandscapeMediaNavigationMenu)
    }

    private var activityFriendShareEditButton: some View {
        Button {
            showsFriendShareSettings = true
        } label: {
            Image(systemName: "ellipsis")
                .appToolbarIconButtonLabel()
        }
        .appStandaloneIconButtonStyle()
        .appHeaderChromeIconForeground()
        .accessibilityLabel(ActivityFriendSharePresentation.editButtonAccessibilityLabel)
        .accessibilityIdentifier("ViewSingleSnorkelActivity.FriendShareEdit")
    }

    private func selectSnorkelActivityTab(_ tab: SnorkelActivityTab) {
        if tab == .camera, tab == selectedActivityTab {
            syncSnorkelOverviewSheetPresentation(for: tab)
            bumpMediaPresentationEpoch()
            return
        }
        guard tab != selectedActivityTab else { return }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let detent = DiveActivityOverviewTabSelection.overviewDetent(whenSelectingSnorkel: tab) {
                overviewSheetDetent = detent
                isOverviewPanelPresented = true
            } else {
                isOverviewPanelPresented = false
            }
            selectedActivityTab = tab
            if tab == .camera {
                bumpMediaPresentationEpoch()
            }
        }
    }

    private func syncSnorkelOverviewSheetPresentation(for tab: SnorkelActivityTab) {
        if !isOverviewPanelPresented {
            isOverviewPanelPresented = true
        }
        if let detent = DiveActivityOverviewTabSelection.overviewDetent(whenSelectingSnorkel: tab) {
            overviewSheetDetent = detent
        }
    }

    private func bumpMediaPresentationEpoch() {
        mediaPresentationEpoch &+= 1
    }

    private var snorkelOverviewHeroLayer: some View {
        GeometryReader { geometry in
            let layoutHeight = max(geometry.size.height, 1)
            let bottomSafeInset = geometry.safeAreaInsets.bottom
            let overviewLayoutContext = DiveActivityOverviewSheetLayoutContext(
                layoutHeight: layoutHeight,
                screenWidth: geometry.size.width,
                topSafeInset: geometry.safeAreaInsets.top,
                bottomSafeInset: bottomSafeInset
            )
            let bottomObstruction = DiveActivityOverviewDetent.bottomObstructionHeight(
                layoutHeight: layoutHeight,
                detent: overviewSheetDetent,
                bottomSafeInset: bottomSafeInset,
                screenWidth: overviewLayoutContext.screenWidth,
                topSafeInset: overviewLayoutContext.topSafeInset
            )
            let topObstruction = DiveActivityOverviewPanelMetrics.mapTopObstructionHeight(
                topSafeInset: geometry.safeAreaInsets.top,
                chromeRowHeight: DiveActivityTabIcon.menuRowHeight,
                chromeTopPadding: AppTheme.Spacing.sm
            )
            let isLandscape = DiveActivityOverviewLandscapePresentation.isLandscapeLayout(
                layoutSize: geometry.size
            )
            let hidesOverviewPanelInLandscape = DiveActivityOverviewLandscapePresentation.hidesOverviewPanel(
                isLandscape: isLandscape
            )
            let isMapInteractive = selectedActivityTab == .map
                && DiveActivityOverviewLandscapePresentation.allowsMapInteraction(
                    isLandscape: isLandscape,
                    detentAllowsInteraction: overviewSheetDetent.allowsMapInteraction
                )
            let mapBottomMargin = DiveActivityOverviewLandscapePresentation.mapBottomContentMargin(
                layoutContext: overviewLayoutContext,
                detent: overviewSheetDetent,
                liveHeightFraction: selectedActivityTab == .map ? overviewPanelLiveHeightFraction : nil,
                isLandscape: isLandscape
            )
            let heartRateBottomMargin = DiveActivityOverviewLandscapePresentation.mapBottomContentMargin(
                layoutContext: overviewLayoutContext,
                detent: overviewSheetDetent,
                liveHeightFraction: selectedActivityTab == .heartRate ? overviewPanelLiveHeightFraction : nil,
                isLandscape: isLandscape
            )
            let mediaUsesFullBleedHero = DiveActivityOverviewLandscapePresentation.mediaUsesFullBleedHero(
                isLandscape: isLandscape,
                detentUsesFullBleed: DiveActivityMediaPresentation.usesFullBleedMediaHero(
                    for: overviewSheetDetent
                )
            )
            let marineLifeTagTopPadding = DiveActivityOverviewPanelMetrics.marineLifeTagButtonTopPadding(
                topSafeInset: geometry.safeAreaInsets.top,
                chromeRowHeight: DiveActivityTabIcon.menuRowHeight,
                chromeTopPadding: AppTheme.Spacing.sm
            )

            ZStack(alignment: .bottom) {
                Group {
                    switch selectedActivityTab {
                    case .map:
                        SnorkelSwimTrackMapView(
                            trackCoordinates: derivedSnorkelData.trackCoordinates,
                            bottomContentMargin: mapBottomMargin,
                            topObstructionHeight: topObstruction,
                            layoutHeight: layoutHeight,
                            cameraLayoutDetent: overviewSheetDetent.mapCameraDetent,
                            isUserInteractionEnabled: isMapInteractive
                        )
                        .allowsHitTesting(isMapInteractive)
                        .id(
                            SnorkelSwimTrackMapPresentation.mapViewIdentity(
                                activityID: activity.id,
                                coordinateCount: derivedSnorkelData.trackCoordinates.count
                            )
                        )
                        .ignoresSafeArea()
                    case .heartRate:
                        SnorkelHeartRateOverviewHeroView(
                            samples: derivedSnorkelData.heartRateSamples,
                            sessionMaxBPMHint: activity.maxHeartRateBPM,
                            layoutSize: geometry.size,
                            layoutHeight: layoutHeight,
                            bottomContentMargin: heartRateBottomMargin,
                            topObstructionHeight: topObstruction,
                            sheetDetent: overviewSheetDetent
                        )
                        .ignoresSafeArea()
                    case .camera:
                        SnorkelActivityMediaBackgroundView(
                            mediaItems: derivedSnorkelData.sortedMediaItems,
                            selectedMediaID: $selectedMediaPhotoID,
                            timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds,
                            sheetDetent: overviewSheetDetent,
                            sheetHeightFraction: overviewPanelLiveHeightFraction,
                            layoutHeight: layoutHeight,
                            screenWidth: geometry.size.width,
                            topSafeAreaInset: geometry.safeAreaInsets.top,
                            topObstructionHeight: topObstruction,
                            bottomSafeInset: bottomSafeInset,
                            isLandscape: isLandscape,
                            isMediaTabSelected: selectedActivityTab == .camera,
                            presentationEpoch: mediaPresentationEpoch,
                            deepLinkMediaID: pendingInitialMediaFocusID ?? initialMediaFocusID,
                            onTagMarineLife: { tagMarineLifeFromMedia($0) },
                            marineLifeSightings: activity.marineLifeSightings,
                            marineLifeTagTopPadding: marineLifeTagTopPadding,
                            bottomContentMargin: mediaUsesFullBleedHero ? 0 : bottomObstruction,
                            captureOverlayBottomInset: isLandscape
                                ? 0
                                : DiveActivityMediaPresentation.captureOverlayBottomInset(
                                    layoutHeight: layoutHeight,
                                    detent: overviewSheetDetent,
                                    bottomSafeInset: bottomSafeInset
                                ),
                            mediaPickerItems: $snorkelMediaPickerItems,
                            isImportInProgress: mediaImportOverlay.isBlocking,
                            onOpenCamera: beginCameraCapture,
                            onAutoScanMedia: { Task { await rescanLibraryMediaForActivity() } },
                            hasTaggedBuddiesOnSelectedMedia: !selectedMediaTaggedBuddies.isEmpty,
                            hasTaggedMarineLifeOnSelectedMedia: !selectedMediaTaggedSpecies.isEmpty,
                            isSelectedMediaFeatured: {
                                guard let selectedMediaPhotoID else { return false }
                                return SnorkelActivityMediaPresentation.featuredPhotoID(on: activity)
                                    == selectedMediaPhotoID
                            }(),
                            onToggleFeatured: {
                                guard let media = SnorkelActivityMediaPresentation.selectedMedia(
                                    selectedID: selectedMediaPhotoID,
                                    in: derivedSnorkelData.sortedMediaItems
                                ) else { return }
                                toggleFeaturedMedia(media)
                            },
                            onToggleMarineLifeTags: derivedSnorkelData.sortedMediaItems.isEmpty
                                ? nil
                                : { tagMarineLifeFromSelectedMedia() },
                            onToggleBuddyTags: derivedSnorkelData.sortedMediaItems.isEmpty
                                ? nil
                                : { tagBuddiesFromSelectedMedia() }
                        )
                        .ignoresSafeArea()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isOverviewPanelPresented, !hidesOverviewPanelInLandscape {
                    DiveActivityOverviewEmbeddedPanel(
                        selectedDetent: $overviewSheetDetent,
                        layoutHeight: layoutHeight,
                        screenWidth: geometry.size.width,
                        topSafeInset: geometry.safeAreaInsets.top,
                        bottomSafeInset: bottomSafeInset,
                        collapsedSummary: {
                            switch selectedActivityTab {
                            case .map:
                                mapCollapsedSummary
                            case .heartRate:
                                heartRateCollapsedSummary
                            case .camera:
                                EmptyView()
                            }
                        },
                        panelContent: {
                            switch selectedActivityTab {
                            case .map:
                                mapPanelContent
                            case .heartRate:
                                heartRatePanelContent
                            case .camera:
                                photosOverviewPanelContent(layoutHeight: layoutHeight)
                            }
                        },
                        collapsedSummaryExpandsOnTap: selectedActivityTab != .camera,
                        showsPanelContentWhenMinimized: selectedActivityTab != .heartRate,
                        disablesPanelScrollWhenMinimized: selectedActivityTab != .heartRate,
                        isPanelScrollDisabled: DiveActivityMediaPresentation.disablesPanelScroll(
                            isMediaTabSelected: selectedActivityTab == .camera,
                            detent: overviewSheetDetent
                        ),
                        usesTranslucentChrome: selectedActivityTab == .camera
                            && DiveActivityMediaPresentation.usesTranslucentOverviewPanel(
                                for: overviewSheetDetent
                            ),
                        topScrollFadeHeight: DiveActivityMediaPresentation.panelTopScrollFadeHeight(
                            detent: overviewSheetDetent,
                            isMediaTabSelected: selectedActivityTab == .camera
                        ),
                        usesOpaquePanelScrollFadeBackground:
                            DiveActivityMediaPresentation.panelTopScrollUsesOpaqueFadeBackground(
                                detent: overviewSheetDetent,
                                isMediaTabSelected: selectedActivityTab == .camera
                            ),
                        liveHeightFraction: $overviewPanelLiveHeightFraction,
                        panelScrollOffsetY: $overviewPanelScrollOffsetY,
                        scrollRestorationFallbackY: snorkelScrollRestorationFallbackY,
                        panelScrollContentIdentity: selectedActivityTab,
                        onCommittedHorizontalTabSwipe: { translationWidth in
                            guard let next = DiveActivityOverviewTabPagerPresentation
                                .snorkelTabAfterHorizontalSwipe(
                                    from: selectedActivityTab,
                                    translationWidth: translationWidth
                                )
                            else { return }
                            selectSnorkelActivityTab(next)
                        }
                    )
                    .zIndex(1)
                }

                publishCheckpointBannerOverlay(
                    layoutContext: overviewLayoutContext,
                    isLandscape: isLandscape,
                    hidesOverviewPanelInLandscape: hidesOverviewPanelInLandscape
                )
            }
            .overlay(alignment: .top) {
                if DiveActivityMediaPresentation.showsHeroTopChromeScrim(
                    isMediaTabSelected: selectedActivityTab == .camera
                ) {
                    DiveOverviewMapTopScrim(topObstructionHeight: topObstruction)
                        .ignoresSafeArea(edges: .top)
                }
            }
            .animation(nil, value: overviewSheetDetent)
            .animation(nil, value: isLandscape)
        }
        .ignoresSafeArea()
    }

    private var siteHeaderTitle: String {
        SnorkelActivityOverviewPresentation.siteHeaderTitle(
            siteName: activity.resolvedSiteName,
            startTime: activity.startTime,
            timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds
        )
    }

    private var mapCollapsedSummary: some View {
        DiveActivityOverviewCollapsedSummary(
            dateText: activity.formattedStartDateOnly(),
            titleText: siteHeaderTitle,
            linkedCatalogSiteID: activity.diveSiteID,
            onOpenLinkedSite: openLinkedDiveSiteOverview,
            onEditActivityName: presentActivitySiteEditor,
            diveNumberText: "Snorkel",
            maxDepthText: formatDepth(activity.maxDepthMeters),
            swimDistanceText: formattedSwimDistance(activity.swimDistanceMeters),
            durationText: "\(activity.durationMinutes) min",
            sharedFromLine: ActivityShareInviteMapping.sharedFromLine(
                displayName: activity.sharedFromDisplayName
            )
        )
    }

    private var heartRateCollapsedSummary: some View {
        SnorkelHeartRateCollapsedSummary(
            dateText: activity.formattedStartDateOnly(),
            titleText: "Heart rate",
            avgHeartRateText: bpmChip(activity.avgHeartRateBPM),
            maxHeartRateText: bpmChip(activity.maxHeartRateBPM)
        )
    }

    @ViewBuilder
    private func publishCheckpointBannerOverlay(
        layoutContext: DiveActivityOverviewSheetLayoutContext,
        isLandscape: Bool,
        hidesOverviewPanelInLandscape: Bool
    ) -> some View {
        let shouldShow = showsPublishCheckpointBanner
            && selectedActivityTab == .map
            && isOverviewPanelPresented
            && !(isLandscape && hidesOverviewPanelInLandscape)
            && ActivityFriendSharePublishCheckpoint.isVisibleInOverviewDetent(overviewSheetDetent)
        if shouldShow {
            let panelHeight = DiveActivityOverviewDetent.sheetHeight(
                for: overviewSheetDetent,
                layoutHeight: layoutContext.layoutHeight,
                bottomSafeInset: layoutContext.bottomSafeInset,
                screenWidth: layoutContext.screenWidth,
                topSafeInset: layoutContext.topSafeInset
            )
            ActivityPublishCheckpointBanner(
                onShare: {
                    ActivityFriendSharePublishCheckpoint.publish(
                        snorkel: activity,
                        ownerProfileID: activity.ownerProfileID,
                        modelContext: modelContext
                    )
                },
                onDismiss: {
                    dismissPublishCheckpointBannerIfNeeded()
                },
                onConfirmationFinished: {
                    hidePublishCheckpointBanner(exitDirection: .up)
                }
            )
            .padding(.horizontal, AppTheme.Spacing.md)
            .padding(.bottom, panelHeight + ActivityPublishCheckpointBannerPresentation.seamGap)
            .transition(
                ActivityPublishCheckpointBannerPresentation.transition(
                    exitDirection: publishCheckpointBannerExitDirection
                )
            )
            .zIndex(2)
        }
    }

    private var mapPanelContent: some View {
        snorkelMapOverviewPanelContent
    }

    private var snorkelMapOverviewPanelContent: some View {
        SnorkelActivityMapOverviewPanelContent(
            activity: activity,
            overviewSheetDetent: $overviewSheetDetent,
            mapCoordinate: activity.resolvedMapCoordinate(catalogSites: catalogSitesForMapResolution),
            siteTitle: siteHeaderTitle,
            linkedCatalogSiteID: activity.diveSiteID,
            onOpenLinkedSite: openLinkedDiveSiteOverview,
            onEditActivityName: presentActivitySiteEditor,
            regionCountryLine: overviewMapHeaderRegionCountryLine,
            onEditStats: { showsMapStatsEditSheet = true },
            onEditNotes: { showsMapNotesEditSheet = true },
            onManageBuddies: { showsMapBuddiesEditSheet = true },
            onManageMarineLife: { showsMapMarineLifeTagSheet = true },
            onAddTags: { showsTagsEditSheet = true },
            canAddTags: accountSession.currentProfile?.id != nil,
            opensCommentsOnAppear: opensCommentsOnAppear && !didConsumeOpenCommentsOnAppear,
            onOpenCommentsOnAppearConsumed: { didConsumeOpenCommentsOnAppear = true }
        )
    }

    private var heartRatePanelContent: some View {
        SnorkelHeartRateOverviewPanelContent(
            siteTitle: siteHeaderTitle,
            linkedCatalogSiteID: activity.diveSiteID,
            onOpenLinkedSite: openLinkedDiveSiteOverview,
            onEditActivityName: presentActivitySiteEditor,
            regionCountryLine: overviewMapHeaderRegionCountryLine,
            dateDashTimeLine: DiveActivityOverviewPresentation.startDateDashTimeLine(
                startTime: activity.startTime,
                timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds
            ),
            overviewSheetDetent: $overviewSheetDetent,
            avgHeartRateBPM: activity.avgHeartRateBPM,
            maxHeartRateBPM: activity.maxHeartRateBPM,
            profileHeartRateStats: derivedSnorkelData.heartRateStats,
            totalCalories: activity.totalCalories,
            sharedFromLine: ActivityShareInviteMapping.sharedFromLine(
                displayName: activity.sharedFromDisplayName
            )
        )
    }

    private var selectedMediaTaggedSpecies: [MarineLife] {
        guard let media = SnorkelActivityMediaPresentation.selectedMedia(
            selectedID: selectedMediaPhotoID,
            in: derivedSnorkelData.sortedMediaItems
        ) else { return [] }
        return MarineLifeMediaTagPresentation.resolvedTaggedSpecies(
            mediaPhotoID: media.id,
            sightings: activity.marineLifeSightings,
            catalog: marineLifeCatalog
        )
    }

    private var selectedMediaTaggedBuddies: [DiveBuddy] {
        guard let media = SnorkelActivityMediaPresentation.selectedMedia(
            selectedID: selectedMediaPhotoID,
            in: derivedSnorkelData.sortedMediaItems
        ) else { return [] }
        return DiveMediaBuddyTagPresentation.resolvedTaggedBuddies(
            mediaPhotoID: media.id,
            tags: activity.mediaBuddyTags
        )
    }

    private func photosOverviewPanelContent(layoutHeight: CGFloat) -> some View {
        let hasMedia = !derivedSnorkelData.sortedMediaItems.isEmpty
        let showsMarineLifeTagInSheet = DiveActivityMediaPresentation.showsMarineLifeTagInSheet(
            for: overviewSheetDetent
        )
        let showsBuddyTagInSheet = DiveActivityMediaPresentation.showsBuddyTagInSheet(
            for: overviewSheetDetent
        )
        let canTagMarineLife = hasMedia && (
            showsMarineLifeTagInSheet
                || DiveActivityMediaPresentation.showsLargeDetentAddMarineLifeControl(
                    for: overviewSheetDetent
                )
        )
        let canTagBuddies = hasMedia && (
            showsBuddyTagInSheet
                || DiveActivityMediaPresentation.showsLargeDetentAddBuddyControl(
                    for: overviewSheetDetent
                )
        )
        let taggedSpecies = hasMedia ? selectedMediaTaggedSpecies : []
        let taggedBuddies = hasMedia ? selectedMediaTaggedBuddies : []
        let expandsMarineLifeDetail =
            DiveActivityMediaPresentation.opensMarineLifeDetailOnSheetFishTap(
                detent: overviewSheetDetent
            )
            || DiveActivityMediaPresentation.opensMarineLifeDetailOnTaggedChipTap(
                detent: overviewSheetDetent,
                taggedSpeciesCount: taggedSpecies.count
            )
        return SnorkelActivityPhotosPanelContent(
            mediaItems: derivedSnorkelData.sortedMediaItems,
            selectedMediaID: $selectedMediaPhotoID,
            timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds,
            sheetDetent: overviewSheetDetent,
            layoutHeight: layoutHeight,
            showsMediaCarousel: DiveActivityMediaPresentation.showsMediaCarouselInSheet(
                for: overviewSheetDetent
            ),
            showsMarineLifeTagInSheet: showsMarineLifeTagInSheet,
            onTagMarineLife: canTagMarineLife
                ? { tagMarineLifeFromSelectedMedia() }
                : nil,
            showsBuddyTagInSheet: showsBuddyTagInSheet,
            onTagBuddies: canTagBuddies
                ? { tagBuddiesFromSelectedMedia() }
                : nil,
            onIdentifyFish: canTagMarineLife && DiveMarineLifeTagSheetPresentation.showsFishialIdentifyAction
                ? { identifyFishFromSelectedMedia() }
                : nil,
            onExpandMarineLifeDetail: expandsMarineLifeDetail
                ? {
                    withAnimation(.diveOverviewPanelDetent) {
                        overviewSheetDetent = .large
                    }
                }
                : nil,
            onCollapsePanelToMedium: {
                withAnimation(.diveOverviewPanelDetent) {
                    overviewSheetDetent = .large
                }
            },
            featuredMediaID: SnorkelActivityMediaPresentation.featuredPhotoID(on: activity),
            onToggleFeatured: { toggleFeaturedMedia($0) },
            onUserSelectMedia: { _ in },
            taggedSpecies: taggedSpecies,
            taggedBuddies: taggedBuddies,
            ownerProfileID: activity.ownerProfileID,
            activityKind: .snorkel,
            diveNumberChip: nil,
            siteTitle: siteHeaderTitle,
            linkedCatalogSiteID: activity.diveSiteID,
            onOpenLinkedSite: openLinkedDiveSiteOverview,
            onEditActivityName: presentActivitySiteEditor,
            regionCountryLine: overviewMapHeaderRegionCountryLine,
            dateDashTimeLine: DiveActivityOverviewPresentation.startDateDashTimeLine(
                startTime: activity.startTime,
                timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds
            ),
            mediaPickerItems: $snorkelMediaPickerItems,
            isImportInProgress: mediaImportOverlay.isBlocking,
            onDeleteSelectedMedia: { deleteSelectedMedia() },
            onOpenCamera: beginCameraCapture,
            onAutoScanMedia: { Task { await rescanLibraryMediaForActivity() } }
        )
        .animation(nil, value: overviewSheetDetent)
        .accessibilityIdentifier(snorkelMediaPanelAccessibilityIdentifier)
    }

    private var snorkelMediaPanelAccessibilityIdentifier: String {
        switch overviewSheetDetent {
        case .large:
            "SnorkelOverview.MediaPanel.Large"
        case .minimized:
            "SnorkelOverview.MediaPanel.Minimized"
        }
    }

    private func deleteSelectedMedia() {
        guard let media = SnorkelActivityMediaPresentation.selectedMedia(
            selectedID: selectedMediaPhotoID,
            in: derivedSnorkelData.sortedMediaItems
        ) else { return }
        let nextID = DiveActivityMediaPresentation.selectedPhotoIDAfterRemoving(
            mediaID: media.id,
            selectedID: selectedMediaPhotoID,
            orderedIDs: derivedSnorkelData.sortedMediaItems.map(\.id)
        )
        try? SnorkelActivityMediaStorage.removeMedia(
            media,
            from: activity,
            owner: accountSession.currentProfile ?? activity.owner,
            modelContext: modelContext
        )
        selectedMediaPhotoID = nextID
    }

    private func toggleFeaturedMedia(_ media: SnorkelMediaPhoto) {
        let resolvedFeaturedID = SnorkelActivityMediaPresentation.featuredPhotoID(on: activity)
        let newValue: UUID? = resolvedFeaturedID == media.id ? nil : media.id
        try? SnorkelActivityMediaStorage.setFeaturedMedia(
            newValue,
            on: activity,
            modelContext: modelContext
        )
    }

    private func tagMarineLifeFromSelectedMedia() {
        guard let media = SnorkelActivityMediaPresentation.selectedMedia(
            selectedID: selectedMediaPhotoID,
            in: derivedSnorkelData.sortedMediaItems
        ) else { return }
        tagMarineLifeFromMedia(media)
    }

    private func tagBuddiesFromSelectedMedia() {
        guard let media = SnorkelActivityMediaPresentation.selectedMedia(
            selectedID: selectedMediaPhotoID,
            in: derivedSnorkelData.sortedMediaItems
        ) else { return }
        tagBuddiesFromMedia(media)
    }

    private func identifyFishFromSelectedMedia() {
        guard let media = SnorkelActivityMediaPresentation.selectedMedia(
            selectedID: selectedMediaPhotoID,
            in: derivedSnorkelData.sortedMediaItems
        ) else { return }
        fishialIdentifyMediaID = media.id
    }

    @MainActor
    private func importSnorkelMediaPickerItems(_ items: [PhotosPickerItem]) async {
        let total = items.count
        withAnimation(.easeInOut(duration: 0.15)) {
            mediaImportOverlay = .importing(completed: 0, total: total, stage: "Preparing…")
        }
        await Task.yield()

        let outcome = await SnorkelActivityMediaBatchImport.importPickerItems(
            items,
            into: activity,
            modelContext: modelContext
        ) { completed, total, stage in
            withAnimation(.easeInOut(duration: 0.12)) {
                mediaImportOverlay = .importing(completed: completed, total: total, stage: stage)
            }
        }

        if let failureMessage = outcome.failureMessage {
            withAnimation(.easeInOut(duration: 0.15)) {
                mediaImportOverlay = .failed(failureMessage)
            }
            snorkelMediaPickerItems = []
            return
        }

        withAnimation(.easeInOut(duration: 0.15)) {
            mediaImportOverlay = .importing(
                completed: outcome.savedCount,
                total: total,
                stage: "Complete"
            )
        }
        try? await Task.sleep(for: .milliseconds(450))

        mediaImportOverlay = .hidden
        snorkelMediaPickerItems = []
        if let lastAddedID = outcome.lastAddedMediaID {
            selectedMediaPhotoID = lastAddedID
        }
    }

    private func beginCameraCapture() {
        if ActivitySystemCameraAvailability.isAvailable {
            showsActivityCamera = true
        } else {
            showsCameraUnavailableAlert = true
        }
    }

    @MainActor
    private func importCapturedCameraMedia(_ capture: ActivityCameraCapture) async {
        let mediaID = await ActivityMediaManualAddCoordinator.runCameraAttach(
            capture: capture,
            apply: { mediaImportOverlay = $0 }
        ) { saved in
            try SnorkelActivityMediaStorage.addLibraryReference(
                localIdentifier: saved.localIdentifier,
                mediaKind: saved.mediaKind,
                capturedAt: saved.capturedAt,
                to: activity,
                modelContext: modelContext
            )
        }
        if let mediaID {
            selectedMediaPhotoID = mediaID
        }
    }

    /// Adds Photos items captured during this snorkel. Media already linked stays linked.
    @MainActor
    private func rescanLibraryMediaForActivity() async {
        guard let ownerID = activity.ownerProfileID ?? accountSession.currentProfile?.id else {
            mediaImportOverlay = .failed(ActivityMediaAddMenuPresentation.missingOwnerFailureMessage)
            return
        }
        await ActivityMediaManualAddCoordinator.runAutoScan(apply: { mediaImportOverlay = $0 }) {
            await SnorkelLibraryMediaAutoAttach.attachMatchingLibraryMedia(
                for: activity,
                ownerProfileID: ownerID,
                modelContext: modelContext,
                requiresAutoUploadSetting: false
            )
        }
    }

    private var marineLifeTagSheetPresented: Binding<Bool> {
        Binding(
            get: { marineLifeTagMediaID != nil },
            set: { isPresented in
                if !isPresented {
                    marineLifeTagMediaID = nil
                }
            }
        )
    }

    private var marineLifeTagTargetMedia: SnorkelMediaPhoto? {
        guard let marineLifeTagMediaID else { return nil }
        return derivedSnorkelData.mediaPhotosByID[marineLifeTagMediaID]
    }

    private func tagMarineLifeFromMedia(_ media: SnorkelMediaPhoto) {
        marineLifeTagMediaID = media.id
    }

    private var buddyTagSheetPresented: Binding<Bool> {
        Binding(
            get: { buddyTagMediaID != nil },
            set: { isPresented in
                if !isPresented {
                    buddyTagMediaID = nil
                }
            }
        )
    }

    private var buddyTagTargetMedia: SnorkelMediaPhoto? {
        guard let buddyTagMediaID else { return nil }
        return derivedSnorkelData.mediaPhotosByID[buddyTagMediaID]
    }

    private func tagBuddiesFromMedia(_ media: SnorkelMediaPhoto) {
        buddyTagMediaID = media.id
    }

    private var fishialIdentifySheetPresented: Binding<Bool> {
        Binding(
            get: { fishialIdentifyMediaID != nil },
            set: { isPresented in
                if !isPresented {
                    fishialIdentifyMediaID = nil
                }
            }
        )
    }

    private var fishialIdentifyTargetMedia: SnorkelMediaPhoto? {
        guard let fishialIdentifyMediaID else { return nil }
        return derivedSnorkelData.mediaPhotosByID[fishialIdentifyMediaID]
    }

    @MainActor
    private func loadMarineLifeCatalogIfNeeded() async {
        guard marineLifeCatalog.isEmpty else { return }
        marineLifeCatalog = await MarineLifeCatalogLoader.loadSortedCatalog(modelContext: modelContext)
    }

    private var overviewMapHeaderRegionCountryLine: String? {
        DiveActivityOverviewPresentation.mapHeaderRegionCountryLine(
            diveSite: activity.resolvedLinkedSite,
            locationName: activity.locationName
        )
    }

    private func openLinkedDiveSiteOverview() {
        guard let siteID = activity.diveSiteID else { return }
        openCatalogDiveSiteDetail?(siteID)
    }

    private func presentActivitySiteEditor() {
        showsActivitySiteEditSheet = true
    }

    private func applyActivitySiteEdit(_ change: ActivitySiteEditChange) {
        guard change != .unchanged else { return }
        do {
            try ActivitySiteEdit.apply(change, to: activity, modelContext: modelContext)
        } catch {
            return
        }
        let persisted = activity
        let context = modelContext
        Task { @MainActor in
            await OntologySiteReportContributionSync.syncAfterSnorkelPersisted(
                snorkel: persisted,
                modelContext: context
            )
        }
    }

    private func formatDepth(_ meters: Double?) -> String {
        guard let meters, meters > 0 else { return "—" }
        return DiveQuantityFormatting.depth(meters: meters, system: diveDisplayUnitSystem)
    }

    private func formattedSwimDistance(_ meters: Double?) -> String? {
        guard let meters, meters > 0 else { return nil }
        return DiveQuantityFormatting.swimDistance(meters: meters, system: diveDisplayUnitSystem)
    }

    private func bpmChip(_ value: Int?) -> String {
        guard let value, value > 0 else { return "—" }
        return "\(value) bpm"
    }

    private func applyInitialMediaFocusIfNeeded() {
        guard !didApplyInitialMediaFocus else { return }
        guard let mediaID = initialMediaFocusID ?? pendingInitialMediaFocusID else { return }
        didApplyInitialMediaFocus = true
        pendingInitialMediaFocusID = nil
        selectedActivityTab = .camera
        selectedMediaPhotoID = mediaID
        isOverviewPanelPresented = true
        overviewSheetDetent = .large
    }

    private func presentActivitySettingsIfPending() async {
        guard GoDiveActivitySettingsDeepLinkStore.shared.consume(activityID: activity.id) else { return }
        try? await Task.sleep(
            for: GoDiveSharedMediaUploadFailureNotificationPresentation.activitySettingsPresentDelay
        )
        guard !Task.isCancelled else { return }
        showsFriendShareSettings = true
    }

    private func handleSnorkelActivityAppear() {
        DiveActivityOverviewUIStateStore.noteSnorkelSessionActive(activityID: activity.id)
        if initialMediaFocusID != nil, !didApplyInitialMediaFocus {
            DiveActivityOverviewUIStateStore.removeSnorkel(activityID: activity.id)
            applyInitialMediaFocusIfNeeded()
        } else {
            _ = restoreSnorkelOverviewUIStateIfNeeded()
        }
        refreshPublishCheckpointBannerVisibility()
    }

    private func refreshPublishCheckpointBannerVisibility() {
        showsPublishCheckpointBanner = ActivityFriendSharePublishCheckpoint.isPending(
            snorkel: activity,
            hasFriends: hasFriendsInNetwork
        )
    }

    private func dismissPublishCheckpointBannerIfNeeded() {
        guard showsPublishCheckpointBanner || activity.friendSharePublishCheckpointPending else { return }
        ActivityFriendSharePublishCheckpoint.dismiss(snorkel: activity, modelContext: modelContext)
        hidePublishCheckpointBanner(exitDirection: .down)
    }

    private func hidePublishCheckpointBanner(
        exitDirection: ActivityPublishCheckpointBannerPresentation.ExitDirection
    ) {
        // Apply removal transition on the still-mounted banner, then hide on the next
        // turn so SwiftUI uses the updated exit direction (down for ×, up after Share).
        publishCheckpointBannerExitDirection = exitDirection
        let duration = exitDirection == .up
            ? ActivityPublishCheckpointBannerPresentation.shareExitAnimationDuration
            : ActivityPublishCheckpointBannerPresentation.dismissAnimationDuration
        Task { @MainActor in
            await Task.yield()
            withAnimation(.easeInOut(duration: duration)) {
                showsPublishCheckpointBanner = false
            }
        }
    }

    @MainActor
    private func refreshHasFriendsInNetwork() async {
        hasFriendsInNetwork = await GoDiveFriendGraphService.hasAnyFriends()
        refreshPublishCheckpointBannerVisibility()
    }

    @discardableResult
    private func restoreSnorkelOverviewUIStateIfNeeded() -> Bool {
        guard let snapshot = DiveActivityOverviewUIStateStore.snorkelSnapshot(for: activity.id) else {
            return false
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selectedActivityTab = snapshot.selectedActivityTab
            overviewSheetDetent = snapshot.overviewSheetDetent
            isOverviewPanelPresented = snapshot.isOverviewPanelPresented
            selectedMediaPhotoID = snapshot.selectedMediaPhotoID
            overviewPanelScrollOffsetY = snapshot.overviewPanelScrollOffsetY
        }
        if snapshot.selectedActivityTab == .camera {
            mediaPresentationEpoch &+= 1
        }
        return true
    }

    private func persistSnorkelOverviewUIState() {
        DiveActivityOverviewUIStateStore.saveSnorkel(
            SnorkelActivityOverviewUISnapshot(
                selectedActivityTab: selectedActivityTab,
                overviewSheetDetent: overviewSheetDetent,
                isOverviewPanelPresented: isOverviewPanelPresented,
                selectedMediaPhotoID: selectedMediaPhotoID,
                overviewPanelScrollOffsetY: overviewPanelScrollOffsetY
            ),
            for: activity.id
        )
    }

    private var storedSnorkelOverviewPanelScrollOffsetY: CGFloat {
        DiveActivityOverviewUIStateStore.snorkelSnapshot(for: activity.id)?.overviewPanelScrollOffsetY ?? 0
    }

    private var snorkelScrollRestorationFallbackY: CGFloat {
        guard overviewPanelScrollOffsetY < 4 else { return 0 }
        let stored = storedSnorkelOverviewPanelScrollOffsetY
        return stored > 4 ? stored : 0
    }

    @MainActor
    private func refreshDerivedSnorkelDataAsync() async {
        let activityID = activity.id
        let mediaPhotos = SnorkelActivityMediaPresentation.sortedPhotos(activity.mediaPhotos)
        try? SnorkelProfilePointStore.ensurePointsLoaded(for: activity, modelContext: modelContext)
        let points = (try? SnorkelProfilePointStore.fetchPoints(
            for: activityID,
            modelContext: modelContext
        )) ?? []
        let profileSnapshots = points.map {
            SnorkelDerivedProfilePointSnapshot(
                timestamp: $0.timestamp,
                latitude: $0.latitude,
                longitude: $0.longitude,
                heartRateBPM: $0.heartRateBPM
            )
        }

        let buildResult = await Task.detached(priority: .userInitiated) {
            SnorkelDerivedDataBuilder.build(from: profileSnapshots)
        }.value

        guard !Task.isCancelled else { return }

        derivedSnorkelData = DerivedSnorkelData(
            sortedProfileSnapshots: buildResult.sortedProfilePoints,
            heartRateSamples: buildResult.heartRateSamples,
            trackCoordinates: buildResult.trackCoordinates,
            sortedMediaItems: mediaPhotos,
            mediaPhotosByID: Dictionary(uniqueKeysWithValues: mediaPhotos.map { ($0.id, $0) }),
            heartRateStats: buildResult.heartRateStats
        )
        mediaPresentationEpoch &+= 1
        applyInitialMediaFocusIfNeeded()
    }

    @MainActor
    private func loadCatalogSitesForMapResolutionIfNeeded() async {
        guard DiveActivityMapCoordinateResolution.needsCatalogSiteLookup(for: activity) else {
            catalogSitesForMapResolution = []
            return
        }
        guard catalogSitesForMapResolution.isEmpty else { return }
        catalogSitesForMapResolution = await DiveActivityMapCoordinateResolution.loadCatalogSitesIfNeeded(
            for: activity,
            modelContext: modelContext,
            container: modelContext.container
        )
    }
}
