import SwiftUI

/// Same-outing cluster on trip All: each person’s activity uses the Me card, plus Leave when you are in it.
struct ActivityGroupCardView<Card: View>: View {
    let group: ActivityGroupMatching.Group
    var onLeave: () -> Void
    var card: (ActivityGroupMatching.Participant) -> Card

    init(
        group: ActivityGroupMatching.Group,
        onLeave: @escaping () -> Void,
        @ViewBuilder card: @escaping (ActivityGroupMatching.Participant) -> Card
    ) {
        self.group = group
        self.onLeave = onLeave
        self.card = card
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            ForEach(orderedParticipants) { participant in
                card(participant)
            }
            if group.includesViewer {
                Button("Leave group", action: onLeave)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.accent)
                    .accessibilityIdentifier("ActivityGroupCard.Leave")
            }
        }
        .accessibilityIdentifier("ActivityGroupCard")
    }

    private var orderedParticipants: [ActivityGroupMatching.Participant] {
        group.participants.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start > rhs.start }
            return lhs.id < rhs.id
        }
    }
}
