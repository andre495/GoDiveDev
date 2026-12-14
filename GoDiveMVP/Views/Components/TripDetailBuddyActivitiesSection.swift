import SwiftUI

/// Trip detail **Trip Activities** — buddy-shared dives/snorkels inside the trip dates.
struct TripDetailBuddyActivitiesSection: View {
    let rows: [LogbookBuddyFeedPresentation.Row]
    let isLoading: Bool
    var emptyMessage: String = TripDetailBuddyActivitiesPresentation.emptyMessage
    let onOpenRow: (LogbookBuddyFeedPresentation.Row) -> Void

    var body: some View {
        Group {
            if isLoading && rows.isEmpty {
                HStack(spacing: AppTheme.Spacing.sm) {
                    GoDiveRotateLoadingIndicator()
                    Text(TripDetailBuddyActivitiesPresentation.loadingMessage)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("TripDetail.BuddyActivities.Loading")
            } else if rows.isEmpty {
                Text(emptyMessage)
                    .font(.body)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("TripDetail.BuddyActivities.Empty")
            } else {
                VStack(spacing: AppTheme.Spacing.md) {
                    ForEach(rows) { row in
                        Button {
                            onOpenRow(row)
                        } label: {
                            TripDetailBuddyActivityRow(row: row)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("TripDetail.BuddyActivities.Row.\(row.id)")
                    }
                }
                .accessibilityIdentifier("TripDetail.BuddyActivities.List")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("TripDetail.BuddyActivitiesSection")
    }
}

struct TripDetailBuddyActivityRow: View {
    let row: LogbookBuddyFeedPresentation.Row
    /// All trip lists put the buddy avatar in the top-left corner and use the Me card format.
    var usesCornerAvatar: Bool = false

    @Environment(\.diveDisplayUnitSystem) private var unitSystem
    @State private var textColumnHeight: CGFloat = 0

    private var kindSymbol: String {
        row.dive.resolvedActivityKind == .snorkel
            ? LogbookActivityRowPresentation.snorkelLeadingSymbolName
            : LogbookActivityRowPresentation.scubaDiveLeadingSymbolName
    }

    private var cardContent: TripDetailBuddyActivitiesPresentation.AllActivityCardContent {
        TripDetailBuddyActivitiesPresentation.allActivityCardContent(
            for: row,
            unitSystem: unitSystem
        )
    }

    var body: some View {
        if usesCornerAvatar {
            if cardContent.usesLogbookDiveLayout {
                logbookDiveCard
            } else {
                snorkelCard
            }
        } else {
            nameLedCard
        }
    }

    /// Same chrome as **`LogbookActivityRow`** on trip Me, with this buddy’s featured media on the right.
    private var logbookDiveCard: some View {
        let content = cardContent
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: LogbookActivityRowLayout.contentSpacing) {
                HStack(spacing: 6) {
                    Image(systemName: content.leadingSymbolName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.accent)
                        .accessibilityHidden(true)
                    if let label = content.diveNumberLabel {
                        ActivityTagOvalChipLabel(title: label, isCompact: true)
                    }
                }
                Text(verbatim: content.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                    .lineLimit(1)

                Text(verbatim: content.detailLine)
                    .font(.caption)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: TripAllBuddyRowTextColumnHeightKey.self,
                        value: proxy.size.height
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, TripActivitySharePresentation.mediaAvatarDiameter + 4)

            if let media = content.featuredMedia {
                Spacer(minLength: LogbookActivityRowLayout.previewGap)
                sharedMediaThumbnail(media, extent: textColumnHeight)
            }
        }
        .onPreferenceChange(TripAllBuddyRowTextColumnHeightKey.self) { height in
            textColumnHeight = height
        }
        .padding(LogbookActivityRowLayout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius)
                .fill(AppListTileCardChrome.fill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius)
                .stroke(AppListTileCardChrome.stroke, lineWidth: AppListTileCardChrome.strokeWidth)
        }
        .overlay(alignment: .topLeading) {
            cornerAvatar
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabelText(for: content))
    }

    /// Trip Me snorkel row, with this buddy’s featured media on the right.
    private var snorkelCard: some View {
        let content = cardContent
        return HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .center, spacing: AppTheme.Spacing.md) {
                Image(systemName: content.leadingSymbolName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.accent)
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: content.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                    Text(verbatim: content.detailLine)
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let media = content.featuredMedia {
                Spacer(minLength: LogbookActivityRowLayout.previewGap)
                sharedMediaThumbnail(
                    media,
                    extent: DiveActivityMediaPresentation.logbookRowMediaPreviewMinExtent
                )
            }
        }
        .padding(.top, TripActivitySharePresentation.mediaAvatarDiameter + 4)
        .padding(LogbookActivityRowLayout.cardPadding)
        .background {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius, style: .continuous)
                .fill(AppTheme.Colors.surfaceElevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius, style: .continuous)
                .stroke(AppTheme.Colors.tabUnselected.opacity(0.12), lineWidth: 1)
        }
        .overlay(alignment: .topLeading) {
            cornerAvatar
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabelText(for: content))
    }

    private var nameLedCard: some View {
        HStack(alignment: .center, spacing: AppTheme.Spacing.md) {
            FriendSharedMapOwnerAvatarView(
                displayName: row.friendDisplayName,
                photoURL: row.friendPhotoURL,
                diameter: 40
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(row.friendDisplayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                    .lineLimit(1)
                Text(TripDetailBuddyActivitiesPresentation.subtitleLine(for: row))
                    .font(.caption)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: kindSymbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.accent)
                .accessibilityHidden(true)
        }
        .padding(LogbookActivityRowLayout.cardPadding)
        .background {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius, style: .continuous)
                .fill(AppTheme.Colors.surfaceElevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: LogbookActivityRowLayout.cardCornerRadius, style: .continuous)
                .stroke(AppTheme.Colors.tabUnselected.opacity(0.12), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(row.friendDisplayName), \(TripDetailBuddyActivitiesPresentation.subtitleLine(for: row))"
        )
    }

    private var cornerAvatar: some View {
        TripAllSharerAvatars(
            badges: [
                TripActivitySharePresentation.TripAllSharerBadge(
                    id: row.friendUID,
                    displayName: row.friendDisplayName,
                    photoURL: row.friendPhotoURL,
                    isViewer: false
                )
            ]
        )
        .padding(6)
    }

    private func sharedMediaThumbnail(
        _ item: FriendSharedMediaPresentation.DisplayItem,
        extent: CGFloat
    ) -> some View {
        let side = max(extent, DiveActivityMediaPresentation.logbookRowMediaPreviewMinExtent)
        return ZStack {
            FriendSharedMediaImageView(
                item: item,
                fidelity: .thumbnailOnly,
                showsVideoBadge: false
            )
            if item.kind == .video {
                Image(systemName: "play.circle.fill")
                    .font(.caption.weight(.semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.35))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: side, height: side)
        .clipShape(
            RoundedRectangle(
                cornerRadius: DiveActivityMediaPresentation.logbookRowMediaPreviewCornerRadius,
                style: .continuous
            )
        )
        .accessibilityLabel(item.kind == .video ? "Shared video preview" : "Shared photo preview")
    }

    private func accessibilityLabelText(
        for content: TripDetailBuddyActivitiesPresentation.AllActivityCardContent
    ) -> String {
        var parts = [row.friendDisplayName, content.title]
        if let label = content.diveNumberLabel {
            if label == "-" {
                parts.append("Dive none")
            } else {
                let number = label.hasPrefix("#") ? String(label.dropFirst()) : label
                parts.append("Dive \(number)")
            }
        }
        if !content.detailLine.isEmpty {
            parts.append(content.detailLine)
        }
        if let media = content.featuredMedia {
            parts.append(media.kind == .video ? "Video" : "Photo")
        }
        return parts.joined(separator: ", ")
    }
}

private struct TripAllBuddyRowTextColumnHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
