import PhotosUI
import SwiftUI

/// Full-bleed **Media** tab hero — one photo or video at a time; horizontal paging.
struct ActivityMediaBackgroundView<Media: PhotoLibraryMediaRow>: View {
    private struct MediaSelectionSignature: Equatable {
        var count: Int
        var firstID: UUID?
        var lastID: UUID?
    }

    @Environment(\.displayScale) private var displayScale
    @Environment(\.diveDisplayUnitSystem) private var diveDisplayUnitSystem

    let mediaItems: [Media]
    @Binding var selectedMediaID: UUID?
    var timeZoneOffsetSeconds: Int?
    var mediaCaptureContextsByID: [UUID: DiveMediaCaptureContext] = [:]
    var sheetDetent: DiveActivityOverviewDetent = .large
    /// Continuous panel height fraction while dragging the grabber (resting detent fraction when idle).
    var sheetHeightFraction: CGFloat = DiveActivityOverviewPanelMetrics.referenceLargeHeightFraction
    var layoutHeight: CGFloat = 0
    var screenWidth: CGFloat = 0
    var topSafeAreaInset: CGFloat = 0
    var topObstructionHeight: CGFloat = 0
    var bottomSafeInset: CGFloat = 0
    var isLandscape: Bool = false
    var isMediaTabSelected: Bool = true
    var presentationEpoch: Int = 0
    /// Deep-link target (Home / logbook) — keeps the tapped photo selected while the pager hydrates.
    var deepLinkMediaID: UUID? = nil
    var onTagMarineLife: ((Media) -> Void)?
    var marineLifeSightings: [SightingInstance] = []
    /// Top padding so the marine-life fish control sits below the dive tab bar (see **`marineLifeTagButtonTopPadding`**).
    var marineLifeTagTopPadding: CGFloat = 0
    let bottomContentMargin: CGFloat
    /// Lifts the capture-date oval above the overview sheet when the hero is full-bleed.
    var captureOverlayBottomInset: CGFloat = 0
    /// Empty-hero **Upload Media** CTA — same add menu as the overview sheet **+**.
    @Binding var mediaPickerItems: [PhotosPickerItem]
    var isImportInProgress = false
    var onOpenCamera: () -> Void = {}
    var onAutoScanMedia: () -> Void = {}
    var hasTaggedBuddiesOnSelectedMedia = false
    var hasTaggedMarineLifeOnSelectedMedia = false
    var isSelectedMediaFeatured = false
    var onToggleFeatured: (() -> Void)?
    var onToggleMarineLifeTags: (() -> Void)?
    var onToggleBuddyTags: (() -> Void)?

    @State private var pagerScrollReaffirmToken = 0
    @State private var pagerLayoutReaffirmTask: Task<Void, Never>?
    @State private var isPlaybackPausedByUser = false
    @State private var showsPlaybackChrome = true
    @State private var landscapePinchSession = MediaMomentaryPinchZoomSession()
    @State private var isLandscapePinchActive = false
    @State private var isLandscapeZoomHeld = false

    private var showsMarineLifeTagButton: Bool {
        onTagMarineLife != nil
            && DiveActivityMediaPresentation.showsMarineLifeTagOnHero(for: sheetDetent)
    }

    private var showsBackgroundMedia: Bool {
        DiveActivityMediaPresentation.showsBackgroundPhotos(for: sheetDetent)
    }

    private var mediaHeroFullBleedProgress: CGFloat {
        DiveActivityMediaHeroPresentation.resolvedFitFillProgress(
            sheetHeightFraction: sheetHeightFraction,
            layoutHeight: layoutHeight,
            screenWidth: screenWidth,
            isLandscape: isLandscape,
            topSafeInset: topSafeAreaInset,
            bottomSafeInset: bottomSafeInset
        )
    }

    private func mediaHeroBandRect(viewportSize: CGSize) -> CGRect {
        DiveActivityMediaHeroPresentation.heroBandRect(
            viewportSize: viewportSize,
            layoutHeight: layoutHeight,
            sheetHeightFraction: sheetHeightFraction,
            bottomSafeInset: bottomSafeInset,
            topObstructionHeight: topObstructionHeight
        )
    }

    private var shouldPlayBackgroundVideo: Bool {
        DiveActivityMediaPresentation.shouldPlayBackgroundVideo(
            isMediaTabSelected: isMediaTabSelected,
            detent: sheetDetent
        )
    }

    private var showsLandscapeGridStyleChrome: Bool {
        DiveActivityMediaPresentation.showsLandscapeGridStyleMediaChrome(
            isLandscape: isLandscape,
            hasMedia: !mediaItems.isEmpty
        )
    }

    private var selectedMedia: Media? {
        DiveActivityMediaPresentation.selectedMedia(selectedID: selectedMediaID, in: mediaItems)
    }

    var body: some View {
        ZStack {
            AppTheme.Colors.screenBackgroundGradient
                .ignoresSafeArea()

            if showsBackgroundMedia {
                if mediaItems.isEmpty {
                    emptyState
                } else {
                    landscapeMediaPager
                }
            }

            if showsLandscapeGridStyleChrome, isMediaTabSelected {
                landscapeGridStyleChromeOverlay
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preference(
            key: LandscapeMediaNavigationMenuVisibilityKey.self,
            value: DiveActivityMediaPresentation.showsLandscapeMediaNavigationMenu(
                isLandscape: isLandscape,
                isMediaTabSelected: isMediaTabSelected,
                showsPlaybackChrome: showsPlaybackChrome
            )
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(backgroundAccessibilityLabel)
        .accessibilityIdentifier("DiveActivity.MediaBackground")
        .onAppear { syncSelectionToMedia() }
        .onChange(of: mediaIDsSignature) { _, _ in
            syncSelectionToMedia()
        }
        .onChange(of: isMediaTabSelected) { _, isSelected in
            guard isSelected else { return }
            syncSelectionToMedia()
            reaffirmPagerSelectionIfNeeded(forceScrollReaffirm: true)
        }
        .onChange(of: presentationEpoch) { _, _ in
            reaffirmPagerSelectionIfNeeded(forceScrollReaffirm: true)
        }
        .onChange(of: shouldPlayBackgroundVideo) { wasPlaying, isPlaying in
            guard !wasPlaying, isPlaying else { return }
            reaffirmPagerSelectionIfNeeded(forceScrollReaffirm: true)
        }
        .onChange(of: mediaIDsSignature) { oldSignature, newSignature in
            guard isMediaTabSelected else { return }
            guard oldSignature.count == 0, newSignature.count > 0 else { return }
            syncSelectionToMedia()
            reaffirmPagerSelectionIfNeeded(forceScrollReaffirm: true)
        }
        .onChange(of: bottomContentMargin) { _, _ in
            schedulePagerLayoutReaffirm()
        }
        .onDisappear {
            pagerLayoutReaffirmTask?.cancel()
            pagerLayoutReaffirmTask = nil
        }
        .onChange(of: selectedMediaID) { _, _ in
            isPlaybackPausedByUser = false
            showsPlaybackChrome = true
        }
    }

    private var mediaIDsSignature: MediaSelectionSignature {
        MediaSelectionSignature(
            count: mediaItems.count,
            firstID: mediaItems.first?.id,
            lastID: mediaItems.last?.id
        )
    }

    private var landscapeMediaPager: some View {
        mediaPager
    }

    private var mediaPager: some View {
        GeometryReader { geometry in
            let viewportSize = geometry.size
            let heroBand = mediaHeroBandRect(viewportSize: viewportSize)
            let heroProgress = mediaHeroFullBleedProgress
            let showsGridChrome = showsLandscapeGridStyleChrome
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(mediaItems, id: \.id) { item in
                            let zoomEnabled = showsGridChrome
                                && isMediaTabSelected
                                && selectedMediaID == item.id
                            ActivityMediaItemView(
                                media: item,
                                timeZoneOffsetSeconds: timeZoneOffsetSeconds,
                                captureContext: mediaCaptureContextsByID[item.id],
                                showsCaptureDateOverlay: DiveActivityMediaPresentation.showsCaptureDateOnHero(
                                    for: sheetDetent
                                ) && !showsGridChrome,
                                usesLiquidGlassCaptureOverlay:
                                    DiveActivityMediaPresentation.usesLiquidGlassCaptureOverlayOnHero(
                                        for: sheetDetent
                                    ) && !showsGridChrome,
                                captureOverlayBottomInset: captureOverlayBottomInset,
                                showsMarineLifeTagButton: showsMarineLifeTagButton
                                    && selectedMediaID == item.id,
                                marineLifeTagIsActive: MarineLifeMediaTagPresentation.hasTaggedSpeciesOnMedia(
                                    mediaPhotoID: item.id,
                                    sightings: marineLifeSightings
                                ),
                                marineLifeTagTopInset: marineLifeTagTopPadding,
                                onTagMarineLife: showsMarineLifeTagButton
                                    && selectedMediaID == item.id
                                    ? { onTagMarineLife?(item) }
                                    : nil,
                            isVideoPlaybackActive: shouldPlayBackgroundVideo && selectedMediaID == item.id,
                            loopsVideoPlayback: shouldPlayBackgroundVideo,
                            videoPlaybackEpoch: presentationEpoch,
                            heroFitFillProgress: heroProgress,
                            heroBandRect: heroBand,
                            enablesHoldToPauseGesture: !showsGridChrome,
                            isPausedByUserHoldFromParent: showsGridChrome
                                && isPlaybackPausedByUser
                                && selectedMediaID == item.id
                        )
                            .allowsHitTesting(!zoomEnabled)
                            .containerRelativeFrame(.horizontal, count: 1, span: 1, spacing: 0)
                            .frame(height: viewportSize.height)
                            .background(Color.black)
                            .mediaMomentaryPinchZoom(
                                isEnabled: zoomEnabled,
                                session: landscapePinchSession,
                                onActiveChange: { isLandscapePinchActive = $0 },
                                onHeldChange: { isLandscapeZoomHeld = $0 },
                                onSingleTap: zoomEnabled ? { toggleLandscapePlaybackChrome() } : nil
                            )
                            .id(item.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollDisabled(
                    showsGridChrome
                        && isMediaTabSelected
                        && (isLandscapePinchActive || isLandscapeZoomHeld)
                )
                .scrollPosition(id: $selectedMediaID)
                .frame(width: viewportSize.width, height: viewportSize.height)
                .clipped()
                .ignoresSafeArea()
                .onAppear {
                    prefetchProgressiveNeighbors(screenPixelWidth: viewportSize.width * displayScale)
                }
                .onChange(of: selectedMediaID) { _, _ in
                    prefetchProgressiveNeighbors(screenPixelWidth: viewportSize.width * displayScale)
                }
                .onChange(of: pagerScrollReaffirmToken) { _, _ in
                    guard let selectedMediaID else { return }
                    proxy.scrollTo(selectedMediaID, anchor: .center)
                }
                .onChange(of: viewportSize) { oldSize, newSize in
                    guard DiveActivityMediaPresentation.shouldReaffirmPagerAfterViewportChange(
                        previousSize: oldSize,
                        newSize: newSize
                    ) else { return }
                    schedulePagerLayoutReaffirm()
                }
            }
        }
        .animation(.interactiveSpring(response: 0.38, dampingFraction: 0.86), value: sheetHeightFraction)
        .ignoresSafeArea()
        .padding(.bottom, bottomContentMargin)
        .accessibilityIdentifier("DiveActivity.MediaBackground.Pager")
    }

    private var landscapeGridStyleChromeOverlay: some View {
        GeometryReader { geometry in
            let chromeOpacity = LinkedMediaFullscreenPresentation.playbackChromeOpacity(
                dismissProgress: 0,
                showsPlaybackChrome: showsPlaybackChrome
            )
            let isSelectedVideo = selectedMedia?.resolvedMediaKind == .video
            let showsCenterPlayback = LinkedMediaFullscreenPresentation.showsCenterPlaybackControl(
                isVideo: isSelectedVideo,
                showsPlaybackChrome: showsPlaybackChrome
            )
            let captureLabels = landscapeCaptureTimestampLabels(for: selectedMedia)

            ZStack {
                let starTopInset = LinkedMediaFullscreenPresentation.topChromeRowOffset(
                    safeAreaTop: geometry.safeAreaInsets.top,
                    containerSize: geometry.size
                )

                TripDetailMediaGalleryOverlayControls(
                    bottomLeadingChrome: .captureTimestamp(
                        primaryLine: captureLabels?.primary
                            ?? DiveActivityMediaPresentation.captureDateUnknownMessage,
                        secondaryLine: captureLabels?.secondary
                    ),
                    isFeatured: isSelectedMediaFeatured,
                    showsMediaTagButtons: onToggleMarineLifeTags != nil && onToggleBuddyTags != nil,
                    hasBuddyTags: hasTaggedBuddiesOnSelectedMedia,
                    hasMarineLifeTags: hasTaggedMarineLifeOnSelectedMedia,
                    onToggleFeatured: onToggleFeatured,
                    onToggleMarineLife: onToggleMarineLifeTags,
                    onToggleBuddy: onToggleBuddyTags,
                    featuredStarPlacement: .topTrailing,
                    featuredStarTopInset: starTopInset,
                    featureToggleAccessibilityIdentifier: "DiveActivity.Media.Landscape.FeatureToggle",
                    openOnDiveAccessibilityIdentifier: "DiveActivity.Media.Landscape.OpenOnDive",
                    marineLifeAccessibilityIdentifier: "DiveActivity.Media.Landscape.MarineLifeTag",
                    buddyAccessibilityIdentifier: "DiveActivity.Media.Landscape.BuddyTag",
                    captureTimestampAccessibilityIdentifier: "DiveActivity.Media.Landscape.CaptureTimestamp"
                )
                .padding(.bottom, geometry.safeAreaInsets.bottom)
                .opacity(chromeOpacity)
                .allowsHitTesting(chromeOpacity > 0.2)

                if showsCenterPlayback {
                    LinkedMediaFullscreenCenterPlaybackControl(
                        isPaused: isPlaybackPausedByUser,
                        action: toggleLandscapePlaybackPausedByUser
                    )
                    .opacity(chromeOpacity)
                    .allowsHitTesting(chromeOpacity > 0.2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.18), value: showsPlaybackChrome)
        }
        .ignoresSafeArea()
        .accessibilityIdentifier("DiveActivity.Media.Landscape.Chrome")
    }

    private func landscapeCaptureTimestampLabels(
        for media: Media?
    ) -> (primary: String, secondary: String?)? {
        guard let media else { return nil }
        if let overlay = DiveActivityMediaPresentation.mediaPreviewCaptureOverlayLines(
            media: media,
            captureContext: mediaCaptureContextsByID[media.id],
            timeZoneOffsetSeconds: timeZoneOffsetSeconds,
            displayUnits: diveDisplayUnitSystem
        ) {
            return (overlay.dateTimeLine, overlay.divePositionLine)
        }
        return (
            DiveActivityMediaPresentation.formattedCapturedAtGallery(
                media,
                timeZoneOffsetSeconds: timeZoneOffsetSeconds
            ) ?? DiveActivityMediaPresentation.captureDateUnknownMessage,
            nil
        )
    }

    private func toggleLandscapePlaybackChrome() {
        showsPlaybackChrome.toggle()
    }

    private func toggleLandscapePlaybackPausedByUser() {
        guard selectedMedia?.resolvedMediaKind == .video else { return }
        isPlaybackPausedByUser.toggle()
        if !showsPlaybackChrome {
            showsPlaybackChrome = true
        }
    }

    private var emptyState: some View {
        Group {
            if DiveActivityMediaEmptyHeroPresentation.showsHeroGhostFrames(
                forHeightFraction: sheetHeightFraction
            ) {
                GeometryReader { geometry in
                    let resolvedLayoutHeight = layoutHeight > 0 ? layoutHeight : geometry.size.height
                    let band = DiveActivityMediaEmptyHeroPresentation.visibleHeroBand(
                        layoutHeight: resolvedLayoutHeight,
                        sheetHeightFraction: sheetHeightFraction,
                        bottomSafeInset: bottomSafeInset,
                        topObstructionHeight: topObstructionHeight
                    )
                    let midX = geometry.size.width / 2
                    let animationCenterY = DiveActivityMediaEmptyHeroPresentation.ghostFramesCenterY(
                        layoutHeight: resolvedLayoutHeight,
                        sheetHeightFraction: sheetHeightFraction,
                        bottomSafeInset: bottomSafeInset,
                        topObstructionHeight: topObstructionHeight
                    )
                    let animationHeight = max(
                        0,
                        band.height - DiveActivityMediaEmptyHeroPresentation.uploadMediaCTAReservedHeight(
                            forHeightFraction: sheetHeightFraction
                        )
                    )

                    ZStack {
                        MediaUploadEmptyGhostFramesAnimation(
                            containerWidth: geometry.size.width,
                            verticalOffset: 0,
                            contentScale: DiveActivityMediaEmptyHeroPresentation.ghostFramesScale(
                                forHeightFraction: sheetHeightFraction
                            )
                        )
                        .frame(width: geometry.size.width, height: animationHeight)
                        .position(x: midX, y: animationCenterY)

                        if DiveActivityMediaEmptyHeroPresentation.showsUploadMediaCTA(
                            forHeightFraction: sheetHeightFraction
                        ) {
                            emptyHeroUploadMediaCTA
                                .position(
                                    x: midX,
                                    y: DiveActivityMediaEmptyHeroPresentation.uploadMediaCTACenterY(
                                        layoutHeight: resolvedLayoutHeight,
                                        sheetHeightFraction: sheetHeightFraction,
                                        bottomSafeInset: bottomSafeInset,
                                        topObstructionHeight: topObstructionHeight
                                    )
                                )
                        }
                    }
                }
                .accessibilityIdentifier("DiveActivity.MediaBackground.EmptyAnimation")
            }
        }
        .accessibilityIdentifier("DiveActivity.MediaBackground.Empty")
    }

    private var emptyHeroUploadMediaCTA: some View {
        ActivityMediaAddMenuButton(
            mediaPickerItems: $mediaPickerItems,
            isImportInProgress: isImportInProgress,
            onOpenCamera: onOpenCamera,
            onAutoScan: onAutoScanMedia,
            usesGlassChrome: true,
            accessibilityLabel: DiveActivityMediaEmptyHeroPresentation.uploadMediaCTATitle,
            accessibilityIdentifier: "DiveActivity.MediaBackground.UploadMedia"
        ) {
            Text(DiveActivityMediaEmptyHeroPresentation.uploadMediaCTATitle)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .padding(.horizontal, AppTheme.Spacing.md)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
    }

    private var emptyStateAccessibilityLabel: String {
        "\(DiveActivityMediaEmptyHeroPresentation.title). \(DiveActivityMediaEmptyHeroPresentation.message)"
    }

    private var backgroundAccessibilityLabel: String {
        guard showsBackgroundMedia else { return "Media sheet expanded" }
        if mediaItems.isEmpty {
            return emptyStateAccessibilityLabel
        }
        return "Dive media, \(mediaItems.count) items, swipe to change"
    }

    private func syncSelectionToMedia() {
        selectedMediaID = DiveActivityMediaPresentation.resolvedSelectedPhotoID(
            selectedID: selectedMediaID,
            in: mediaItems,
            preferredID: deepLinkMediaID
        )
    }

    private func reaffirmPagerSelectionIfNeeded(forceScrollReaffirm: Bool = false) {
        guard DiveActivityMediaActivation.shouldReaffirmPagerSelection(
            isMediaContextActive: isMediaTabSelected,
            mediaCount: mediaItems.count
        ) else { return }
        guard let target = DiveActivityMediaPresentation.resolvedSelectedPhotoID(
            selectedID: selectedMediaID,
            in: mediaItems,
            preferredID: deepLinkMediaID
        ) else { return }

        if forceScrollReaffirm, selectedMediaID == target {
            pagerScrollReaffirmToken &+= 1
        } else if selectedMediaID != target {
            selectedMediaID = target
        }
    }

    private func schedulePagerLayoutReaffirm() {
        guard DiveActivityMediaActivation.shouldReaffirmPagerSelection(
            isMediaContextActive: isMediaTabSelected,
            mediaCount: mediaItems.count
        ) else { return }

        reaffirmPagerSelectionIfNeeded(forceScrollReaffirm: true)

        pagerLayoutReaffirmTask?.cancel()
        pagerLayoutReaffirmTask = Task { @MainActor in
            try? await Task.sleep(for: DiveActivityMediaPresentation.pagerLayoutReaffirmSettleDelay)
            guard !Task.isCancelled else { return }
            reaffirmPagerSelectionIfNeeded(forceScrollReaffirm: true)
        }
    }

    private func prefetchProgressiveNeighbors(screenPixelWidth: CGFloat) {
        DiveMediaProgressivePrefetch.warmNeighbors(
            mediaItems: mediaItems,
            selectedMediaID: selectedMediaID,
            screenPixelWidth: screenPixelWidth,
            isMediaTabSelected: isMediaTabSelected
        )
    }
}

typealias DiveActivityMediaBackgroundView = ActivityMediaBackgroundView<DiveMediaPhoto>
typealias SnorkelActivityMediaBackgroundView = ActivityMediaBackgroundView<SnorkelMediaPhoto>

/// Published by the landscape media hero so the activity back row can drop the tab picker and trailing menu.
enum LandscapeMediaNavigationMenuVisibilityKey: PreferenceKey {
    static var defaultValue: Bool { true }

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = nextValue()
    }
}

extension View {
    /// Fades tab-picker / trailing menu chrome that follows landscape play/pause visibility.
    func landscapeMediaNavigationMenuChrome(isVisible: Bool) -> some View {
        opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
    }
}
