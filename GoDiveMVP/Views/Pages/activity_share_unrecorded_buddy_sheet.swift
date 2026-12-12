import SwiftUI

struct ActivityShareBuddyCandidate: Identifiable, Equatable, Sendable {
    var id: String
    var displayName: String
}

/// Tag-buddies option that invites a GoDive friend who did not record this activity.
struct ActivityShareUnrecordedBuddySheet: View {
    let title: String
    let buddies: [ActivityShareBuddyCandidate]
    var onShare: (String, Bool, Bool) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedBuddyID: String?
    @State private var shareNotes = false
    @State private var shareMedia = false
    @State private var isSending = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(buddies) { buddy in
                        Button {
                            selectedBuddyID = buddy.id
                        } label: {
                            HStack {
                                Text(buddy.displayName)
                                    .foregroundStyle(AppTheme.Colors.textPrimary)
                                Spacer()
                                if selectedBuddyID == buddy.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(AppTheme.Colors.accent)
                                }
                            }
                        }
                        .accessibilityIdentifier("ActivityShareUnrecorded.Buddy.\(buddy.id)")
                    }
                }

                if selectedBuddyID != nil {
                    Section {
                        Toggle(ActivityShareInviteMapping.shareNotesPrompt, isOn: $shareNotes)
                            .accessibilityIdentifier("ActivityShareUnrecorded.ShareNotes")
                        Toggle(ActivityShareInviteMapping.shareMediaPrompt, isOn: $shareMedia)
                            .accessibilityIdentifier("ActivityShareUnrecorded.ShareMedia")
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ActivityShareInviteMapping.shareButtonTitle) {
                        Task { await share() }
                    }
                    .disabled(selectedBuddyID == nil || isSending)
                    .accessibilityIdentifier("ActivityShareUnrecorded.Share")
                }
            }
        }
        .diveActivityOverviewPanelModalSheetPresentation()
        .accessibilityIdentifier("ActivityShareUnrecorded.Root")
    }

    private func share() async {
        guard let selectedBuddyID, !isSending else { return }
        isSending = true
        defer { isSending = false }
        let failure = await onShare(selectedBuddyID, shareNotes, shareMedia)
        if let failure {
            errorMessage = failure
        } else {
            dismiss()
        }
    }
}

/// Accept or decline a pending copy of someone else’s activity.
struct ActivityShareInvitePrompt: View {
    let invite: ActivityShareInviteMapping.InviteSnapshot
    var dismissesOnFinish: Bool = true
    var onAccept: () async -> String?
    var onDecline: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            Text(ActivityShareInviteMapping.notificationMessage(
                displayName: invite.sharerDisplayName ?? "A buddy",
                kind: invite.payload.activityKind
            ))
            .font(.body.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.textPrimary)

            Text(ActivityGroupMatching.sharedWhenLine(start: invite.payload.startTime))
                .font(.subheadline)
                .foregroundStyle(AppTheme.Colors.secondaryText)

            if let site = invite.payload.siteName, !site.isEmpty {
                Text(site)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }

            HStack {
                Button(ActivityShareInviteMapping.declineButtonTitle) {
                    Task {
                        isWorking = true
                        await onDecline()
                        isWorking = false
                        if dismissesOnFinish { dismiss() }
                    }
                }
                .disabled(isWorking)

                Spacer()

                Button(ActivityShareInviteMapping.acceptButtonTitle) {
                    Task {
                        isWorking = true
                        let failure = await onAccept()
                        isWorking = false
                        if let failure {
                            errorMessage = failure
                        } else if dismissesOnFinish {
                            dismiss()
                        }
                    }
                }
                .disabled(isWorking)
                .accessibilityIdentifier("ActivityShareInvite.Accept")
            }
        }
        .padding(AppTheme.Spacing.lg)
        .accessibilityIdentifier("ActivityShareInvite.Prompt")
    }
}

/// Accept / Decline at the top of a friend’s map sheet while their “did not record” invite is pending.
struct ActivityShareInviteMapBanner: View {
    let invite: ActivityShareInviteMapping.InviteSnapshot
    var errorMessage: String?
    var isBusy: Bool = false
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            Text(GoDiveActivityShareInvitePushPresentation.pushTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
            Text(GoDiveActivityShareInvitePushPresentation.notificationBody(
                displayName: invite.sharerDisplayName ?? "",
                kind: invite.payload.activityKind
            ))
            .font(.footnote)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: AppTheme.Spacing.sm) {
                Button(ActivityShareInviteMapping.declineButtonTitle, role: .destructive) {
                    onDecline()
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)
                .accessibilityIdentifier("ActivityShareInvite.MapBanner.Decline")

                Button(ActivityShareInviteMapping.acceptButtonTitle) {
                    onAccept()
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.Colors.accent)
                .disabled(isBusy)
                .accessibilityIdentifier("ActivityShareInvite.MapBanner.Accept")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(AppTheme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AppTheme.Colors.surfaceElevated)
        )
        .accessibilityIdentifier("ActivityShareInvite.MapBanner")
    }
}
