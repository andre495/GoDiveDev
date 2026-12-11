import SwiftData
import SwiftUI
#if canImport(Photos)
import Photos
#endif
#if canImport(UIKit)
import UIKit
#endif

/// One pager page — image or video for a **`DiveMediaPhoto`** row. Loads on demand from the referenced Photos
/// asset; prunes the row if the original was deleted.
struct ActivityMediaItemView<Media: PhotoLibraryMediaRow>: View {
    @Environment(\.diveDisplayUnitSystem) private var diveDisplayUnitSystem
    @Environment(\.displayScale) private var displayScale
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNetworkConnectivityMonitor.self) private var networkConnectivity

    let media: Media
    var timeZoneOffsetSeconds: Int?
    var captureContext: DiveMediaCaptureContext?
    var showsCaptureDateOverlay = true
    var usesLiquidGlassCaptureOverlay = false
    var captureOverlayBottomInset: CGFloat = 0
    var showsMarineLifeTagButton = false
    var marineLifeTagIsActive = false
    /// Top padding below the dive tab bar (**`DiveActivityOverviewPanelMetrics.marineLifeTagButtonTopPadding`**).
    var marineLifeTagTopInset: CGFloat = 0
    var onTagMarineLife: (() -> Void)?
    var isVideoPlaybackActive: Bool = false
    var loopsVideoPlayback: Bool = false
    /// Bumped when dive media becomes active (deep link, tab switch, async hydrate) to remount the player.
    var videoPlaybackEpoch: Int = 0
    /// **0** = aspect-fill in **`heroBandRect`** (top + sides to sheet seam); **1** = full viewport fill.
    var heroFitFillProgress: CGFloat = 1
    var heroBandRect: CGRect = .zero
    /// When **`false`**, parent drives hold-to-pause (fullscreen galleries use **`allowsHitTesting(false)`**).
    var enablesHoldToPauseGesture: Bool = true
    /// Used when **`enablesHoldToPauseGesture`** is **`false`**.
    var isPausedByUserHoldFromParent: Bool = false

    @State private var isHoldingVideoPause = false
    @State private var layoutWidth: CGFloat = 0
    /// Dive overview: delay **`AVPlayer`** mount until selection rests (rapid carousel taps).
    @State private var hasCompletedVideoMountSettleDelay = false
    @State private var videoMountSettleTask: Task<Void, Never>?
    #if canImport(UIKit)
    @State private var previewImage: UIImage?
    @State private var videoPosterImage: UIImage?
    @State private var videoPosterLoadFinished = false
    @State private var imageLoadFinished = false
    #endif

    private var isVideo: Bool {
        media.resolvedMediaKind == .video
    }

    private var adoptedSharedMediaItem: FriendSharedMediaPresentation.DisplayItem? {
        SharedMediaAdoption.displayItem(for: media)
    }

    private var effectiveHoldPause: Bool {
        enablesHoldToPauseGesture ? isHoldingVideoPause : isPausedByUserHoldFromParent
    }

    private var captureOverlay: (dateTimeLine: String, divePositionLine: String?)? {
        DiveActivityMediaPresentation.mediaPreviewCaptureOverlayLines(
            media: media,
            captureContext: captureContext,
            timeZoneOffsetSeconds: timeZoneOffsetSeconds,
            displayUnits: diveDisplayUnitSystem
        )
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            mediaContent

            if showsMarineLifeTagButton, let onTagMarineLife {
                VStack(alignment: .leading, spacing: 0) {
                    DiveActivityMediaMarineLifeTagButton(
                        isActive: marineLifeTagIsActive,
                        action: onTagMarineLife
                    )
                        .padding(.top, marineLifeTagTopInset)
                        .padding(.leading, AppTheme.Spacing.md)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            layoutWidth = newWidth
        }
        .modifier(
            DiveActivityVideoHoldToPauseModifier(
                isEnabled: isVideo && enablesHoldToPauseGesture,
                isHoldingVideoPause: $isHoldingVideoPause
            )
        )
        .onChange(of: isVideoPlaybackActive) { _, isActive in
            if !isActive {
                isHoldingVideoPause = false
            } else {
                reloadActiveMediaIfNeeded()
            }
            scheduleVideoPlayerMountSettle(isActive: isActive)
        }
        .onDisappear {
            isHoldingVideoPause = false
            cancelVideoPlayerMountSettle()
        }
        .onAppear {
            GalleryMediaPhotoKit.seedSessionCacheIfNeeded(for: media)
            #if canImport(UIKit)
            if previewImage == nil {
                previewImage = sessionCachedImage ?? storedPreviewImage
            }
            if videoPosterImage == nil {
                videoPosterImage = sessionCachedImage ?? storedPreviewImage
            }
            #endif
            scheduleVideoPlayerMountSettle(isActive: isVideoPlaybackActive)
        }
        .task(id: mediaLoadTaskID) {
            switch media.resolvedMediaKind {
            case .image:
                await loadPreviewImageIfNeeded()
            case .video:
                await loadVideoPosterIfNeeded()
            }
        }
    }

    private var mediaLoadTaskID: String {
        switch media.resolvedMediaKind {
        case .video:
            return "\(media.id.uuidString)-video"
        case .image:
            return "\(media.id.uuidString)-image-\(Int(layoutWidth * displayScale))"
        }
    }

    #if canImport(UIKit)
    private var sessionCachedImage: UIImage? {
        guard let identifier = media.libraryAssetLocalIdentifier else { return nil }
        return HomeMediaHighlightSessionCache.shared.bestCachedImage(localIdentifier: identifier)
    }

    private var storedPreviewImage: UIImage? {
        GalleryMediaPhotoKit.storedPreviewImage(for: media)
    }

    private var displayedPreviewImage: UIImage? {
        DiveMediaProgressivePresentation.preferredStillImage(
            progressive: previewImage,
            sessionCached: sessionCachedImage,
            storedPreview: storedPreviewImage
        )
    }

    private var displayedVideoPosterImage: UIImage? {
        DiveMediaProgressivePresentation.preferredStillImage(
            progressive: videoPosterImage,
            sessionCached: sessionCachedImage,
            storedPreview: storedPreviewImage
        )
    }
    #endif

    private func pruneIfAssetMissing() {
        #if canImport(Photos)
        GalleryMediaPhotoKit.pruneIfAssetMissing(media, modelContext: modelContext)
        #endif
    }

    private func scheduleVideoPlayerMountSettle(isActive: Bool) {
        videoMountSettleTask?.cancel()
        videoMountSettleTask = nil
        guard isActive, isVideo else {
            hasCompletedVideoMountSettleDelay = false
            return
        }
        hasCompletedVideoMountSettleDelay = false
        videoMountSettleTask = Task { @MainActor in
            try? await Task.sleep(
                nanoseconds: DiveActivityVideoPlaybackPolicy.videoPlayerMountSettleDelayNanoseconds
            )
            guard !Task.isCancelled else { return }
            hasCompletedVideoMountSettleDelay = true
        }
    }

    private func cancelVideoPlayerMountSettle() {
        videoMountSettleTask?.cancel()
        videoMountSettleTask = nil
        hasCompletedVideoMountSettleDelay = false
    }

    private var mediaContent: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch media.resolvedMediaKind {
                case .image:
                    imagePage
                case .video:
                    videoPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsCaptureDateOverlay, let overlay = captureOverlay {
                captureOverlayBadge(dateTimeLine: overlay.dateTimeLine, divePositionLine: overlay.divePositionLine)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, captureOverlayBottomInset)
            }
        }
    }

    @ViewBuilder
    private var videoPage: some View {
        if let item = adoptedSharedMediaItem {
            FriendSharedRemoteVideoPlayerView(
                item: item,
                isPlaybackActive: isVideoPlaybackActive,
                isPausedByUserHold: effectiveHoldPause,
                prefersFastPlaybackStart: true
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ownedLibraryVideoPage
        }
    }

    @ViewBuilder
    private var ownedLibraryVideoPage: some View {
        GeometryReader { geometry in
            let mediaAspect = heroMediaAspect(fallback: 16 / 9)
            heroClippedMediaContainer(viewport: geometry.size, mediaAspect: mediaAspect) {
                ZStack {
                    videoPosterFillContent

                    if DiveActivityVideoPlaybackPolicy.shouldMountSettledVideoPlayer(
                        isVideoPlaybackActive: isVideoPlaybackActive,
                        hasCompletedSettleDelay: hasCompletedVideoMountSettleDelay
                    ) {
                        DiveActivityVideoPlayerView(
                            source: media.videoPlaybackSource,
                            isPlaybackActive: true,
                            loopsPlayback: loopsVideoPlayback,
                            libraryVideoQuality: DiveActivityMediaPresentation.overviewLibraryVideoQuality,
                            usesProgressiveFidelity: true,
                            screenPixelWidth: layoutWidth * displayScale,
                            initialPosterImage: displayedVideoPosterImage,
                            isPausedByUserHold: effectiveHoldPause,
                            onAssetMissing: pruneIfAssetMissing,
                            clearsSharedSessionPlaybackOnDisappear: false,
                            reusesSessionPlayerAcrossRemounts: false
                        )
                        .id("\(media.id)-epoch-\(videoPlaybackEpoch)")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private var videoPosterFillContent: some View {
        #if canImport(UIKit)
        if let displayedVideoPosterImage {
            Image(uiImage: displayedVideoPosterImage)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .accessibilityLabel("Dive video poster")
        } else if DiveMediaPreviewPersistence.showsMissingMediaPlaceholder(
            hasDisplayedImage: displayedVideoPosterImage != nil,
            loadFinished: videoPosterLoadFinished
        ) {
            missingImage(in: CGSize(width: layoutWidth, height: layoutWidth), systemImage: "video", showsOfflineIndicator: !networkConnectivity.isConnected)
        } else {
            loadingMediaPlaceholder(in: CGSize(width: max(layoutWidth, 1), height: max(layoutWidth, 1)))
        }
        #else
        missingImage(in: CGSize(width: layoutWidth, height: layoutWidth), systemImage: "video")
        #endif
    }

    @ViewBuilder
    private var imagePage: some View {
        if let item = adoptedSharedMediaItem {
            FriendSharedMediaImageView(
                item: item,
                fidelity: .progressive,
                showsVideoBadge: false
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ownedLibraryImagePage
        }
    }

    @ViewBuilder
    private var ownedLibraryImagePage: some View {
        GeometryReader { geometry in
            #if canImport(UIKit)
            if let displayedPreviewImage {
                heroScaledImage(uiImage: displayedPreviewImage, in: geometry.size)
                    .accessibilityLabel("Dive photo")
            } else if DiveMediaPreviewPersistence.showsMissingMediaPlaceholder(
                hasDisplayedImage: displayedPreviewImage != nil,
                loadFinished: imageLoadFinished
            ) {
                missingImage(in: geometry.size, systemImage: "photo", showsOfflineIndicator: !networkConnectivity.isConnected)
            } else {
                loadingMediaPlaceholder(in: geometry.size)
            }
            #else
            missingImage(in: geometry.size, systemImage: "photo")
            #endif
        }
    }

    #if canImport(UIKit) && canImport(Photos)
    private func reloadActiveMediaIfNeeded() {
        switch media.resolvedMediaKind {
        case .image:
            imageLoadFinished = false
        case .video:
            videoPosterLoadFinished = false
        }
    }

    private func loadVideoPosterIfNeeded() async {
        if adoptedSharedMediaItem != nil {
            videoPosterLoadFinished = true
            return
        }
        guard media.resolvedMediaKind == .video else {
            videoPosterImage = nil
            videoPosterLoadFinished = true
            return
        }
        let identifier = GalleryMediaPhotoKit.resolveLocalIdentifierIfNeeded(
            for: media,
            modelContext: modelContext
        )
        guard let identifier else {
            videoPosterImage = nil
            videoPosterLoadFinished = true
            pruneIfAssetMissing()
            return
        }

        if storedPreviewImage == nil, sessionCachedImage == nil {
            videoPosterLoadFinished = false
        }
        let screenPixelWidth = layoutWidth > 0
            ? layoutWidth * displayScale
            : DiveMediaProgressivePresentation.posterImageEdge
        let posterSize = DiveMediaProgressivePresentation.posterTargetSize(
            screenPixelWidth: screenPixelWidth
        )
        var receivedFrame = false
        await DiveMediaReferenceLoader.loadImageProgressive(
            localIdentifier: identifier,
            targetSize: posterSize,
            deliveryMode: .opportunistic
        ) { image, _ in
            videoPosterImage = image
            receivedFrame = true
            GalleryMediaPhotoKit.persistPreview(from: image, on: media, modelContext: modelContext)
        }
        if !receivedFrame, networkConnectivity.isConnected {
            GalleryMediaPhotoKit.pruneIfAssetMissing(media, modelContext: modelContext)
        } else if receivedFrame {
            _ = GalleryMediaPhotoKit.captureCloudIdentifierIfNeeded(for: media)
            try? modelContext.save()
        }
        videoPosterLoadFinished = true
        if receivedFrame {
            DiveMediaScopeCache.shared.noteMediaLoaded(
                libraryIdentifier: identifier,
                tier: .preview
            )
        }
    }

    private func loadPreviewImageIfNeeded() async {
        if adoptedSharedMediaItem != nil {
            imageLoadFinished = true
            return
        }
        guard media.resolvedMediaKind == .image else {
            previewImage = nil
            imageLoadFinished = true
            return
        }
        let identifier = GalleryMediaPhotoKit.resolveLocalIdentifierIfNeeded(
            for: media,
            modelContext: modelContext
        )
        guard let identifier else {
            previewImage = nil
            imageLoadFinished = true
            pruneIfAssetMissing()
            return
        }
        if storedPreviewImage == nil, sessionCachedImage == nil {
            imageLoadFinished = false
        }
        let screenPixelWidth = layoutWidth > 0
            ? layoutWidth * displayScale
            : DiveMediaPreviewPersistence.storedPreviewEdge
        let targetSize: CGSize
        if networkConnectivity.isConnected, layoutWidth > 0 {
            let edge = DiveActivityMediaPresentation.fullScreenImageTargetEdge(
                screenPixelWidth: screenPixelWidth
            )
            targetSize = CGSize(width: edge, height: edge)
        } else {
            targetSize = DiveMediaProgressivePresentation.posterTargetSize(
                screenPixelWidth: screenPixelWidth
            )
        }
        var receivedFrame = false
        var receivedFinal = false
        await DiveMediaReferenceLoader.loadImageProgressive(
            localIdentifier: identifier,
            targetSize: targetSize,
            deliveryMode: .opportunistic
        ) { image, isFinal in
            previewImage = image
            receivedFrame = true
            if isFinal {
                receivedFinal = true
            }
            GalleryMediaPhotoKit.persistPreview(from: image, on: media, modelContext: modelContext)
        }
        if !receivedFrame, networkConnectivity.isConnected {
            GalleryMediaPhotoKit.pruneIfAssetMissing(media, modelContext: modelContext)
        } else if receivedFrame {
            _ = GalleryMediaPhotoKit.captureCloudIdentifierIfNeeded(for: media)
            try? modelContext.save()
        }
        imageLoadFinished = true
        if receivedFrame {
            let tier: DiveMediaRetainedTier = receivedFinal ? .full : .preview
            DiveMediaScopeCache.shared.noteMediaLoaded(
                libraryIdentifier: identifier,
                tier: tier
            )
        }
    }
    #else
    private func loadPreviewImageIfNeeded() async {}
    #endif

    private func captureOverlayBadge(dateTimeLine: String, divePositionLine: String?) -> some View {
        Group {
            if usesLiquidGlassCaptureOverlay {
                MediaCaptureTimestampChromeLabel(
                    primaryLine: dateTimeLine,
                    secondaryLine: divePositionLine,
                    accessibilityIdentifier: "DiveActivity.Media.CaptureTimestamp"
                )
            } else {
                legacyCaptureOverlayBadge(dateTimeLine: dateTimeLine, divePositionLine: divePositionLine)
                    .accessibilityLabel(
                        DiveActivityMediaPresentation.mediaPreviewCaptureAccessibilityLabel(
                            media: media,
                            captureContext: captureContext,
                            timeZoneOffsetSeconds: timeZoneOffsetSeconds,
                            displayUnits: diveDisplayUnitSystem
                        ) ?? "Captured \(dateTimeLine)"
                    )
            }
        }
        .padding(AppTheme.Spacing.md)
    }

    private func legacyCaptureOverlayBadge(dateTimeLine: String, divePositionLine: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(dateTimeLine)
            if let divePositionLine {
                Text(divePositionLine)
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.55), in: Capsule())
    }

    private func missingImage(
        in size: CGSize,
        systemImage: String = "photo",
        showsOfflineIndicator: Bool = false
    ) -> some View {
        ZStack {
            AppTheme.Colors.surfaceMuted.opacity(0.5)
            if showsOfflineIndicator {
                OfflineMediaUnavailableIndicator()
            } else {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .foregroundStyle(AppTheme.Colors.tabUnselected)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func loadingMediaPlaceholder(in size: CGSize) -> some View {
        AppTheme.Colors.surfaceMuted.opacity(0.35)
            .frame(width: size.width, height: size.height)
    }

    #if canImport(UIKit)
    private func heroMediaAspect(fallback: CGFloat) -> CGFloat {
        if let displayedPreviewImage {
            return displayedPreviewImage.size.width / max(displayedPreviewImage.size.height, 1)
        }
        if let displayedVideoPosterImage {
            return displayedVideoPosterImage.size.width / max(displayedVideoPosterImage.size.height, 1)
        }
        return fallback
    }

    private func heroScaledImage(uiImage: UIImage, in viewport: CGSize) -> some View {
        let aspect = uiImage.size.width / max(uiImage.size.height, 1)
        return heroClippedMediaContainer(viewport: viewport, mediaAspect: aspect) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
    }

    private func heroClippedMediaContainer<Content: View>(
        viewport: CGSize,
        mediaAspect: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        // Single layout path — avoid a structural `@ViewBuilder` branch at full bleed.
        // Crossing ~1.0 during detent drag previously dismantled `DiveActivityFillVideoPlayerRepresentable`
        // while `@State playerItem` survived → native AVFoundation abort.
        let usesFullViewportBand = heroBandRect.height <= 0
        let size: CGSize = usesFullViewportBand
            ? viewport
            : DiveActivityMediaHeroPresentation.interpolatedMediaSize(
                mediaAspect: mediaAspect,
                band: heroBandRect,
                viewport: viewport,
                progress: heroFitFillProgress
            )
        let centerY: CGFloat = usesFullViewportBand
            ? viewport.height / 2
            : DiveActivityMediaHeroPresentation.interpolatedMediaCenterY(
                band: heroBandRect,
                viewportHeight: viewport.height,
                mediaAspect: mediaAspect,
                progress: heroFitFillProgress
            )
        return content()
            .frame(width: size.width, height: size.height)
            .position(x: viewport.width / 2, y: centerY)
            .frame(width: viewport.width, height: viewport.height)
            .clipped()
    }
    #endif
}

/// **`onLongPressGesture(maximumDistance:)`** — movement fails the press so horizontal pager swipes win.
struct DiveActivityVideoHoldToPauseModifier: ViewModifier {
    let isEnabled: Bool
    @Binding var isHoldingVideoPause: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.onLongPressGesture(
                minimumDuration: DiveActivityVideoPlaybackPolicy.holdPauseMinimumDurationSeconds,
                maximumDistance: DiveActivityVideoPlaybackPolicy.holdPauseMaximumMovementPoints,
                pressing: { isPressing in
                    isHoldingVideoPause = isPressing
                },
                perform: {}
            )
        } else {
            content
        }
    }
}

typealias DiveActivityMediaItemView = ActivityMediaItemView<DiveMediaPhoto>
typealias SnorkelActivityMediaItemView = ActivityMediaItemView<SnorkelMediaPhoto>
