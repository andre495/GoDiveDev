import SwiftUI

/// All-media trip grid: own photos plus buddy trip media, with a sharer avatar on each cell.
struct TripDetailAllMediaGrid: View {
    let items: [TripActivitySharePresentation.MediaGridItem]
    let ownPhotos: [DiveMediaPhoto]
    let ownerProfilePhoto: Data?
    let onSelectOwn: (UUID) -> Void
    let onSelectBuddy: (String, String) -> Void

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: LinkedMediaGridPresentation.spacing),
            count: LinkedMediaGridPresentation.columnCount
        )
    }

    private var photosByID: [UUID: DiveMediaPhoto] {
        Dictionary(uniqueKeysWithValues: ownPhotos.map { ($0.id, $0) })
    }

    var body: some View {
        if items.isEmpty {
            Text(DiveTripPresentation.tripMediaEmptyMessage)
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("TripDetail.Media.All.Empty")
        } else {
            LazyVGrid(columns: gridColumns, spacing: LinkedMediaGridPresentation.spacing) {
                ForEach(items) { item in
                    Button {
                        open(item)
                    } label: {
                        cell(for: item)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Shared by \(item.sharerDisplayName)")
                    .accessibilityIdentifier("TripDetail.Media.All.Item.\(item.id)")
                }
            }
            .accessibilityIdentifier("TripDetail.Media.All.Grid")
        }
    }

    private func open(_ item: TripActivitySharePresentation.MediaGridItem) {
        if item.isOwnMedia, let mediaID = item.ownMediaID {
            onSelectOwn(mediaID)
        } else if let friendUID = item.buddyFriendUID, let activityID = item.buddyActivityID {
            onSelectBuddy(friendUID, activityID)
        }
    }

    @ViewBuilder
    private func cell(for item: TripActivitySharePresentation.MediaGridItem) -> some View {
        Color.clear
            .aspectRatio(LinkedMediaGridPresentation.cellAspectRatio, contentMode: .fit)
            .overlay {
                if item.isOwnMedia, let mediaID = item.ownMediaID, let photo = photosByID[mediaID] {
                    DiveActivityMediaThumbnailView(
                        media: photo,
                        size: 0,
                        cornerRadius: 0,
                        prefersStoredPreviewOnly: false
                    )
                } else {
                    FriendSharedMediaImageView(
                        item: FriendSharedMediaPresentation.DisplayItem(
                            mediaID: item.id,
                            kind: item.isVideo ? .video : .photo,
                            thumbnailURL: item.thumbnailURL,
                            contentURL: item.contentURL
                        ),
                        fidelity: .thumbnailOnly
                    )
                }
            }
            .clipShape(
                RoundedRectangle(
                    cornerRadius: LinkedMediaGridPresentation.cornerRadius,
                    style: .continuous
                )
            )
            .overlay(alignment: .topLeading) {
                TripAllSharerAvatars(
                    badges: [
                        TripActivitySharePresentation.TripAllSharerBadge(
                            id: item.isOwnMedia ? "viewer" : (item.buddyFriendUID ?? item.id),
                            displayName: item.sharerDisplayName,
                            photoURL: item.sharerPhotoURL,
                            isViewer: item.isOwnMedia
                        )
                    ],
                    viewerProfilePhoto: ownerProfilePhoto
                )
                .padding(6)
            }
    }
}

/// GoDive avatars for the people behind an All item, sitting in the top-left corner.
struct TripAllSharerAvatars: View {
    let badges: [TripActivitySharePresentation.TripAllSharerBadge]
    var viewerProfilePhoto: Data? = nil

    var body: some View {
        HStack(spacing: 4) {
            ForEach(badges) { badge in
                FriendSharedMapOwnerAvatarView(
                    displayName: badge.displayName,
                    photoURL: badge.isViewer ? nil : badge.photoURL,
                    diameter: TripActivitySharePresentation.mediaAvatarDiameter,
                    localProfilePhoto: badge.isViewer ? viewerProfilePhoto : nil
                )
            }
        }
        .accessibilityHidden(true)
    }
}
