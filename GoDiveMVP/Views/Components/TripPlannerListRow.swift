import SwiftData
import SwiftUI

/// Trip list card — name and dates, countries, buddy avatars, your dive count, and one photo at a time.
struct TripPlannerListRow: View, Equatable {
    let tripID: UUID
    let data: TripPlannerListRowDisplayData
    /// Opens the trip. When nil, the summary uses a **`NavigationLink`**.
    var onOpenTrip: (() -> Void)?
    /// Opens trip overview on the **media** pager (does not trigger the row navigation).
    var onTapMediaPreview: ((UUID) -> Void)?
    /// Opens the trip when the visible slide is buddy shared media.
    var onTapSharedMedia: (() -> Void)?

    static func == (lhs: TripPlannerListRow, rhs: TripPlannerListRow) -> Bool {
        lhs.tripID == rhs.tripID && lhs.data == rhs.data
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            summaryControl

            if !data.carouselSlides.isEmpty {
                TripPlannerListMediaCarousel(
                    slides: data.carouselSlides,
                    onTapLocal: onTapMediaPreview,
                    onTapShared: onTapSharedMedia
                )
            }
        }
        .padding(AppTheme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppListTileCardChrome.fill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppListTileCardChrome.stroke, lineWidth: AppListTileCardChrome.strokeWidth)
        }
        .accessibilityElement(children: .contain)
    }

    private var summaryControl: some View {
        Group {
            if let onOpenTrip {
                Button(action: onOpenTrip) {
                    summary
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    TripDetailView(tripID: tripID)
                } label: {
                    summary
                }
                .buttonStyle(.plain)
                .navigationLinkIndicatorVisibility(.hidden)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(TripPlannerPresentation.listRowAccessibilityLabel(for: data))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.sm) {
                HStack(spacing: AppTheme.Spacing.sm) {
                    Text(data.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)

                    if let inviteBadgeTitle = data.inviteBadgeTitle {
                        Text(inviteBadgeTitle)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(AppTheme.Colors.accent.opacity(0.14))
                            )
                            .accessibilityIdentifier("TripPlanner.InviteBadge")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(data.dateRangeLine)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }

            if let countriesLine = data.countriesLine, !countriesLine.isEmpty {
                Text(countriesLine)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(alignment: .center, spacing: AppTheme.Spacing.sm) {
                if !data.buddyAvatars.isEmpty {
                    HStack(spacing: -6) {
                        ForEach(data.buddyAvatars) { buddy in
                            ProfileAvatarView(
                                profilePhoto: buddy.profilePhoto,
                                photoURL: buddy.photoURL,
                                diameter: 32,
                                iconFont: .caption.weight(.semibold),
                                placeholderInitials: DiveBuddyPresentation.initials(from: buddy.displayName)
                            )
                            .goDiveUserAvatarPin(shows: buddy.showsGoDiveUserPin, avatarDiameter: 32)
                            .accessibilityLabel(buddy.displayName)
                        }
                    }
                    if let buddyOthersLabel = data.buddyOthersLabel {
                        Text(buddyOthersLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: AppTheme.Spacing.sm)

                Text(data.listCardDiveCountLabel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.accent)
                    .lineLimit(1)
            }
        }
    }
}

/// One square photo or video. The visible slide loops like the home carousel; a swipe starts the next.
private struct TripPlannerListMediaCarousel: View {
    let slides: [TripPlannerListCarouselSlide]
    var onTapLocal: ((UUID) -> Void)?
    var onTapShared: (() -> Void)?

    @State private var visibleSlideID: String?
    @State private var isCardVisible = false

    private var currentIndex: Int {
        guard let visibleSlideID, let index = slides.firstIndex(where: { $0.id == visibleSlideID }) else { return 0 }
        return index
    }

    var body: some View {
        VStack(spacing: AppTheme.Spacing.sm) {
            Color.clear
                .aspectRatio(TripPlannerPresentation.listCardMediaAspectRatio, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    GeometryReader { geometry in
                        pager(width: geometry.size.width, height: geometry.size.height)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if TripPlannerPresentation.showsCarouselPageControl(mediaCount: slides.count) {
                HStack(spacing: 6) {
                    ForEach(slides.indices, id: \.self) { index in
                        Circle()
                            .fill(
                                index == currentIndex
                                    ? AppTheme.Colors.accent
                                    : AppTheme.Colors.tabUnselected.opacity(0.35)
                            )
                            .frame(width: 6, height: 6)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .onAppear {
            isCardVisible = true
            if visibleSlideID == nil {
                visibleSlideID = slides.first?.id
            }
        }
        .onDisappear {
            isCardVisible = false
        }
        .onChange(of: slides.map(\.id)) { _, ids in
            if let visibleSlideID, ids.contains(visibleSlideID) { return }
            visibleSlideID = ids.first
        }
    }

    private func pager(width: CGFloat, height: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(slides) { slide in
                    mediaPage(slide: slide, width: width, height: height)
                        .frame(width: width, height: height)
                        .clipped()
                        .id(slide.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollPosition(id: $visibleSlideID)
        .frame(width: width, height: height)
        .clipped()
    }

    @ViewBuilder
    private func mediaPage(slide: TripPlannerListCarouselSlide, width: CGFloat, height: CGFloat) -> some View {
        let page = TripPlannerListMediaPage(
            slide: slide,
            pageWidth: width,
            isPlaybackActive: TripPlannerPresentation.isListCardSlidePlaybackActive(
                slideID: slide.id,
                visibleSlideID: visibleSlideID ?? slides.first?.id,
                isCardVisible: isCardVisible
            ),
            slideCount: slides.count,
            onFinished: { finishSlide(slide.id) }
        )
        switch slide.source {
        case .localPhoto(let photoID):
            if let onTapLocal {
                Button {
                    onTapLocal(photoID)
                } label: {
                    page
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open trip media")
                .accessibilityHint("Opens this trip's media gallery")
                .accessibilityIdentifier("TripPlanner.ListRow.MediaPreview")
            } else {
                page
            }
        case .shared:
            if let onTapShared {
                Button {
                    onTapShared()
                } label: {
                    page
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open trip")
                .accessibilityHint("Opens this trip")
                .accessibilityIdentifier("TripPlanner.ListRow.SharedMediaPreview")
            } else {
                page
            }
        }
    }

    private func finishSlide(_ slideID: String) {
        let visible = visibleSlideID ?? slides.first?.id
        guard let visible,
              let selected = slides.firstIndex(where: { $0.id == visible }),
              let finishing = slides.firstIndex(where: { $0.id == slideID }),
              HomeMediaCarouselPresentation.shouldAdvanceFromSlide(
                selectedIndex: selected,
                finishingSlideIndex: finishing,
                isPlaybackAllowed: isCardVisible
              ) else { return }
        let advance = TripPlannerPresentation.listCardAdvance(from: selected, slideCount: slides.count)
        guard slides.indices.contains(advance.index) else { return }
        let nextID = slides[advance.index].id
        if advance.animates {
            withAnimation(.easeInOut(duration: HomeMediaCarouselPresentation.slideAdvanceAnimationSeconds)) {
                visibleSlideID = nextID
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                visibleSlideID = nextID
            }
        }
    }
}

/// Square slide. Videos loop while this page is the one on screen; several slides advance like Home.
private struct TripPlannerListMediaPage: View {
    let slide: TripPlannerListCarouselSlide
    let pageWidth: CGFloat
    let isPlaybackActive: Bool
    let slideCount: Int
    let onFinished: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.displayScale) private var displayScale
    @State private var media: DiveMediaPhoto?

    private var localPhotoID: UUID? {
        slide.localPhotoID
    }

    private var isVideo: Bool {
        switch slide.source {
        case .localPhoto:
            media?.resolvedMediaKind == .video
        case .shared(let item):
            item.isVideo
        }
    }

    var body: some View {
        ZStack {
            switch slide.source {
            case .localPhoto(let photoID):
                LogbookRowMediaPreviewView(
                    photoID: photoID,
                    extent: pageWidth,
                    allowsCompactExtent: true,
                    fillsContainer: true
                )
                if isPlaybackActive,
                   isVideo,
                   let source = media?.videoPlaybackSource {
                    DiveActivityVideoPlayerView(
                        source: source,
                        isPlaybackActive: true,
                        loopsPlayback: TripPlannerPresentation.listCardSlideLoopsVideo(
                            isSlidePlaybackActive: true
                        ),
                        libraryVideoQuality: DiveActivityMediaPresentation.overviewLibraryVideoQuality,
                        usesProgressiveFidelity: true,
                        screenPixelWidth: pageWidth * displayScale,
                        reusesSessionPlayerAcrossRemounts: true
                    )
                    .allowsHitTesting(false)
                }
            case .shared(let item):
                sharedMedia(item)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: localPhotoID) {
            guard let targetID = localPhotoID else {
                media = nil
                return
            }
            var descriptor = FetchDescriptor<DiveMediaPhoto>(
                predicate: #Predicate { $0.id == targetID }
            )
            descriptor.fetchLimit = 1
            media = (try? modelContext.fetch(descriptor))?.first
        }
        .task(id: autoAdvanceTaskID) {
            await runAutoAdvanceIfNeeded()
        }
    }

    @ViewBuilder
    private func sharedMedia(_ item: TripPlannerListCarouselSlide.SharedMedia) -> some View {
        let displayItem = FriendSharedMediaPresentation.DisplayItem(
            mediaID: item.mediaID,
            kind: item.isVideo ? .video : .photo,
            thumbnailURL: item.thumbnailURL,
            contentURL: item.contentURL
        )
        if item.isVideo {
            FriendSharedRemoteVideoPlayerView(
                item: displayItem,
                isPlaybackActive: isPlaybackActive,
                loopsPlayback: TripPlannerPresentation.listCardSlideLoopsVideo(
                    isSlidePlaybackActive: isPlaybackActive
                ),
                prefersFastPlaybackStart: true
            )
        } else {
            FriendSharedMediaImageView(
                item: displayItem,
                fidelity: .thumbnailOnly,
                showsVideoBadge: false
            )
        }
    }

    private var autoAdvanceTaskID: String {
        switch slide.source {
        case .localPhoto(let photoID):
            "\(photoID.uuidString)-\(isPlaybackActive)-\(media?.resolvedMediaKind.rawValue ?? "pending")-\(slideCount)"
        case .shared(let item):
            "\(slide.id)-\(isPlaybackActive)-shared-\(item.isVideo)-\(item.durationSeconds ?? 0)-\(slideCount)"
        }
    }

    private func runAutoAdvanceIfNeeded() async {
        guard isPlaybackActive else { return }
        let duration: Double?
        switch slide.source {
        case .localPhoto:
            guard media != nil else { return }
            duration = videoDurationSeconds
        case .shared(let item):
            duration = item.durationSeconds
        }
        guard let seconds = TripPlannerPresentation.listCardAutoAdvanceSeconds(
            isVideo: isVideo,
            videoDurationSeconds: duration,
            slideCount: slideCount
        ) else { return }
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled, isPlaybackActive else { return }
        onFinished()
    }

    private var videoDurationSeconds: Double? {
        guard isVideo, let identifier = media?.libraryAssetLocalIdentifier else { return nil }
        return DiveMediaReferenceLoader.videoDurationSeconds(localIdentifier: identifier)
    }
}
