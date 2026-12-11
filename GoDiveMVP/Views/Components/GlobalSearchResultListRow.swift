import SwiftData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Minimal list row chrome for global search — Apple Music–style title/subtitle with full-width hairlines.
enum GlobalSearchResultListRowLayout: Sendable {
    /// Compact row density (~60% of the original search list height).
    nonisolated static let compactScale: CGFloat = 0.6
    nonisolated static let artworkSize: CGFloat = 30
    nonisolated static let artworkCornerRadius: CGFloat = 4
    nonisolated static let rowVerticalPadding: CGFloat = 10
    nonisolated static let rowContentSpacing: CGFloat = AppTheme.Spacing.sm
    nonisolated static let textSpacing: CGFloat = 1
    nonisolated static let separatorOpacity: CGFloat = 0.14
    nonisolated static let subtitleOpacity: CGFloat = 0.55
    nonisolated static let matchReasonOpacity: CGFloat = 0.7
    nonisolated static let matchReasonTopSpacing: CGFloat = 2
    nonisolated static let separatorHeight: CGFloat = 0.5
}

struct GlobalSearchResultListRowHairline: View {
    var foreground: Color = .white.opacity(GlobalSearchResultListRowLayout.separatorOpacity)

    var body: some View {
        Rectangle()
            .fill(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: GlobalSearchResultListRowLayout.separatorHeight)
    }
}

struct GlobalSearchResultListRow<Leading: View>: View {
    let title: String
    let subtitle: String?
    var matchReasons: [GlobalSearchPresentation.MatchReason] = []
    var titleForeground: Color = .white
    var subtitleForeground: Color = .white.opacity(GlobalSearchResultListRowLayout.subtitleOpacity)
    var separatorForeground: Color = .white.opacity(GlobalSearchResultListRowLayout.separatorOpacity)
    var matchReasonForeground: Color = .white.opacity(GlobalSearchResultListRowLayout.matchReasonOpacity)
    /// Trailing selection glyph for pickers. Search results omit it.
    var trailingSymbolName: String? = nil
    var trailingSymbolIsActive: Bool = false
    /// Tag-sheet rows draw one hairline across the title and the separate selection control.
    var showsTopHairline: Bool = true
    @ViewBuilder let leading: () -> Leading

    var body: some View {
        VStack(spacing: 0) {
            if showsTopHairline {
                GlobalSearchResultListRowHairline(foreground: separatorForeground)
            }

            HStack(alignment: .center, spacing: GlobalSearchResultListRowLayout.rowContentSpacing) {
                leading()
                    .frame(
                        width: GlobalSearchResultListRowLayout.artworkSize,
                        height: GlobalSearchResultListRowLayout.artworkSize
                    )

                VStack(alignment: .leading, spacing: GlobalSearchResultListRowLayout.textSpacing) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(titleForeground)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(subtitleForeground)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    GlobalSearchResultMatchReasonLines(
                        reasons: matchReasons,
                        foreground: matchReasonForeground
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let trailingSymbolName {
                    Image(systemName: trailingSymbolName)
                        .font(.title3)
                        .foregroundStyle(
                            trailingSymbolIsActive ? AppTheme.Colors.tabSelected : subtitleForeground
                        )
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, GlobalSearchResultListRowLayout.rowVerticalPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.clear)
        .contentShape(Rectangle())
    }
}

/// Italic "Label: matched text" lines under a search result explaining why it matched the query.
struct GlobalSearchResultMatchReasonLines: View {
    let reasons: [GlobalSearchPresentation.MatchReason]
    var foreground: Color = .white.opacity(GlobalSearchResultListRowLayout.matchReasonOpacity)

    var body: some View {
        if !reasons.isEmpty {
            VStack(alignment: .leading, spacing: GlobalSearchResultListRowLayout.textSpacing) {
                ForEach(reasons, id: \.self) { reason in
                    HStack(spacing: 0) {
                        Text("\(reason.label): ")
                            .italic()
                            .fontWeight(.semibold)
                        Text(reason.text)
                            .italic()
                    }
                    .font(.caption2)
                    .foregroundStyle(foreground)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .accessibilityIdentifier("GlobalSearch.Result.MatchReason.\(reason.label)")
                }
            }
            .padding(.top, GlobalSearchResultListRowLayout.matchReasonTopSpacing)
        }
    }
}

struct GlobalSearchResultSymbolArtwork: View {
    let systemName: String

    var body: some View {
        RoundedRectangle(
            cornerRadius: GlobalSearchResultListRowLayout.artworkCornerRadius,
            style: .continuous
        )
        .fill(.white.opacity(0.08))
        .overlay {
            Image(systemName: systemName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
    }
}

struct GlobalSearchResultMediaArtwork: View {
    let photoID: UUID
    var usesSnorkelMedia: Bool = false

    var body: some View {
        LogbookRowMediaPreviewView(
            photoID: photoID,
            extent: GlobalSearchResultListRowLayout.artworkSize,
            usesSnorkelMedia: usesSnorkelMedia,
            placeholderStyle: .translucentOnDarkBubble,
            allowsCompactExtent: true
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: GlobalSearchResultListRowLayout.artworkCornerRadius,
                style: .continuous
            )
        )
    }
}

struct GlobalSearchResultSpeciesArtwork: View {
    let snapshot: MarineLifeCatalogSnapshot

    var body: some View {
        FieldGuideMarineLifeCatalogImage(
            imageURLString: snapshot.featureImageURL,
            bundleResourceName: snapshot.featureImageResourceName,
            placement: .mediaSheetHero(
                height: GlobalSearchResultListRowLayout.artworkSize,
                cornerRadius: GlobalSearchResultListRowLayout.artworkCornerRadius
            )
        )
    }
}

struct GlobalSearchResultAvatarArtwork: View {
    let profilePhoto: Data?
    var photoURL: String? = nil
    let initials: String
    var showsGoDiveUserPin: Bool = false

    private var diameter: CGFloat { GlobalSearchResultListRowLayout.artworkSize }

    var body: some View {
        ProfileAvatarView(
            profilePhoto: profilePhoto,
            photoURL: photoURL,
            diameter: diameter,
            iconFont: .caption,
            placeholderInitials: initials,
            placeholderBackground: .translucentOnDarkBubble
        )
        .goDiveUserAvatarPin(shows: showsGoDiveUserPin, avatarDiameter: diameter)
    }
}

#if canImport(UIKit)
struct GlobalSearchResultPhotoArtwork: View {
    let photoData: Data?
    let placeholderSystemName: String

    var body: some View {
        GoDiveCachedBlobImageView(
            data: photoData,
            maxPixelEdge: GlobalSearchResultListRowLayout.artworkSize * 2
        ) {
            GlobalSearchResultSymbolArtwork(systemName: placeholderSystemName)
        }
        .frame(
            width: GlobalSearchResultListRowLayout.artworkSize,
            height: GlobalSearchResultListRowLayout.artworkSize
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: GlobalSearchResultListRowLayout.artworkCornerRadius,
                style: .continuous
            )
        )
    }
}
#endif

struct GlobalSearchDiveResultListRow: View {
    let data: DiveLogbookRowDisplayData
    var matchReasons: [GlobalSearchPresentation.MatchReason] = []

    private var subtitle: String {
        let number = data.diveNumberLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if number.isEmpty || number == "-" {
            return data.detailLine
        }
        return "\(number) · \(data.detailLine)"
    }

    private var placeholderSymbol: String {
        data.activityKind == .snorkel
            ? LogbookActivityRowPresentation.snorkelLeadingSymbolName
            : "water.waves"
    }

    var body: some View {
        GlobalSearchResultListRow(
            title: data.displayName,
            subtitle: subtitle,
            matchReasons: matchReasons
        ) {
            if let previewMediaPhotoID = data.previewMediaPhotoID {
                GlobalSearchResultMediaArtwork(
                    photoID: previewMediaPhotoID,
                    usesSnorkelMedia: data.previewMediaIsSnorkel
                )
            } else {
                GlobalSearchResultSymbolArtwork(systemName: placeholderSymbol)
            }
        }
    }
}
