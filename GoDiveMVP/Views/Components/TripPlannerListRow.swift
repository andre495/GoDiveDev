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

    static func == (lhs: TripPlannerListRow, rhs: TripPlannerListRow) -> Bool {
        lhs.tripID == rhs.tripID && lhs.data == rhs.data
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            summaryControl

            if !data.carouselMediaPhotoIDs.isEmpty {
                TripPlannerListMediaCarousel(
                    photoIDs: data.carouselMediaPhotoIDs,
                    onTap: onTapMediaPreview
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
    let photoIDs: [UUID]
    var onTap: ((UUID) -> Void)?

    @State private var visiblePhotoID: UUID?
    @State private var isCardVisible = false

    private var currentIndex: Int {
        guard let visiblePhotoID, let index = photoIDs.firstIndex(of: visiblePhotoID) else { return 0 }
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

            if TripPlannerPresentation.showsCarouselPageControl(mediaCount: photoIDs.count) {
                HStack(spacing: 6) {
                    ForEach(photoIDs.indices, id: \.self) { index in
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
            if visiblePhotoID == nil {
                visiblePhotoID = photoIDs.first
            }
        }
        .onDisappear {
            isCardVisible = false
        }
        .onChange(of: photoIDs) { _, ids in
            if let visiblePhotoID, ids.contains(visiblePhotoID) { return }
            visiblePhotoID = ids.first
        }
    }

    private func pager(width: CGFloat, height: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(photoIDs, id: \.self) { photoID in
                    mediaPage(photoID: photoID, width: width, height: height)
                        .frame(width: width, height: height)
                        .clipped()
                        .id(photoID)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollPosition(id: $visiblePhotoID)
        .frame(width: width, height: height)
        .clipped()
    }

    @ViewBuilder
    private func mediaPage(photoID: UUID, width: CGFloat, height: CGFloat) -> some View {
        let page = TripPlannerListMediaPage(
            photoID: photoID,
            pageWidth: width,
            isPlaybackActive: TripPlannerPresentation.isListCardSlidePlaybackActive(
                slideID: photoID,
                visibleSlideID: visiblePhotoID ?? photoIDs.first,
                isCardVisible: isCardVisible
            ),
            slideCount: photoIDs.count,
            onFinished: { finishSlide(photoID) }
        )
        if let onTap {
            Button {
                onTap(photoID)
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
    }

    private func finishSlide(_ photoID: UUID) {
        let visible = visiblePhotoID ?? photoIDs.first
        guard let visible,
              let selected = photoIDs.firstIndex(of: visible),
              let finishing = photoIDs.firstIndex(of: photoID),
              HomeMediaCarouselPresentation.shouldAdvanceFromSlide(
                selectedIndex: selected,
                finishingSlideIndex: finishing,
                isPlaybackAllowed: isCardVisible
              ) else { return }
        let advance = TripPlannerPresentation.listCardAdvance(from: selected, slideCount: photoIDs.count)
        guard photoIDs.indices.contains(advance.index) else { return }
        let nextID = photoIDs[advance.index]
        if advance.animates {
            withAnimation(.easeInOut(duration: HomeMediaCarouselPresentation.slideAdvanceAnimationSeconds)) {
                visiblePhotoID = nextID
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                visiblePhotoID = nextID
            }
        }
    }
}

/// Square slide. Videos loop while this page is the one on screen; several slides advance like Home.
private struct TripPlannerListMediaPage: View {
    let photoID: UUID
    let pageWidth: CGFloat
    let isPlaybackActive: Bool
    let slideCount: Int
    let onFinished: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.displayScale) private var displayScale
    @State private var media: DiveMediaPhoto?

    private var isVideo: Bool {
        media?.resolvedMediaKind == .video
    }

    var body: some View {
        ZStack {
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: photoID) {
            let targetID = photoID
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

    private var autoAdvanceTaskID: String {
        "\(photoID.uuidString)-\(isPlaybackActive)-\(media?.resolvedMediaKind.rawValue ?? "pending")-\(slideCount)"
    }

    private func runAutoAdvanceIfNeeded() async {
        guard isPlaybackActive, media != nil else { return }
        let duration = videoDurationSeconds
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
