import SwiftUI

/// Equal-width Liquid Glass segments — same chrome as the logbook Me / Buddies control.
struct TripDetailSegmentToggle: View {
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let segments: [Segment]
    let selectedID: String
    let onSelect: (String) -> Void

    struct Segment: Identifiable, Equatable {
        let id: String
        let title: String
        let systemImage: String
        let accessibilityIdentifier: String
    }

    private var equalSegmentWidth: CGFloat {
        LogbookFeedScopeTogglePresentation.equalSegmentWidth(titles: segments.map(\.title))
    }

    var body: some View {
        HStack(spacing: LogbookFeedScopeTogglePresentation.interSegmentSpacing) {
            ForEach(segments) { segment in
                segmentButton(segment)
            }
        }
        .padding(LogbookFeedScopeTogglePresentation.shellPadding)
        .glassEffect(
            .regular,
            in: .rect(cornerRadius: LogbookFeedScopeTogglePresentation.shellCornerRadius)
        )
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func segmentButton(_ segment: Segment) -> some View {
        let isSelected = selectedID == segment.id
        return Button {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                onSelect(segment.id)
            }
        } label: {
            HStack(spacing: LogbookFeedScopeTogglePresentation.iconTitleSpacing) {
                Image(systemName: segment.systemImage)
                    .font(.caption.weight(.semibold))
                Text(segment.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, LogbookFeedScopeTogglePresentation.segmentHorizontalPadding)
            .frame(
                width: equalSegmentWidth,
                height: LogbookFeedScopeTogglePresentation.segmentHeight,
                alignment: .center
            )
            .contentShape(Rectangle())
            .foregroundStyle(isSelected ? AppTheme.Colors.tabSelected : AppTheme.Colors.tabUnselected)
            .background {
                if isSelected {
                    RoundedRectangle(
                        cornerRadius: LogbookFeedScopeTogglePresentation.segmentCornerRadius,
                        style: .continuous
                    )
                    .fill(AppTheme.Colors.surfaceElevated.opacity(0.92))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(segment.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(segment.accessibilityIdentifier)
    }
}
