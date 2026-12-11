import SwiftUI

/// Buddy Feed match for two or more friends. Header stays visible; expanded rows sit underneath
/// the same accent rail as a logbook trip section.
struct BuddyFeedFriendMatchSection<Activities: View>: View {
    let group: ActivityGroupMatching.Group
    @ViewBuilder var activities: () -> Activities

    @State private var isExpanded = false

    var body: some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.md) {
            LogbookTripGroupRail(accentColor: accentColor)

            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                header

                if isExpanded {
                    activities()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("BuddyFeed.FriendMatch")
    }

    private var accentColor: Color {
        LogbookTripGroupAccentPalette.color(at: accentIndex)
    }

    private var accentIndex: Int {
        var hasher = Hasher()
        hasher.combine(group.id)
        let count = LogbookTripGroupAccentPalette.palette.count
        guard count > 0 else { return 0 }
        return abs(hasher.finalize()) % count
    }

    private var header: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(alignment: .top, spacing: AppTheme.Spacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: group.headerLine)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(group.headerLine)
        .accessibilityHint(isExpanded ? "Collapse activities" : "Expand activities")
        .accessibilityIdentifier("BuddyFeed.FriendMatch.Header")
    }

    private var subtitle: String {
        var parts = [ActivityGroupMatching.sharedWhenLine(start: group.earliestStart)]
        if let site = group.siteName?.trimmingCharacters(in: .whitespacesAndNewlines), !site.isEmpty {
            parts.append(site)
        }
        return parts.joined(separator: " · ")
    }
}
