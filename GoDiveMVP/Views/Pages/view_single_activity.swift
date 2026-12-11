import PhotosUI
import SwiftUI
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

struct ViewSingleActivity: View {
    private struct DerivedDiveData {
        var sortedProfilePoints: [DiveProfilePoint] = []
        var profilePointsWithTankPressure: [DiveProfilePoint] = []
        var sortedMediaItems: [DiveMediaPhoto] = []
        var depthSamples: [DiveDepthProfileSample] = []
        var pressureSamples: [DiveDepthProfilePressureSample] = []
        var mediaMarkers: [DiveDepthProfileMediaMarker] = []
        var mediaCaptureContextsByID: [UUID: DiveMediaCaptureContext] = [:]
        var mediaPhotosByID: [UUID: DiveMediaPhoto] = [:]
        var profileGasStats = DiveActivityTankPanelSummary.ProfilePressureStats(
            sampleCount: 0,
            minPSI: nil,
            maxPSI: nil
        )
    }

    @Bindable var activity: DiveActivity
    /// When set (e.g. tapping a logbook row thumbnail), open on the **Media** tab focused on this photo at the medium detent.
    var initialMediaFocusID: UUID? = nil
    /// Comment push deep link — present the comments sheet once after Map social mounts.
    var opensCommentsOnAppear: Bool = false

    init(
        activity: DiveActivity,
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
            _selectedDiveMediaPhotoID = State(initialValue: initialMediaFocusID)
            _isOverviewPanelPresented = State(initialValue: true)
        }
    }

    @State private var didConsumeOpenCommentsOnAppear = false
    @State private var marineLifeCatalog: [MarineLife] = []
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diveDisplayUnitSystem) private var diveDisplayUnitSystem
    @Environment(\.openCatalogDiveSiteDetail) private var openCatalogDiveSiteDetail
    @Environment(AccountSession.self) private var accountSession

    private enum DetailNotes {
        static let maxCharacterCount = DiveNotesValidation.maxCharacterCount
    }

    @State private var selectedActivityTab: DiveActivityTab = .map
    @State private var overviewSheetDetent = DiveActivityOverviewDetent.defaultSelection
    @State private var overviewPanelLiveHeightFraction = DiveActivityOverviewDetent.defaultSelection.heightFraction
    /// Unthrottled per-frame drag channel — read only by the tank hero (scoped invalidation).
    @State private var overviewLiveSheetState = DiveActivityOverviewLiveSheetState()
    @State private var isOverviewPanelPresented = true
    /// Tank hero gas column (**1** = full); animates toward **`ending/beginning`** PSI when the sheet snaps to a shorter detent.
    @State private var tankHeroPressureFillFraction: CGFloat = 1
    @State private var tankMinimizedProfileRevealProgress: CGFloat = 1
    @State private var tankMinimizedPsiUsedRevealProgress: CGFloat = 1
    @State private var tankMinimizedWaterTopFadeProgress: CGFloat = 0
    @State private var tankMinimizedChromeRevealProgress: CGFloat = 1
    @State private var tankDepthChartScrubCallout: DiveDepthProfileScrubCallout?
    @FocusState private var isNotesFieldFocused: Bool
    @State private var notesMentionFriends: [GoDiveFriendGraphService.FriendEdge] = []
    @State private var depthChartPreviewMediaID: UUID?
    /// When **`true`**, map tab uses **`DiveOverviewMapTeardownPlaceholder`** instead of live MapKit (set before pop).
    @State private var overviewMapTeardownRequested = false
    @State private var showsMapSitePromptDialog = false
    @State private var showsAddDiveSiteSheet = false
    @State private var showsActivitySiteEditSheet = false
    @State private var mapSitePromptUserDeclined = false
    @State private var editingSectionContext: DiveActivitySectionEditContext?
    @State private var showsMapNotesEditSheet = false
    @State private var showsBuddiesEditSheet = false
    @State private var showsMarineLifeTagSheet = false
    @State private var showsTagsEditSheet = false
    @State private var showsAddEquipmentSheet = false
    @State private var equipmentLinkErrorMessage: String?
    @State private var diveMediaPickerItems: [PhotosPickerItem] = []
    @State private var showsActivityCamera = false
    @State private var showsCameraUnavailableAlert = false
    @State private var selectedDiveMediaPhotoID: UUID?
    @State private var marineLifeTagMediaID: UUID?
    @State private var buddyTagMediaID: UUID?
    @State private var fishialIdentifyMediaID: UUID?
    @State private var mediaPresentationEpoch = 0
    @State private var pendingInitialMediaFocusID: UUID?
    @State private var mediaImportOverlay: DiveMediaImportOverlayState = .hidden
    @State private var derivedDiveData = DerivedDiveData()
    @State private var catalogSitesForMapResolution: [DiveSite] = []
    @State private var overviewPanelScrollOffsetY: CGFloat = 0
    /// Guards redundant focus application within a single appear cycle when media is already loaded.
    @State private var didApplyInitialMediaFocus = false
    @State private var showsFriendShareSettings = false
    /// Landscape Media: tab picker and trailing menu follow play/pause chrome. Back stays.
    @State private var showsLandscapeMediaNavigationMenu = true
    /// Local-first publish checkpoint banner — pending + friends + global share (detent gated in overlay).
    @State private var showsPublishCheckpointBanner = false
    @State private var publishCheckpointBannerExitDirection =
        ActivityPublishCheckpointBannerPresentation.ExitDirection.down
    @State private var hasFriendsInNetwork = false

    /// **More** tab: profile samples sorted by time (read-only).
    private var moreTabSortedProfilePoints: [DiveProfilePoint] {
        derivedDiveData.sortedProfilePoints
    }

    /// **More** tab: samples with non-**`nil`** **`tankPressurePSI`** (e.g. UDDF waypoint **`tankpressure`**).
    private var moreTabProfilePointsWithTankPressure: [DiveProfilePoint] {
        derivedDiveData.profilePointsWithTankPressure
    }

    private var showsLiveOverviewMap: Bool {
        DiveActivityOverviewMapTeardown.showsLiveMap(teardownRequested: overviewMapTeardownRequested)
    }


    private var showsMapSitePromptInfoButton: Bool {
        selectedActivityTab == .map
            && DiveActivityMapSitePrompt.showsInfoButton(
                for: activity,
                userDeclined: mapSitePromptUserDeclined
            )
    }

    var body: some View {
        singleActivityWithPresentationModifiers
    }

    private var singleActivityMainPage: some View {
        AppHeaderlessPage(leadingEdgePopOnWillDismiss: requestOverviewMapTeardown) {
            ZStack(alignment: .top) {
                diveOverviewHeroLayer

                tankDepthChartScrubCalloutOverlay

                activityTopChrome
                    .zIndex(1_000)
            }
            .onPreferenceChange(LandscapeMediaNavigationMenuVisibilityKey.self) { isVisible in
                showsLandscapeMediaNavigationMenu = isVisible
            }
            .overlay {
                mediaImportOverlayIfNeeded
            }
        }
    }

    @ViewBuilder
    private var mediaImportOverlayIfNeeded: some View {
        if mediaImportOverlay != .hidden {
            DiveMediaImportProgressOverlay(state: mediaImportOverlay) {
                mediaImportOverlay = .hidden
            }
            .zIndex(2_000)
        }
    }

    private var singleActivityWithLifecycleModifiers: some View {
        singleActivityMainPage
            .diveActivityLandscapeOrientation()
            .hidesBottomTabBarWhenPushed()
            .task(id: activity.id) {
                let previousOffset = activity.timeZoneOffsetSeconds
                await DiveActivityTimeZoneResolution.resolveMissingOffset(for: activity)
                if activity.timeZoneOffsetSeconds != previousOffset {
                    try? modelContext.save()
                }
            }
            .onAppear(perform: handleSingleActivityAppear)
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
                persistOverviewUIState()
                DiveMediaScopeCache.shared.deactivateScope(.diveOverview(activity.id))
                invalidateDiveOverviewVideoPlaybackCache()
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
            .onChange(of: selectedActivityTab) { _, newTab in
                handleSelectedActivityTabChange(newTab)
            }
            .onChange(of: activity.diveSiteID) { _, _ in
                if activity.diveSiteID != nil {
                    showsMapSitePromptDialog = false
                }
            }
            .onChange(of: activity.id) { oldID, newID in
                if oldID != newID {
                    DiveMediaScopeCache.shared.deactivateScope(.diveOverview(oldID))
                    DiveMediaScopeCache.shared.activateScope(.diveOverview(newID))
                }
                handleActivityIdentityChange()
            }
            .task(id: derivedDiveDataRefreshToken) {
                await refreshDerivedDiveDataAsync()
            }
            .task(id: catalogSiteMapLookupToken) {
                await loadCatalogSitesForMapResolutionIfNeeded()
            }
            .task(id: marineLifeCatalogLoadToken) {
                await loadMarineLifeCatalogIfNeeded()
            }
            .onChange(of: overviewSheetDetent) { oldDetent, newDetent in
                guard oldDetent != newDetent else { return }
                recordDiveOverviewBreadcrumb()
                handleOverviewSheetDetentChange(from: oldDetent, to: newDetent)
            }
            .onChange(of: overviewPanelScrollOffsetY) { _, offset in
                guard offset > 4 else { return }
                persistOverviewUIState()
            }
    }

    private var singleActivityWithPresentationModifiers: some View {
        singleActivityWithLifecycleModifiers
            .alert(
                DiveActivityMapSitePrompt.dialogTitle,
                isPresented: $showsMapSitePromptDialog
            ) {
                Button("Add new site") {
                    showsAddDiveSiteSheet = true
                }
                Button("No", role: .cancel) {
                    declineMapSitePrompt()
                }
            } message: {
                Text(DiveActivityMapSitePrompt.dialogMessage)
            }
            .sheet(isPresented: $showsActivitySiteEditSheet) {
                ActivitySiteEditSheet(
                    initialSiteName: overviewSiteHeaderTitle,
                    initialSiteID: activity.diveSiteID
                ) { change in
                    applyActivitySiteEdit(change)
                }
            }
            .sheet(isPresented: $showsAddDiveSiteSheet) {
                DiveSiteAddSheet(
                    activity: activity,
                    initialDraft: DiveActivityMapSitePrompt.draft(
                        from: activity,
                        catalogSite: activity.resolvedLinkedSite
                    ),
                    onSaved: {
                        mapSitePromptUserDeclined = false
                    }
                )
            }
            .sheet(item: $editingSectionContext) { context in
                if let section = context.resolvedSection() {
                    DiveActivitySectionEditSheet(
                        activity: activity,
                        section: section,
                        displayUnits: diveDisplayUnitSystem
                    )
                }
            }
            .sheet(isPresented: $showsMapNotesEditSheet) {
                DiveActivityNotesEditSheet(activity: activity)
            }
            .sheet(isPresented: $showsBuddiesEditSheet) {
                DiveActivityBuddiesEditSheet(activity: activity)
            }
            .sheet(isPresented: $showsMarineLifeTagSheet) {
                DiveActivityMarineLifeTagPickerSheet(dive: activity, onTagged: {})
            }
            .sheet(isPresented: $showsTagsEditSheet) {
                if let ownerProfileID = accountSession.currentProfile?.id {
                    DiveActivityTagsEditSheet(
                        activity: activity,
                        ownerProfileID: ownerProfileID
                    )
                }
            }
            .sheet(isPresented: $showsAddEquipmentSheet) {
                DiveActivityAddEquipmentSheet(
                    items: addableEquipmentForSheet,
                    onAdd: { linkEquipmentToDive($0) }
                )
            }
            .fullScreenCover(isPresented: depthChartMediaPreviewPresented) {
                depthChartMediaFullscreenCover
            }
            .sheet(isPresented: marineLifeTagSheetPresented) {
                if let media = marineLifeTagTargetMedia {
                    DiveMarineLifeTagPickerSheet(
                        media: media,
                        dive: activity,
                        captureContext: mediaCaptureContextsByID[media.id],
                        onTagged: {}
                    )
                }
            }
            .sheet(isPresented: buddyTagSheetPresented) {
                if let media = buddyTagTargetMedia {
                    DiveMediaBuddyTagPickerSheet(
                        media: media,
                        dive: activity,
                        onTagged: {}
                    )
                }
            }
            .sheet(isPresented: fishialIdentifySheetPresented) {
                if let media = fishialIdentifyTargetMedia {
                    DiveMediaFishialIdentifySheet(
                        media: media,
                        dive: activity,
                        catalogSites: catalogSitesForMapResolution,
                        captureContext: mediaCaptureContextsByID[media.id]
                    )
                }
            }
            .sheet(isPresented: $showsFriendShareSettings) {
                DiveActivityFriendShareSettingsView(
                    activity: activity,
                    onDeleted: { dismiss() }
                )
            }
            .alert("Could not add equipment", isPresented: equipmentLinkErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(equipmentLinkErrorMessage ?? "Try again.")
            }
            .onChange(of: diveMediaPickerItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await importDiveMediaPickerItems(items) }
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
    private var depthChartMediaFullscreenCover: some View {
        if depthChartPreviewMediaID != nil {
            LinkedMediaFullscreenView(
                mediaItems: derivedDiveData.sortedMediaItems,
                timeZoneOffsetByMediaID: depthChartFullscreenTimeZoneOffsetByMediaID,
                linkedMediaItems: depthChartFullscreenLinkedMediaItems,
                selectedMediaID: $depthChartPreviewMediaID,
                configuration: .diveDepthChart,
                captureContextByMediaID: mediaCaptureContextsByID,
                sightings: activity.marineLifeSightings,
                marineLifeCatalog: marineLifeCatalog,
                ownerProfileID: activity.ownerProfileID
            )
        }
    }

    private func presentActivitySettingsIfPending() async {
        guard GoDiveActivitySettingsDeepLinkStore.shared.consume(activityID: activity.id) else { return }
        try? await Task.sleep(
            for: GoDiveSharedMediaUploadFailureNotificationPresentation.activitySettingsPresentDelay
        )
        guard !Task.isCancelled else { return }
        showsFriendShareSettings = true
    }

    private func handleSingleActivityAppear() {
        DiveMediaScopeCache.shared.activateScope(.diveOverview(activity.id))
        DiveActivityOverviewUIStateStore.noteDiveSessionActive(activityID: activity.id)
        let restoredFromStore: Bool
        if initialMediaFocusID != nil, !didApplyInitialMediaFocus {
            DiveActivityOverviewUIStateStore.remove(activityID: activity.id)
            applyInitialMediaFocusIfNeeded()
            restoredFromStore = false
        } else {
            restoredFromStore = restoreOverviewUIStateIfNeeded()
        }
        overviewMapTeardownRequested = false
        catalogSitesForMapResolution = []
        reloadMapSitePromptDeclinedState()
        if restoredFromStore {
            if !isOverviewPanelPresented {
                isOverviewPanelPresented = true
            }
        } else {
            syncOverviewSheetPresentation(for: selectedActivityTab)
        }
        presentMapSitePromptIfNeeded()
        recordDiveOverviewBreadcrumb()
        refreshPublishCheckpointBannerVisibility()
    }

    private func refreshPublishCheckpointBannerVisibility() {
        showsPublishCheckpointBanner = ActivityFriendSharePublishCheckpoint.isPending(
            dive: activity,
            hasFriends: hasFriendsInNetwork
        )
    }

    private func dismissPublishCheckpointBannerIfNeeded() {
        guard showsPublishCheckpointBanner || activity.friendSharePublishCheckpointPending else { return }
        ActivityFriendSharePublishCheckpoint.dismiss(dive: activity, modelContext: modelContext)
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
    private func restoreOverviewUIStateIfNeeded() -> Bool {
        guard let snapshot = DiveActivityOverviewUIStateStore.snapshot(for: activity.id) else { return false }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selectedActivityTab = snapshot.selectedActivityTab
            overviewSheetDetent = snapshot.overviewSheetDetent
            isOverviewPanelPresented = snapshot.isOverviewPanelPresented
            selectedDiveMediaPhotoID = snapshot.selectedDiveMediaPhotoID
            overviewPanelScrollOffsetY = snapshot.overviewPanelScrollOffsetY
        }
        if snapshot.selectedActivityTab == .camera {
            bumpMediaPresentationEpoch()
        }
        return true
    }

    private func persistOverviewUIState() {
        DiveActivityOverviewUIStateStore.save(
            DiveActivityOverviewUISnapshot(
                selectedActivityTab: selectedActivityTab,
                overviewSheetDetent: overviewSheetDetent,
                isOverviewPanelPresented: isOverviewPanelPresented,
                selectedDiveMediaPhotoID: selectedDiveMediaPhotoID,
                overviewPanelScrollOffsetY: overviewPanelScrollOffsetY
            ),
            for: activity.id
        )
    }

    private var storedOverviewPanelScrollOffsetY: CGFloat {
        DiveActivityOverviewUIStateStore.snapshot(for: activity.id)?.overviewPanelScrollOffsetY ?? 0
    }

    /// Store offset used only when the live binding was cleared (nested push) — not during normal scrolling.
    private var overviewScrollRestorationFallbackY: CGFloat {
        guard overviewPanelScrollOffsetY < 4 else { return 0 }
        let stored = storedOverviewPanelScrollOffsetY
        return stored > 4 ? stored : 0
    }

    /// Deep link from logbook / Home / trip media: jump to the **Media** tab on a specific photo (medium detent).
    private func applyInitialMediaFocusIfNeeded() {
        guard !didApplyInitialMediaFocus else { return }
        guard let focus = DiveActivityMediaFocusPresentation.focus(forMediaFocusID: initialMediaFocusID) else {
            pendingInitialMediaFocusID = nil
            return
        }

        pendingInitialMediaFocusID = focus.mediaID
        if DiveActivityMediaActivation.resolvedPendingFocus(
            pendingMediaID: focus.mediaID,
            in: derivedDiveData.sortedMediaItems
        ) != nil {
            didApplyInitialMediaFocus = true
            pendingInitialMediaFocusID = nil
        }

        selectedActivityTab = focus.tab
        selectedDiveMediaPhotoID = focus.mediaID
        isOverviewPanelPresented = true
        overviewSheetDetent = focus.detent
        bumpMediaPresentationEpoch()
    }

    private func handleSelectedActivityTabChange(_ newTab: DiveActivityTab) {
        overviewPanelScrollOffsetY = 0
        if newTab != .tank {
            tankDepthChartScrubCallout = nil
        }
        if newTab == .map {
            overviewMapTeardownRequested = false
            presentMapSitePromptIfNeeded()
        }
        recordDiveOverviewBreadcrumb()
    }

    private func recordDiveOverviewBreadcrumb() {
        let selected = DiveActivityMediaPresentation.selectedMedia(
            selectedID: selectedDiveMediaPhotoID,
            in: derivedDiveData.sortedMediaItems
        )
        CrashBreadcrumbTrail.noteDiveOverview(
            .init(
                activityID: activity.id,
                diveNumber: activity.diveNumber,
                activityTab: selectedActivityTab,
                detent: overviewSheetDetent,
                mediaCount: derivedDiveData.sortedMediaItems.count,
                selectedMediaID: selected?.id ?? selectedDiveMediaPhotoID,
                featuredMediaID: DiveActivityMediaPresentation.featuredPhotoID(on: activity),
                selectedMediaKind: selected?.mediaKind,
                overviewPanelPresented: isOverviewPanelPresented,
                orientation: crashOrientationLabel
            )
        )
    }

    /// Drop dive-hero video players when leaving the screen so Home carousel can reclaim streams.
    private func invalidateDiveOverviewVideoPlaybackCache() {
        for media in derivedDiveData.sortedMediaItems {
            guard let sourceKey = media.videoPlaybackSource?.identityKey else { continue }
            DiveMediaVideoPlaybackSessionCache.shared.invalidateLibraryPlayback(
                sourceIdentityKey: sourceKey
            )
        }
    }

    private var crashOrientationLabel: String {
        #if canImport(UIKit)
        switch UIDevice.current.orientation {
        case .landscapeLeft, .landscapeRight:
            return "landscape"
        case .portrait, .portraitUpsideDown:
            return "portrait"
        default:
            // Avoid deprecated `UIScreen.main` — unknown when flat/face-up.
            return "unknown"
        }
        #else
        return "unknown"
        #endif
    }

    private func handleActivityIdentityChange() {
        tankHeroPressureFillFraction = 1
        tankMinimizedProfileRevealProgress = 1
        tankMinimizedPsiUsedRevealProgress = 1
        tankMinimizedWaterTopFadeProgress = 0
        tankMinimizedChromeRevealProgress = 1
        overviewMapTeardownRequested = false
        catalogSitesForMapResolution = []
        selectedDiveMediaPhotoID = nil
        pendingInitialMediaFocusID = initialMediaFocusID
        didApplyInitialMediaFocus = false
        reloadMapSitePromptDeclinedState()
        applyInitialMediaFocusIfNeeded()
        presentMapSitePromptIfNeeded()
    }

    private var derivedDiveDataRefreshToken: String {
        "\(activity.id.uuidString)|\(activity.profilePoints.count)|\(activity.mediaPhotos.count)|\(activity.startTime.timeIntervalSinceReferenceDate)|\(activity.durationMinutes)"
    }

    private var catalogSiteMapLookupToken: String {
        let linkedSiteID = activity.diveSiteID?.uuidString ?? "none"
        let siteName = activity.siteName ?? ""
        let entry = activity.entryCoordinate.map { "\($0.latitude),\($0.longitude)" } ?? "none"
        return "\(activity.id.uuidString)|\(linkedSiteID)|\(siteName)|\(entry)"
    }

    private var marineLifeCatalogLoadToken: String {
        "\(activity.id.uuidString)|\(selectedActivityTab)|\(isOverviewPanelPresented)"
    }

    private func loadMarineLifeCatalogIfNeeded() async {
        guard selectedActivityTab == .camera || isOverviewPanelPresented else { return }
        guard marineLifeCatalog.isEmpty else { return }
        marineLifeCatalog = await MarineLifeCatalogLoader.loadSortedCatalog(modelContext: modelContext)
    }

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

    @MainActor
    private func refreshDerivedDiveDataAsync() async {
        try? DiveProfilePointStore.ensurePointsLoaded(for: activity, modelContext: modelContext)
        let sortedProfilePoints = activity.profilePoints.sorted { $0.timestamp < $1.timestamp }
        let sortedMediaItems = activity.sortedMediaPhotos
        let buildInput = DiveDerivedDataBuildInput(
            profilePointSnapshots: DiveDerivedDataBuilder.profilePointSnapshots(from: sortedProfilePoints),
            sortedMediaSnapshots: DiveDerivedDataBuilder.sortedMediaSnapshots(from: sortedMediaItems),
            activityStartTime: activity.startTime,
            durationMinutes: activity.durationMinutes
        )

        let built = await Task.detached(priority: .userInitiated) {
            DiveDerivedDataBuilder.build(from: buildInput)
        }.value

        guard !Task.isCancelled else { return }

        derivedDiveData = DerivedDiveData(
            sortedProfilePoints: sortedProfilePoints,
            profilePointsWithTankPressure: sortedProfilePoints.filter { $0.tankPressurePSI != nil },
            sortedMediaItems: sortedMediaItems,
            depthSamples: built.depthSamples,
            pressureSamples: built.pressureSamples,
            mediaMarkers: built.mediaMarkers,
            mediaCaptureContextsByID: built.mediaCaptureContextsByID,
            mediaPhotosByID: Dictionary(godiveUniquingKeysWithValues: sortedMediaItems.map { ($0.id, $0) }),
            profileGasStats: built.profileGasStats
        )
        syncMediaPresentationAfterContentAvailable()
    }

    private func bumpMediaPresentationEpoch() {
        mediaPresentationEpoch &+= 1
    }

    private func syncMediaPresentationAfterContentAvailable() {
        if let resolvedPending = DiveActivityMediaActivation.resolvedPendingFocus(
            pendingMediaID: pendingInitialMediaFocusID,
            in: derivedDiveData.sortedMediaItems
        ) {
            selectedActivityTab = .camera
            selectedDiveMediaPhotoID = resolvedPending
            isOverviewPanelPresented = true
            overviewSheetDetent = .large
            pendingInitialMediaFocusID = nil
            didApplyInitialMediaFocus = true
            bumpMediaPresentationEpoch()
            return
        }

        if pendingInitialMediaFocusID != nil, derivedDiveData.sortedMediaItems.isEmpty {
            return
        }

        guard selectedActivityTab == .camera else { return }
        let preferredID = pendingInitialMediaFocusID ?? initialMediaFocusID
        let resolved = DiveActivityMediaPresentation.resolvedSelectedPhotoID(
            selectedID: selectedDiveMediaPhotoID,
            in: derivedDiveData.sortedMediaItems,
            preferredID: preferredID
        )
        if resolved != selectedDiveMediaPhotoID {
            selectedDiveMediaPhotoID = resolved
            bumpMediaPresentationEpoch()
            if selectedActivityTab == .camera {
                recordDiveOverviewBreadcrumb()
            }
        }
    }

    private var activityTopChrome: some View {
        GlassEffectContainer {
            ZStack {
                HStack {
                    SecondaryDestinationBackButton(onWillDismiss: requestOverviewMapTeardown)
                    Spacer(minLength: 0)
                    activityFriendShareEditButton
                        .landscapeMediaNavigationMenuChrome(isVisible: showsLandscapeMediaNavigationMenu)
                }

                activityIconTabBar
                    .landscapeMediaNavigationMenuChrome(isVisible: showsLandscapeMediaNavigationMenu)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, AppTheme.Spacing.md)
        .padding(.top, AppTheme.Spacing.sm)
        .animation(nil, value: overviewSheetDetent)
        .animation(.easeInOut(duration: 0.18), value: showsLandscapeMediaNavigationMenu)
        .allowsHitTesting(true)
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
        .accessibilityIdentifier("ViewSingleActivity.FriendShareEdit")
    }

    @ViewBuilder
    private var tankDepthChartScrubCalloutOverlay: some View {
        if selectedActivityTab == .tank, let tankDepthChartScrubCallout {
            GeometryReader { geometry in
                DiveDepthProfileScrubCalloutLabel(callout: tankDepthChartScrubCallout)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(
                        .top,
                        tankDepthChartScrubCalloutTopPadding(in: geometry)
                    )
            }
            .allowsHitTesting(false)
        }
    }

    private func tankDepthChartScrubCalloutTopPadding(in geometry: GeometryProxy) -> CGFloat {
        let layoutHeight = max(geometry.size.height, 1)
        let isLandscape = DiveActivityOverviewLandscapePresentation.isLandscapeLayout(
            layoutSize: geometry.size
        )
        if overviewSheetDetent == .minimized && !isLandscape {
            let overviewLayoutContext = DiveActivityOverviewSheetLayoutContext(
                layoutHeight: layoutHeight,
                screenWidth: geometry.size.width,
                topSafeInset: geometry.safeAreaInsets.top,
                bottomSafeInset: geometry.safeAreaInsets.bottom
            )
            let topObstruction = DiveActivityOverviewPanelMetrics.mapTopObstructionHeight(
                topSafeInset: geometry.safeAreaInsets.top,
                chromeRowHeight: DiveActivityTabIcon.menuRowHeight,
                chromeTopPadding: AppTheme.Spacing.sm
            )
            let bottomMargin = DiveTankOverviewHeroPresentation.tankHeroBottomContentMargin(
                layoutContext: overviewLayoutContext,
                detent: .minimized,
                isLandscape: false,
                liveHeightFraction: overviewPanelLiveHeightFraction
            )
            let largeMargin = DiveActivityOverviewDetent.bottomObstructionHeight(
                layoutHeight: layoutHeight,
                detent: .large,
                bottomSafeInset: geometry.safeAreaInsets.bottom,
                screenWidth: geometry.size.width,
                topSafeInset: geometry.safeAreaInsets.top
            )
            let chartFrame = DiveTankOverviewHeroPresentation.minimizedProfileChartFrame(
                layoutSize: geometry.size,
                layoutHeight: layoutHeight,
                topObstructionHeight: topObstruction,
                bottomContentMargin: bottomMargin,
                isLandscape: false,
                detent: .minimized,
                chartSizingBottomContentMargin: largeMargin
            )
            return DiveDepthProfileScrubCalloutPresentation.labelTopPaddingPinnedAtMinimizedPortraitChartFade(
                chartFrame: chartFrame
            )
        }
        return DiveDepthProfileScrubCalloutPresentation.labelTopPadding(
            topSafeInset: geometry.safeAreaInsets.top,
            chromeTopPadding: AppTheme.Spacing.sm
        )
    }

    @ViewBuilder
    private func tankMinimizedRotatePhoneHintOverlay(isLandscape: Bool) -> some View {
        if selectedActivityTab == .tank,
           overviewSheetDetent == .minimized,
           !isLandscape,
           DiveTankOverviewHeroPresentation.showsRotatePhoneHint(
               for: .minimized,
               isLandscape: false,
               depthSampleCount: derivedDiveData.depthSamples.count
           ) {
            DiveTankRotatePhoneHintView()
                .padding(.trailing, AppTheme.Spacing.md)
                .padding(.top, DiveTankOverviewHeroPresentation.minimizedPortraitRotateHintTopInset)
                .allowsHitTesting(false)
        }
    }

    private var activityIconTabBar: some View {
        DiveActivityIconTabBar(
            selection: $selectedActivityTab,
            onSelect: selectActivityTab
        )
    }

    private var diveOverviewHeroLayer: some View {
        GeometryReader { geometry in
            let layoutHeight = max(geometry.size.height, 1)
            let bottomSafeInset = geometry.safeAreaInsets.bottom
            let bottomObstruction = DiveActivityOverviewDetent.bottomObstructionHeight(
                layoutHeight: layoutHeight,
                detent: overviewSheetDetent,
                bottomSafeInset: bottomSafeInset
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
            let overviewLayoutContext = DiveActivityOverviewSheetLayoutContext(
                layoutHeight: layoutHeight,
                screenWidth: geometry.size.width,
                topSafeInset: geometry.safeAreaInsets.top,
                bottomSafeInset: bottomSafeInset
            )
            let mapLargeRestingFraction = DiveActivityOverviewPanelMetrics.largeHeightFraction(
                in: overviewLayoutContext
            )
            let mapBottomMargin = DiveActivityOverviewLandscapePresentation.mapBottomContentMargin(
                layoutContext: overviewLayoutContext,
                detent: overviewSheetDetent,
                liveHeightFraction: selectedActivityTab == .map ? overviewPanelLiveHeightFraction : nil,
                isLandscape: isLandscape
            )
            let mediaUsesFullBleedHero = DiveActivityOverviewLandscapePresentation.mediaUsesFullBleedHero(
                isLandscape: isLandscape,
                detentUsesFullBleed: DiveActivityMediaPresentation.usesFullBleedMediaHero(
                    for: overviewSheetDetent
                )
            )
            let tankChartSizingBottomMargin = DiveActivityOverviewDetent.bottomObstructionHeight(
                layoutHeight: layoutHeight,
                detent: .large,
                bottomSafeInset: bottomSafeInset,
                screenWidth: overviewLayoutContext.screenWidth,
                topSafeInset: overviewLayoutContext.topSafeInset
            )
            let tankHeroBottomMargin = DiveTankOverviewHeroPresentation.tankHeroBottomContentMargin(
                layoutContext: overviewLayoutContext,
                detent: overviewSheetDetent,
                isLandscape: isLandscape,
                liveHeightFraction: selectedActivityTab == .tank
                    ? overviewPanelLiveHeightFraction
                    : nil
            )

            ZStack(alignment: .bottom) {
                Group {
                    switch selectedActivityTab {
                    case .map:
                        Group {
                            if showsLiveOverviewMap {
                                DiveLocationMapView(
                                    coordinate: overviewMapCoordinate,
                                    bottomContentMargin: mapBottomMargin,
                                    topObstructionHeight: topObstruction,
                                    layoutHeight: layoutHeight,
                                    sheetHeightFraction: overviewPanelLiveHeightFraction,
                                    largeRestingFraction: mapLargeRestingFraction,
                                    isUserInteractionEnabled: isMapInteractive
                                )
                                .allowsHitTesting(isMapInteractive)
                                .id(overviewMapViewIdentity)
                            } else {
                                DiveOverviewMapTeardownPlaceholder()
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if showsMapSitePromptInfoButton {
                                DiveMapSitePromptInfoButton {
                                    showsMapSitePromptDialog = true
                                }
                                .padding(
                                    .top,
                                    DiveActivityOverviewPanelMetrics.mapSitePromptInfoButtonTopPadding(
                                        topSafeInset: geometry.safeAreaInsets.top,
                                        chromeRowHeight: DiveActivityTabIcon.menuRowHeight,
                                        chromeTopPadding: AppTheme.Spacing.sm
                                    )
                                )
                                .padding(.trailing, AppTheme.Spacing.md)
                            }
                        }
                        .ignoresSafeArea()
                    case .tank:
                        DiveTankOverviewHeroView(
                            layoutSize: geometry.size,
                            bottomContentMargin: tankHeroBottomMargin,
                            chartSizingBottomContentMargin: tankChartSizingBottomMargin,
                            topObstructionHeight: topObstruction,
                            layoutHeight: layoutHeight,
                            sheetDetent: overviewSheetDetent,
                            gasMixLabel: activity.tankHeroGasMixLabel,
                            pressureRemainingFraction: tankHeroPressureFillFraction,
                            oxygenMixPercent: activity.oxygenMix,
                            depthSamples: derivedDiveData.depthSamples,
                            pressureSamples: derivedDiveData.pressureSamples,
                            mediaMarkers: derivedDiveData.mediaMarkers,
                            mediaPhotosByID: depthProfileMediaPhotosByID,
                            onMediaMarkerTap: { depthChartPreviewMediaID = $0.mediaID },
                            maxDepthMeters: activity.maxDepthMeters,
                            pressureBaselinePSI: activity.tankPressureEndPSI
                                ?? derivedDiveData.pressureSamples.last?.pressurePSI,
                            tankPressureStartPSI: activity.tankPressureStartPSI,
                            tankPressureEndPSI: activity.tankPressureEndPSI,
                            sacRateDisplay: activity.tankHeroSACRateLine(displayUnits: diveDisplayUnitSystem),
                            rmvRateDisplay: activity.tankHeroRMVRateLine(displayUnits: diveDisplayUnitSystem),
                            profileLineRevealProgress: tankMinimizedProfileRevealProgress,
                            psiUsedRevealProgress: tankMinimizedPsiUsedRevealProgress,
                            liveHeightFraction: overviewPanelLiveHeightFraction,
                            liveSheetState: overviewLiveSheetState,
                            sheetLayoutContext: overviewLayoutContext,
                            waterTopHalfFadeProgress: tankMinimizedWaterTopFadeProgress,
                            minimizedChromeRevealProgress: tankMinimizedChromeRevealProgress,
                            scrubCallout: $tankDepthChartScrubCallout
                        )
                    case .camera:
                        DiveActivityMediaBackgroundView(
                            mediaItems: derivedDiveData.sortedMediaItems,
                            selectedMediaID: $selectedDiveMediaPhotoID,
                            timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds,
                            mediaCaptureContextsByID: mediaCaptureContextsByID,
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
                            bottomContentMargin: mediaUsesFullBleedHero ? 0 : bottomObstruction,
                            captureOverlayBottomInset: isLandscape
                                ? 0
                                : DiveActivityMediaPresentation.captureOverlayBottomInset(
                                    layoutHeight: layoutHeight,
                                    detent: overviewSheetDetent,
                                    bottomSafeInset: bottomSafeInset
                                ),
                            mediaPickerItems: $diveMediaPickerItems,
                            isImportInProgress: mediaImportOverlay.isBlocking,
                            onOpenCamera: beginCameraCapture,
                            onAutoScanMedia: { Task { await rescanLibraryMediaForActivity() } },
                            hasTaggedBuddiesOnSelectedMedia: !selectedMediaTaggedBuddies.isEmpty,
                            hasTaggedMarineLifeOnSelectedMedia: !selectedMediaTaggedSpecies.isEmpty,
                            isSelectedMediaFeatured: {
                                guard let selectedDiveMediaPhotoID else { return false }
                                return DiveActivityMediaPresentation.featuredPhotoID(on: activity)
                                    == selectedDiveMediaPhotoID
                            }(),
                            onToggleFeatured: {
                                guard let media = DiveActivityMediaPresentation.selectedMedia(
                                    selectedID: selectedDiveMediaPhotoID,
                                    in: derivedDiveData.sortedMediaItems
                                ) else { return }
                                toggleFeaturedMedia(media)
                            },
                            onToggleMarineLifeTags: derivedDiveData.sortedMediaItems.isEmpty
                                ? nil
                                : { tagMarineLifeFromSelectedMedia() },
                            onToggleBuddyTags: derivedDiveData.sortedMediaItems.isEmpty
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
                                overviewCollapsedSummary
                            case .tank:
                                tankCollapsedSummary
                            case .camera:
                                EmptyView()
                            }
                        },
                        panelContent: {
                            switch selectedActivityTab {
                            case .map:
                                overviewBottomPanelContent()
                            case .tank:
                                tankPanelContent
                            case .camera:
                                photosOverviewPanelContent(layoutHeight: layoutHeight)
                            }
                        },
                        collapsedSummaryExpandsOnTap: selectedActivityTab != .camera,
                        showsPanelContentWhenMinimized: selectedActivityTab != .tank,
                        disablesPanelScrollWhenMinimized: selectedActivityTab != .tank,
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
                        liveSheetState: overviewLiveSheetState,
                        panelScrollOffsetY: $overviewPanelScrollOffsetY,
                        scrollRestorationFallbackY: overviewScrollRestorationFallbackY,
                        panelScrollContentIdentity: selectedActivityTab,
                        onCommittedHorizontalTabSwipe: { translationWidth in
                            guard let next = DiveActivityOverviewTabPagerPresentation
                                .diveTabAfterHorizontalSwipe(
                                    from: selectedActivityTab,
                                    translationWidth: translationWidth
                                )
                            else { return }
                            selectActivityTab(next)
                        }
                    )
                    .overlay(alignment: .topTrailing) {
                        tankMinimizedRotatePhoneHintOverlay(isLandscape: isLandscape)
                    }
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
            // Panel height springs locally; keep the hero free of implicit detent animation.
            .animation(nil, value: overviewSheetDetent)
            .animation(nil, value: isLandscape)
        }
        .ignoresSafeArea()
    }

    private func reloadMapSitePromptDeclinedState() {
        mapSitePromptUserDeclined = DiveActivityMapSitePromptStorage.isDeclined(activityID: activity.id)
    }

    private func presentMapSitePromptIfNeeded() {
        guard selectedActivityTab == .map else { return }
        guard DiveActivityMapSitePrompt.shouldPresentAutomatically(
            for: activity,
            userDeclined: mapSitePromptUserDeclined
        ) else { return }
        showsMapSitePromptDialog = true
    }

    private func declineMapSitePrompt() {
        mapSitePromptUserDeclined = true
        DiveActivityMapSitePromptStorage.setDeclined(activityID: activity.id, declined: true)
        showsMapSitePromptDialog = false
    }

    private func requestOverviewMapTeardown() {
        guard showsLiveOverviewMap else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            overviewMapTeardownRequested = true
        }
    }

    private func selectActivityTab(_ tab: DiveActivityTab) {
        if tab == .camera, tab == selectedActivityTab {
            syncOverviewSheetPresentation(for: tab)
            bumpMediaPresentationEpoch()
            return
        }
        guard tab != selectedActivityTab else { return }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let detent = DiveActivityOverviewTabSelection.overviewDetent(whenSelecting: tab) {
                overviewSheetDetent = detent
                isOverviewPanelPresented = true
                if tab == .tank {
                    resetTankMinimizedEntranceAnimationState()
                }
            } else {
                isOverviewPanelPresented = false
            }
            selectedActivityTab = tab
            if tab == .camera {
                bumpMediaPresentationEpoch()
            }
        }
    }

    private func syncOverviewSheetPresentation(for tab: DiveActivityTab) {
        if !isOverviewPanelPresented {
            isOverviewPanelPresented = true
        }
        if let detent = DiveActivityOverviewTabSelection.overviewDetent(whenSelecting: tab) {
            overviewSheetDetent = detent
        }
        if tab == .tank {
            resetTankMinimizedEntranceAnimationState()
        }
    }

    private func handleOverviewSheetDetentChange(
        from oldDetent: DiveActivityOverviewDetent,
        to newDetent: DiveActivityOverviewDetent
    ) {
        // Consume the grabber release position (nil for tap/programmatic detent changes).
        let dragReleaseFraction = overviewLiveSheetState.dragReleaseHeightFraction
        overviewLiveSheetState.dragReleaseHeightFraction = nil
        guard selectedActivityTab == .tank else { return }
        if DiveTankOverviewHeroPresentation.shouldPlayMinimizedEntranceAnimation(
            from: oldDetent,
            to: newDetent
        ) {
            if let dragReleaseFraction,
               DiveTankOverviewHeroPresentation.shouldSkipMinimizedEntranceAfterDrag(
                   liveHeightFraction: dragReleaseFraction,
                   layoutContext: .presentationReference
               ) {
                finishTankMinimizedStateAfterDrag()
            } else {
                playTankMinimizedEntranceAnimation()
            }
        } else if newDetent.heightFraction > oldDetent.heightFraction + 0.007 {
            resetTankMinimizedEntranceAnimationState()
        }
    }

    private func resetTankMinimizedEntranceAnimationState() {
        tankHeroPressureFillFraction = 1
        tankMinimizedProfileRevealProgress = 1
        tankMinimizedPsiUsedRevealProgress = 1
        tankMinimizedWaterTopFadeProgress = 0
        tankMinimizedChromeRevealProgress = 1
    }

    private func finishTankMinimizedStateAfterDrag() {
        let targetFill = DiveActivityTankPanelSummary.remainingPressureFillFraction(
            startPSI: activity.tankPressureStartPSI,
            endPSI: activity.tankPressureEndPSI
        )
        let fraction = CGFloat(targetFill ?? 1)

        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            tankMinimizedProfileRevealProgress = 1
            tankMinimizedPsiUsedRevealProgress = 1
            tankMinimizedWaterTopFadeProgress = 1
            tankMinimizedChromeRevealProgress = 1
            tankHeroPressureFillFraction = fraction
        }
    }

    private func playTankMinimizedEntranceAnimation() {
        let targetFill = DiveActivityTankPanelSummary.remainingPressureFillFraction(
            startPSI: activity.tankPressureStartPSI,
            endPSI: activity.tankPressureEndPSI
        )
        let fraction = CGFloat(targetFill ?? 1)

        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            tankMinimizedProfileRevealProgress = 0
            tankMinimizedPsiUsedRevealProgress = 0
            tankMinimizedWaterTopFadeProgress = 0
            tankMinimizedChromeRevealProgress = 0
            tankHeroPressureFillFraction = 1
        }

        withAnimation(DiveTankOverviewHeroPresentation.minimizedWaterTopFadeAnimation) {
            tankMinimizedWaterTopFadeProgress = 1
            tankMinimizedChromeRevealProgress = 1
        }

        withAnimation(DiveTankOverviewHeroPresentation.minimizedEntranceLineAnimation) {
            tankMinimizedProfileRevealProgress = 1
            tankMinimizedPsiUsedRevealProgress = 1
            if fraction < 0.999 {
                tankHeroPressureFillFraction = fraction
            }
        }
    }

    /// **Temporary:** full field dump for **`DiveActivity`** + **`DiveProfilePoint`** (remove when More is productized).
    private var moreTabDebugDumpContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                Text("Temporary: all persisted fields")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.tabUnselected)
                    .frame(maxWidth: .infinity, alignment: .leading)

                detailsSectionHeader("DiveActivity")
                basicSectionCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        detailLabeledRow(label: "id", value: activity.id.uuidString)
                        detailLabeledRow(label: "source", value: activity.source.rawValue)
                        detailLabeledRow(label: "sourceDiveId", value: activity.sourceDiveId ?? "nil")
                        detailLabeledRow(label: "startTime", value: activity.startTime.formatted(.iso8601))
                        detailLabeledRow(label: "durationMinutes", value: "\(activity.durationMinutes)")
                        detailLabeledRow(label: "maxDepthMeters", value: String(format: "%.6f", activity.maxDepthMeters))
                        detailLabeledRow(
                            label: "averageDepthMeters",
                            value: activity.averageDepthMeters.map { String(format: "%.6f", $0) } ?? "nil"
                        )
                        detailLabeledRow(
                            label: "bottomTimeSeconds",
                            value: activity.bottomTimeSeconds.map(String.init) ?? "nil"
                        )
                        detailLabeledRow(
                            label: "surfaceIntervalSeconds",
                            value: activity.surfaceIntervalSeconds.map(String.init) ?? "nil"
                        )
                        detailLabeledRow(
                            label: "diveNumber",
                            value: activity.diveNumber.map(String.init) ?? "nil"
                        )
                        detailLabeledRow(
                            label: "diveNumberExplicitlyNone",
                            value: activity.diveNumberExplicitlyNone ? "true" : "false"
                        )
                        detailLabeledRow(
                            label: "waterTempAvgCelsius",
                            value: activity.waterTempAvgCelsius.map { String(format: "%.6f", $0) } ?? "nil"
                        )
                        detailLabeledRow(
                            label: "waterTempMaxCelsius",
                            value: activity.waterTempMaxCelsius.map { String(format: "%.6f", $0) } ?? "nil"
                        )
                        detailLabeledRow(
                            label: "waterTempMinCelsius",
                            value: activity.waterTempMinCelsius.map { String(format: "%.6f", $0) } ?? "nil"
                        )
                        detailLabeledRow(
                            label: "avgAscentRateMetersPerSecond",
                            value: activity.avgAscentRateMetersPerSecond.map { String(format: "%.8f", $0) } ?? "nil"
                        )
                        detailLabeledRow(label: "siteName", value: activity.siteName ?? "nil")
                        detailLabeledRow(label: "locationName", value: activity.locationName ?? "nil")
                        if let c = activity.entryCoordinate {
                            detailLabeledRow(
                                label: "coordinate",
                                value: String(format: "lat %.8f, lon %.8f", c.latitude, c.longitude)
                            )
                        } else {
                            detailLabeledRow(label: "coordinate", value: "nil")
                        }
                        detailLabeledRow(
                            label: "notes",
                            value: activity.notes.map { $0.isEmpty ? "(empty string)" : $0 } ?? "nil"
                        )
                        detailLabeledRow(label: "buddies.count", value: "\(activity.buddies.count)")
                        ForEach(Array(activity.buddies.enumerated()), id: \.element.id) { index, buddy in
                            detailLabeledRow(
                                label: "buddies[\(index)].id",
                                value: buddy.id.uuidString
                            )
                            detailLabeledRow(
                                label: "buddies[\(index)].displayName",
                                value: buddy.displayName
                            )
                        }
                        detailLabeledRow(label: "profilePoints.count", value: "\(activity.profilePoints.count)")
                        detailLabeledRow(label: "rawImportVersion", value: activity.rawImportVersion ?? "nil")
                    }
                }

                detailsSectionHeader("Tank / cylinder")
                basicSectionCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        detailLabeledRow(label: "tankMaterial", value: activity.tankMaterial ?? "nil")
                        detailLabeledRow(label: "tankVolumeDescription", value: activity.tankVolumeDescription ?? "nil")
                        detailLabeledRow(
                            label: "tankPressureStartPSI",
                            value: activity.tankPressureStartPSI.map { String(format: "%.4f", $0) } ?? "nil"
                        )
                        detailLabeledRow(
                            label: "tankPressureEndPSI",
                            value: activity.tankPressureEndPSI.map { String(format: "%.4f", $0) } ?? "nil"
                        )
                    }
                }

                detailsSectionHeader("Tank on profile (samples)")
                basicSectionCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        detailLabeledRow(
                            label: "Samples with tankPressurePSI",
                            value: "\(moreTabProfilePointsWithTankPressure.count) / \(moreTabSortedProfilePoints.count)"
                        )
                        if let tankSample = moreTabProfilePointsWithTankPressure.first {
                            detailLabeledRow(
                                label: "First sample (timestamp)",
                                value: tankSample.formattedTimestamp(for: activity)
                            )
                            detailLabeledRow(
                                label: "First sample (timestamp, UTC)",
                                value: tankSample.timestamp.formatted(.iso8601)
                            )
                            detailLabeledRow(
                                label: "First sample depthMeters",
                                value: String(format: "%.6f", tankSample.depthMeters)
                            )
                            detailLabeledRow(
                                label: "First sample tankPressurePSI",
                                value: tankSample.tankPressurePSI.map { String(format: "%.4f", $0) } ?? "nil"
                            )
                        } else {
                            Text("No per-sample cylinder pressure on profile points (missing tank stream in FIT, or UDDF without waypoint tankpressure).")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.Colors.tabUnselected)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                detailsSectionHeader("DiveProfilePoint (one sample — earliest timestamp)")
                if let point = moreTabSortedProfilePoints.first {
                    basicSectionCard {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                            detailLabeledRow(label: "persistentModelID", value: "\(point.persistentModelID)")
                            detailLabeledRow(label: "timestamp", value: point.formattedTimestamp(for: activity))
                            detailLabeledRow(
                                label: "timestamp (UTC)",
                                value: point.timestamp.formatted(.iso8601)
                            )
                            detailLabeledRow(label: "depthMeters", value: String(format: "%.6f", point.depthMeters))
                            detailLabeledRow(
                                label: "temperatureCelsius",
                                value: point.temperatureCelsius.map { String(format: "%.6f", $0) } ?? "nil"
                            )
                            detailLabeledRow(
                                label: "ascentRateMetersPerSecond",
                                value: point.ascentRateMetersPerSecond.map { String(format: "%.8f", $0) } ?? "nil"
                            )
                            detailLabeledRow(
                                label: "ndlSeconds",
                                value: point.ndlSeconds.map(String.init) ?? "nil"
                            )
                            detailLabeledRow(
                                label: "timeToSurfaceSeconds",
                                value: point.timeToSurfaceSeconds.map(String.init) ?? "nil"
                            )
                            detailLabeledRow(
                                label: "tankPressurePSI",
                                value: point.tankPressurePSI.map { String(format: "%.4f", $0) } ?? "nil"
                            )
                            detailLabeledRow(
                                label: "heartRateBPM",
                                value: point.heartRateBPM.map(String.init) ?? "nil"
                            )
                            detailLabeledRow(
                                label: "po2Bars",
                                value: point.po2Bars.map { String(format: "%.6f", $0) } ?? "nil"
                            )
                            detailLabeledRow(
                                label: "n2Load",
                                value: point.n2Load.map(String.init) ?? "nil"
                            )
                            detailLabeledRow(
                                label: "cnsLoad",
                                value: point.cnsLoad.map(String.init) ?? "nil"
                            )
                            detailLabeledRow(
                                label: "diveActivityID",
                                value: point.diveActivityID?.uuidString ?? "nil"
                            )
                        }
                    }
                } else {
                    basicSectionCard {
                        Text("No profile points.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.Colors.tabUnselected)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(AppTheme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var detailsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
                detailsSectionHeader("Source & import")
                basicSectionCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        detailLabeledRow(label: "Source", value: activity.source.rawValue)
                        if let sid = activity.sourceDiveId, !sid.isEmpty {
                            detailLabeledRow(label: "Source ID", value: sid)
                        }
                        if let ver = activity.rawImportVersion, !ver.isEmpty {
                            detailLabeledRow(label: "Import / format", value: ver)
                        }
                        detailLabeledRow(label: "Profile samples", value: "\(activity.profilePoints.count)")
                        if let coord = activity.entryCoordinate {
                            detailLabeledRow(
                                label: "GPS (first fix)",
                                value: String(format: "%.5f°, %.5f°", coord.latitude, coord.longitude)
                            )
                        } else {
                            detailLabeledRow(label: "GPS", value: "—")
                        }
                    }
                }

                detailsSectionHeader("Gas")
                basicSectionCard {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                        detailLabeledRow(label: "Gas", value: activity.gasDetailsGasTypeLine)
                        detailLabeledRow(label: "O₂ mix", value: activity.gasDetailsOxygenMixLine)
                        detailLabeledRow(label: "Tank type", value: activity.gasDetailsTankTypeLine())
                        detailLabeledRow(
                            label: "Volume",
                            value: activity.gasDetailsTankVolumeLine(displayUnits: diveDisplayUnitSystem)
                        )
                        detailLabeledRow(
                            label: "Beginning pressure",
                            value: activity.gasDetailsBeginningPressureLine(displayUnits: diveDisplayUnitSystem)
                        )
                        detailLabeledRow(
                            label: "Ending pressure",
                            value: activity.gasDetailsEndingPressureLine(displayUnits: diveDisplayUnitSystem)
                        )
                    }
                }

                detailsSectionHeader("Buddies")
                basicSectionCard {
                    if activity.buddies.isEmpty {
                        Text("No buddies tagged.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.Colors.tabUnselected)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: AppTheme.Spacing.lg) {
                                ForEach(activity.buddies, id: \.id) { tag in
                                    let sources: DiveBuddyAvatarChipSources = {
                                        if let buddy = tag.buddy {
                                            return DiveBuddyAvatarChipPresentation.sources(for: buddy)
                                        }
                                        return DiveBuddyAvatarChipPresentation.sources(profilePhoto: nil)
                                    }()
                                    DiveActivityBuddyAvatarChip(
                                        displayName: tag.displayName,
                                        profilePhoto: sources.localProfilePhoto,
                                        photoURL: sources.photoURL,
                                        showsGoDiveUserPin: tag.buddy.map(DiveBuddyFriendLinkPresentation.isLinkedFriend) ?? false
                                    )
                                }
                            }
                            .padding(.vertical, AppTheme.Spacing.sm)
                        }
                    }
                }

                detailsSectionHeader("Notes")
                notesEditorBox
            }
            .padding(AppTheme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var notesEditorActiveMention: GoDiveMentionPresentation.ActiveMention? {
        GoDiveMentionPresentation.activeMention(
            in: activity.notes ?? "",
            utf16Caret: ((activity.notes ?? "") as NSString).length,
            friends: notesMentionFriends
        )
    }

    private var notesEditorMentionSuggestions: [GoDiveFriendGraphService.FriendEdge] {
        guard let active = notesEditorActiveMention else { return [] }
        return GoDiveMentionPresentation.matchingFriends(
            query: active.query,
            friends: notesMentionFriends
        )
    }

    private var notesEditorBox: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            if let active = notesEditorActiveMention, !notesEditorMentionSuggestions.isEmpty {
                GoDiveMentionAutocompleteList(friends: notesEditorMentionSuggestions) { friend in
                    insertNotesMention(friend, active: active)
                }
            }

            Group {
                if isNotesFieldFocused {
                    TextEditor(text: notesBinding)
                        .font(.body)
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.visible)
                        .focused($isNotesFieldFocused)
                } else {
                    // Colored @mentions while reading; tap to edit.
                    ScrollView {
                        GoDiveMentionText(
                            text: (activity.notes?.isEmpty == false) ? (activity.notes ?? "") : " ",
                            knownDisplayNames: GoDiveMentionPresentation.knownDisplayNames(
                                taggedBuddyNames: activity.buddies.compactMap { $0.buddy?.displayName },
                                friendNames: notesMentionFriends.map(\.displayName)
                            )
                        )
                        .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
                    }
                    .scrollIndicators(.visible)
                    .contentShape(Rectangle())
                    .onTapGesture { isNotesFieldFocused = true }
                }
            }
            .padding(AppTheme.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
            .background(AppTheme.Colors.surfaceMuted.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(AppTheme.Colors.tabUnselected.opacity(0.22), lineWidth: 1)
            }
        }
        .onAppear {
            clampNotesToLimitIfNeeded()
        }
        .task {
            notesMentionFriends = (try? await GoDiveFriendGraphService.listFriendEdges()) ?? []
        }
        .onChange(of: isNotesFieldFocused) { _, focused in
            guard !focused else { return }
            persistNotesTrimmedIfNeeded()
        }
    }

    private func insertNotesMention(
        _ friend: GoDiveFriendGraphService.FriendEdge,
        active: GoDiveMentionPresentation.ActiveMention
    ) {
        let current = activity.notes ?? ""
        let insertion = GoDiveMentionPresentation.insertMention(
            displayName: friend.displayName,
            into: current,
            active: active
        )
        let draft = DiveNotesValidation.draftNotes(insertion.text)
        activity.notes = draft.isEmpty ? nil : draft
    }

    private func clampNotesToLimitIfNeeded() {
        guard let notes = activity.notes else { return }
        guard notes.count > DetailNotes.maxCharacterCount else { return }
        activity.notes = DiveNotesValidation.draftNotes(notes)
    }

    private func persistNotesTrimmedIfNeeded() {
        let notes = GoDiveInputSanitization.sanitizedNotes(activity.notes ?? "")
        activity.notes = notes
        GoDiveNotesMentionTagging.tagMentionedFriends(
            inNotes: notes ?? "",
            friends: notesMentionFriends,
            on: activity,
            owner: accountSession.currentProfile,
            modelContext: modelContext
        )
        try? modelContext.save()
    }

    private var notesBinding: Binding<String> {
        Binding(
            get: {
                activity.notes ?? ""
            },
            set: { newValue in
                let draft = DiveNotesValidation.draftNotes(newValue)
                activity.notes = draft.isEmpty ? nil : draft
            }
        )
    }

    private func detailLabeledRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(AppTheme.Colors.tabUnselected)
            Text(value)
                .font(.body)
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailsSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.tabUnselected)
    }

    private func placeholderContent(title: String) -> some View {
        VStack {
            Spacer()
            Text("\(title) content coming next")
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.tabUnselected)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var overviewMapCoordinate: DiveCoordinate? {
        activity.resolvedMapCoordinate(catalogSites: catalogSitesForMapResolution)
    }

    /// Remounts **`DiveLocationMapView`** when dive or resolved coordinate changes (MapKit annotation refresh).
    private var overviewMapViewIdentity: String {
        DiveLocationMapPresentation.mapViewIdentity(
            activityID: activity.id,
            coordinate: overviewMapCoordinate
        )
    }

    private var tankCollapsedSummary: some View {
        DiveActivityTankCollapsedSummary(
            dateText: activity.formattedStartDateOnly(),
            titleText: "Tank & gas",
            diveNumberText: activity.diveNumberPlainLabel,
            startPressureText: shortPressureChip(activity.tankPressureStartPSI),
            endPressureText: shortPressureChip(activity.tankPressureEndPSI)
        )
    }

    private var selectedMediaTaggedSpecies: [MarineLife] {
        guard let media = DiveActivityMediaPresentation.selectedMedia(
            selectedID: selectedDiveMediaPhotoID,
            in: derivedDiveData.sortedMediaItems
        ) else { return [] }
        return MarineLifeMediaTagPresentation.resolvedTaggedSpecies(
            mediaPhotoID: media.id,
            sightings: activity.marineLifeSightings,
            catalog: marineLifeCatalog
        )
    }

    private var selectedMediaTaggedBuddies: [DiveBuddy] {
        guard let media = DiveActivityMediaPresentation.selectedMedia(
            selectedID: selectedDiveMediaPhotoID,
            in: derivedDiveData.sortedMediaItems
        ) else { return [] }
        return DiveMediaBuddyTagPresentation.resolvedTaggedBuddies(
            mediaPhotoID: media.id,
            tags: activity.mediaBuddyTags
        )
    }

    private func photosOverviewPanelContent(layoutHeight: CGFloat) -> some View {
        let hasMedia = !derivedDiveData.sortedMediaItems.isEmpty
        // Chrome stays visible with no media so the empty sheet matches the populated layout;
        // tagging actions below still require a selected media target.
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
        return DiveActivityPhotosPanelContent(
            mediaItems: derivedDiveData.sortedMediaItems,
            selectedMediaID: $selectedDiveMediaPhotoID,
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
            featuredMediaID: DiveActivityMediaPresentation.featuredPhotoID(on: activity),
            onToggleFeatured: { toggleFeaturedMedia($0) },
            onUserSelectMedia: { media in
                CrashBreadcrumbTrail.noteAction("carouselSelect \(media.id.uuidString.prefix(8))")
                recordDiveOverviewBreadcrumb()
            },
            taggedSpecies: taggedSpecies,
            taggedBuddies: taggedBuddies,
            ownerProfileID: activity.ownerProfileID,
            diveNumberChip: DiveActivityOverviewPresentation.diveNumberChipLabel(
                diveNumber: activity.diveNumber,
                diveNumberExplicitlyNone: activity.diveNumberExplicitlyNone
            ),
            siteTitle: overviewSiteHeaderTitle,
            linkedCatalogSiteID: linkedCatalogSiteID,
            onOpenLinkedSite: openLinkedDiveSiteOverview,
            onEditActivityName: presentActivitySiteEditor,
            regionCountryLine: overviewMapHeaderRegionCountryLine,
            dateDashTimeLine: DiveActivityOverviewPresentation.startDateDashTimeLine(
                startTime: activity.startTime,
                timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds
            ),
            mediaPickerItems: $diveMediaPickerItems,
            isImportInProgress: mediaImportOverlay.isBlocking,
            onDeleteSelectedMedia: { deleteSelectedMedia() },
            onOpenCamera: beginCameraCapture,
            onAutoScanMedia: { Task { await rescanLibraryMediaForActivity() } }
        )
        .animation(nil, value: overviewSheetDetent)
        .accessibilityIdentifier(mediaPanelAccessibilityIdentifier)
    }

    private var mediaPanelAccessibilityIdentifier: String {
        switch overviewSheetDetent {
        case .large:
            "DiveOverview.MediaPanel.Large"
        case .minimized:
            "DiveOverview.MediaPanel.Minimized"
        }
    }

    private func deleteSelectedMedia() {
        guard let media = DiveActivityMediaPresentation.selectedMedia(
            selectedID: selectedDiveMediaPhotoID,
            in: derivedDiveData.sortedMediaItems
        ) else { return }
        CrashBreadcrumbTrail.noteAction("deleteMedia \(media.id.uuidString.prefix(8))")
        let nextID = DiveActivityMediaPresentation.selectedPhotoIDAfterRemoving(
            mediaID: media.id,
            selectedID: selectedDiveMediaPhotoID,
            orderedIDs: derivedDiveData.sortedMediaItems.map(\.id)
        )
        try? DiveActivityMediaStorage.removeMedia(
            media,
            from: activity,
            owner: accountSession.currentProfile ?? activity.owner,
            modelContext: modelContext
        )
        selectedDiveMediaPhotoID = nextID
        recordDiveOverviewBreadcrumb()
    }

    /// Sets the tapped media as the featured logbook preview, or reverts to the default (oldest) when it is
    /// already the explicitly featured item.
    private func toggleFeaturedMedia(_ media: DiveMediaPhoto) {
        let resolvedFeaturedID = DiveActivityMediaPresentation.featuredPhotoID(on: activity)
        let newValue: UUID? = resolvedFeaturedID == media.id ? nil : media.id
        CrashBreadcrumbTrail.noteAction(
            newValue == nil
                ? "featuredStarClear \(media.id.uuidString.prefix(8))"
                : "featuredStarSet \(media.id.uuidString.prefix(8))"
        )
        try? DiveActivityMediaStorage.setFeaturedMedia(
            newValue,
            on: activity,
            modelContext: modelContext
        )
        recordDiveOverviewBreadcrumb()
    }

    private func tagMarineLifeFromSelectedMedia() {
        CrashBreadcrumbTrail.noteAction("openTagMarineLife")
        guard let media = DiveActivityMediaPresentation.selectedMedia(
            selectedID: selectedDiveMediaPhotoID,
            in: derivedDiveData.sortedMediaItems
        ) else { return }
        tagMarineLifeFromMedia(media)
    }

    private func tagBuddiesFromSelectedMedia() {
        CrashBreadcrumbTrail.noteAction("openTagBuddy")
        guard let media = DiveActivityMediaPresentation.selectedMedia(
            selectedID: selectedDiveMediaPhotoID,
            in: derivedDiveData.sortedMediaItems
        ) else { return }
        tagBuddiesFromMedia(media)
    }

    private func identifyFishFromSelectedMedia() {
        CrashBreadcrumbTrail.noteAction("openFishialIdentify")
        guard let media = DiveActivityMediaPresentation.selectedMedia(
            selectedID: selectedDiveMediaPhotoID,
            in: derivedDiveData.sortedMediaItems
        ) else { return }
        fishialIdentifyMediaID = media.id
        CrashBreadcrumbTrail.noteSheet("fishialIdentify")
    }

    @MainActor
    private func importDiveMediaPickerItems(_ items: [PhotosPickerItem]) async {
        CrashBreadcrumbTrail.noteAction("uploadMedia count=\(items.count)")
        let total = items.count
        withAnimation(.easeInOut(duration: 0.15)) {
            mediaImportOverlay = .importing(completed: 0, total: total, stage: "Preparing…")
        }
        await Task.yield()

        let outcome = await DiveActivityMediaBatchImport.importPickerItems(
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
            diveMediaPickerItems = []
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
        diveMediaPickerItems = []
        if let lastAddedID = outcome.lastAddedMediaID {
            selectedDiveMediaPhotoID = lastAddedID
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
            try DiveActivityMediaStorage.addLibraryReference(
                localIdentifier: saved.localIdentifier,
                mediaKind: saved.mediaKind,
                capturedAt: saved.capturedAt,
                to: activity,
                modelContext: modelContext
            )
        }
        if let mediaID {
            selectedDiveMediaPhotoID = mediaID
        }
    }

    /// Adds Photos items captured during this dive. Media already linked stays linked.
    @MainActor
    private func rescanLibraryMediaForActivity() async {
        guard let ownerID = activity.ownerProfileID ?? accountSession.currentProfile?.id else {
            mediaImportOverlay = .failed(ActivityMediaAddMenuPresentation.missingOwnerFailureMessage)
            return
        }
        await ActivityMediaManualAddCoordinator.runAutoScan(apply: { mediaImportOverlay = $0 }) {
            await DiveLibraryMediaAutoAttach.attachMatchingLibraryMedia(
                for: activity,
                ownerProfileID: ownerID,
                modelContext: modelContext,
                requiresAutoUploadSetting: false
            )
        }
    }

    private var tankPanelContent: some View {
        return VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            if overviewSheetDetent != .minimized {
                diveIdentityOverviewHeader
            }

            DiveActivityEditableSectionsView(
                activity: activity,
                tab: .tank,
                panelDetent: overviewSheetDetent,
                displayUnits: diveDisplayUnitSystem,
                profileGasStats: derivedDiveData.profileGasStats,
                onEditSection: { section in
                    editingSectionContext = DiveActivitySectionEditContext(
                        sectionID: section.id,
                        tab: .tank,
                        panelDetent: overviewSheetDetent
                    )
                },
                onManageEquipment: { showsAddEquipmentSheet = true },
                onManageBuddies: { showsBuddiesEditSheet = true }
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addableEquipmentForSheet: [EquipmentItem] {
        guard let ownerID = accountSession.currentProfile?.id ?? activity.ownerProfileID else { return [] }
        return (
            try? DiveActivityEquipmentAssociation.addableEquipment(
                for: activity,
                ownerProfileID: ownerID,
                modelContext: modelContext
            )
        ) ?? []
    }

    private var equipmentLinkErrorBinding: Binding<Bool> {
        Binding(
            get: { equipmentLinkErrorMessage != nil },
            set: { if !$0 { equipmentLinkErrorMessage = nil } }
        )
    }

    private func linkEquipmentToDive(_ item: EquipmentItem) {
        do {
            try DiveActivityEquipmentAssociation.link(item, to: activity, modelContext: modelContext)
            try modelContext.save()
        } catch {
            equipmentLinkErrorMessage = error.localizedDescription
        }
    }

    private var diveIdentityOverviewHeader: some View {
        DiveActivityMapOverviewHeader(
            diveNumberChip: DiveActivityOverviewPresentation.diveNumberChipLabel(
                diveNumber: activity.diveNumber,
                diveNumberExplicitlyNone: activity.diveNumberExplicitlyNone
            ),
            siteTitle: overviewSiteHeaderTitle,
            linkedCatalogSiteID: linkedCatalogSiteID,
            onOpenLinkedSite: openLinkedDiveSiteOverview,
            onEditActivityName: presentActivitySiteEditor,
            regionCountryLine: overviewMapHeaderRegionCountryLine,
            dateDashTimeLine: DiveActivityOverviewPresentation.startDateDashTimeLine(
                startTime: activity.startTime,
                timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds
            ),
            sharedFromLine: ActivityShareInviteMapping.sharedFromLine(
                displayName: activity.sharedFromDisplayName
            )
        )
    }

    private func shortPressureChip(_ psi: Double?) -> String {
        guard let psi else { return "—" }
        let line = DiveQuantityFormatting.cylinderPressure(fromPSI: psi, system: diveDisplayUnitSystem)
        return line == "—" ? "—" : line
    }

    private var overviewSiteHeaderTitle: String {
        DiveActivityOverviewPresentation.siteHeaderTitle(
            siteName: activity.resolvedSiteName,
            fallback: DiveActivityOverviewPresentation.untitledActivityTitle(
                kind: .dive,
                startTime: activity.startTime,
                timeZoneOffsetSeconds: activity.timeZoneOffsetSeconds
            )
        )
    }

    private var linkedCatalogSiteID: UUID? {
        activity.diveSiteID
    }

    private func openLinkedDiveSiteOverview() {
        guard let siteID = linkedCatalogSiteID else { return }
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
            await OntologySiteReportContributionSync.syncAfterDivePersisted(
                dive: persisted,
                modelContext: context
            )
        }
    }

    private var overviewCollapsedSummary: some View {
        DiveActivityOverviewCollapsedSummary(
            dateText: activity.formattedStartDateOnly(),
            titleText: overviewSiteHeaderTitle,
            linkedCatalogSiteID: linkedCatalogSiteID,
            onOpenLinkedSite: openLinkedDiveSiteOverview,
            onEditActivityName: presentActivitySiteEditor,
            diveNumberText: activity.diveNumberPlainLabel,
            maxDepthText: formatDepth(activity.maxDepthMeters),
            durationText: "\(activity.durationMinutes) min",
            sharedFromLine: ActivityShareInviteMapping.sharedFromLine(
                displayName: activity.sharedFromDisplayName
            )
        )
    }

    private var overviewMapHeaderRegionCountryLine: String? {
        DiveActivityOverviewPresentation.mapHeaderRegionCountryLine(
            diveSite: activity.resolvedLinkedSite,
            locationName: activity.locationName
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
                        dive: activity,
                        ownerProfileID: accountSession.currentProfile?.id,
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

    private func overviewBottomPanelContent() -> some View {
        diveMapOverviewPanelContent
    }

    private var diveMapOverviewPanelContent: some View {
        DiveActivityMapOverviewPanelContent(
            activity: activity,
            overviewSheetDetent: $overviewSheetDetent,
            mapCoordinate: activity.resolvedMapCoordinate(catalogSites: catalogSitesForMapResolution),
            profileGasStats: derivedDiveData.profileGasStats,
            siteTitle: overviewSiteHeaderTitle,
            linkedCatalogSiteID: linkedCatalogSiteID,
            onOpenLinkedSite: openLinkedDiveSiteOverview,
            onEditActivityName: presentActivitySiteEditor,
            regionCountryLine: overviewMapHeaderRegionCountryLine,
            onEditSection: { section in
                editingSectionContext = DiveActivitySectionEditContext(
                    sectionID: section.id,
                    tab: .map,
                    panelDetent: overviewSheetDetent
                )
            },
            onManageEquipment: { showsAddEquipmentSheet = true },
            onManageBuddies: { showsBuddiesEditSheet = true },
            onManageMarineLife: { showsMarineLifeTagSheet = true },
            onEditNotes: { showsMapNotesEditSheet = true },
            onAddTags: { showsTagsEditSheet = true },
            canAddTags: accountSession.currentProfile?.id != nil,
            opensCommentsOnAppear: opensCommentsOnAppear && !didConsumeOpenCommentsOnAppear,
            onOpenCommentsOnAppearConsumed: { didConsumeOpenCommentsOnAppear = true }
        )
    }

    private var depthChartMediaPreviewPresented: Binding<Bool> {
        Binding(
            get: { depthChartPreviewMediaID != nil },
            set: { if !$0 { depthChartPreviewMediaID = nil } }
        )
    }

    private var depthChartFullscreenLinkedMediaItems: [TripDetailLinkedMediaItem] {
        TripDetailMediaPresentation.linkedMediaItems(from: [activity])
    }

    private var depthChartFullscreenTimeZoneOffsetByMediaID: [UUID: Int?] {
        TripDetailMediaPresentation.timeZoneOffsetByMediaID(
            from: [activity],
            itemIDs: depthChartFullscreenLinkedMediaItems
        )
    }

    private var mediaCaptureContextsByID: [UUID: DiveMediaCaptureContext] {
        derivedDiveData.mediaCaptureContextsByID
    }

    private var marineLifeTagSheetPresented: Binding<Bool> {
        Binding(
            get: { marineLifeTagMediaID != nil },
            set: { isPresented in
                if !isPresented {
                    marineLifeTagMediaID = nil
                    CrashBreadcrumbTrail.noteSheet(nil)
                }
            }
        )
    }

    private var marineLifeTagTargetMedia: DiveMediaPhoto? {
        guard let marineLifeTagMediaID else { return nil }
        return derivedDiveData.mediaPhotosByID[marineLifeTagMediaID]
    }

    private func tagMarineLifeFromMedia(_ media: DiveMediaPhoto) {
        marineLifeTagMediaID = media.id
        CrashBreadcrumbTrail.noteSheet("tagMarineLife")
    }

    private var fishialIdentifySheetPresented: Binding<Bool> {
        Binding(
            get: { fishialIdentifyMediaID != nil },
            set: { isPresented in
                if !isPresented {
                    fishialIdentifyMediaID = nil
                    CrashBreadcrumbTrail.noteSheet(nil)
                }
            }
        )
    }

    private var fishialIdentifyTargetMedia: DiveMediaPhoto? {
        guard let fishialIdentifyMediaID else { return nil }
        return derivedDiveData.mediaPhotosByID[fishialIdentifyMediaID]
    }

    private var buddyTagSheetPresented: Binding<Bool> {
        Binding(
            get: { buddyTagMediaID != nil },
            set: { isPresented in
                if !isPresented {
                    buddyTagMediaID = nil
                    CrashBreadcrumbTrail.noteSheet(nil)
                }
            }
        )
    }

    private var buddyTagTargetMedia: DiveMediaPhoto? {
        guard let buddyTagMediaID else { return nil }
        return derivedDiveData.mediaPhotosByID[buddyTagMediaID]
    }

    private func tagBuddiesFromMedia(_ media: DiveMediaPhoto) {
        buddyTagMediaID = media.id
        CrashBreadcrumbTrail.noteSheet("tagBuddy")
    }

    private var depthProfileMediaPhotosByID: [UUID: DiveMediaPhoto] {
        derivedDiveData.mediaPhotosByID
    }

    private func basicSectionCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(AppTheme.Spacing.md)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(AppTheme.Colors.surfaceElevated)
            }
    }

    private func formatDepth(_ meters: Double) -> String {
        DiveQuantityFormatting.depth(meters: meters, system: diveDisplayUnitSystem)
    }

}

@MainActor
private func viewSingleActivityPreview() -> some View {
    let schema = Schema([
        DiveActivity.self,
        DiveBuddy.self,
        DiveBuddyTag.self,
        ActivityTag.self,
        DiveProfilePoint.self,
        DiveSite.self,
    ])
    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [configuration])
    let sampleActivity = DiveActivity(
        source: .manual,
        sourceDiveId: "preview-dive",
        startTime: .now,
        durationMinutes: 42,
        maxDepthMeters: 18.3,
        averageDepthMeters: 12.0,
        bottomTimeSeconds: 2100,
        surfaceIntervalSeconds: 3600,
        diveNumber: 44,
        waterTempAvgCelsius: 27.3,
        waterTempMaxCelsius: 28.0,
        waterTempMinCelsius: 26.0,
        siteName: "Salt Pier",
        locationName: "Bonaire",
        entryCoordinate: DiveCoordinate(latitude: 12.08316, longitude: -68.28330),
        notes: "Day Two Dive Five. Night dive at Salt Pier from MacDive XML sample.\n\nTarpon under the pier, octopus on the east piling. Jamie spotted a frogfish near the ladder.",
        tankMaterial: "aluminum",
        tankVolumeDescription: "11.1 L",
        tankPressureStartPSI: 2999.6,
        tankPressureEndPSI: 752.4,
        rawImportVersion: "preview"
    )
    let previewDepths: [Double] = [1, 6, 14, 18.3, 18, 12, 5, 1]
    for (i, depth) in previewDepths.enumerated() {
        let t = sampleActivity.startTime.addingTimeInterval(TimeInterval(i * 4 * 60))
        sampleActivity.profilePoints.append(DiveProfilePoint(timestamp: t, depthMeters: depth))
    }
    let previewContext = ModelContext(container)
    previewContext.insert(sampleActivity)
    DiveProfilePointStore.insertStagedPointsAndSyncTrack(for: sampleActivity, into: previewContext)
    try! previewContext.save()

    return NavigationStack {
        ViewSingleActivity(activity: sampleActivity)
    }
    .modelContainer(container)
}

#Preview {
    MainActor.assumeIsolated {
        viewSingleActivityPreview()
    }
}
