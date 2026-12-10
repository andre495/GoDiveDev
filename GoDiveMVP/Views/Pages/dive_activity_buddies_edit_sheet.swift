import Contacts
import SwiftData
import SwiftUI

/// Tag **`DiveBuddy`** roster rows on this dive — roster picker + **+** to create a new buddy.
struct DiveActivityBuddiesEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AccountSession.self) private var accountSession

    @Bindable var activity: DiveActivity

    @Query private var ownedBuddies: [DiveBuddy]

    @State private var showsAddBuddySheet = false
    @State private var draftTaggedBuddyIDs: Set<UUID> = []
    @State private var draftRosterOverrides: [UUID: DiveBuddy] = [:]
    @State private var searchQuery = ""
    @State private var showsUnrecordedShare = false
    @State private var shareStatusByUID: [String: ActivityShareInviteMapping.InviteStatus] = [:]
    @FocusState private var isSearchFocused: Bool

    init(activity: DiveActivity) {
        self._activity = Bindable(wrappedValue: activity)
        let filterOwnerID = activity.ownerProfileID
        _ownedBuddies = Query(
            filter: #Predicate<DiveBuddy> { $0.ownerProfileID == filterOwnerID },
            sort: [SortDescriptor(\DiveBuddy.displayName, order: .forward)]
        )
    }

    private var rosterByID: [UUID: DiveBuddy] {
        var map = Dictionary(uniqueKeysWithValues: ownedBuddies.map { ($0.id, $0) })
        for (id, buddy) in draftRosterOverrides {
            map[id] = buddy
        }
        return map
    }

    /// GoDive friends (linked Firebase UID) first, then alphabetical.
    private var rosterBuddiesSorted: [DiveBuddy] {
        ownedBuddies.sorted { lhs, rhs in
            let leftLinked = lhs.linkedFirebaseUID != nil
            let rightLinked = rhs.linkedFirebaseUID != nil
            if leftLinked != rightLinked { return leftLinked && !rightLinked }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private var filteredBuddies: [DiveBuddy] {
        rosterBuddiesSorted.filter {
            TaggingSheetSelectionPresentation.matchesSearchQuery($0.displayName, query: searchQuery)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !goDiveShareBuddies.isEmpty {
                    Button(ActivityShareInviteMapping.sharePromptTitleDive) {
                        showsUnrecordedShare = true
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AppTheme.Spacing.lg)
                    .padding(.vertical, AppTheme.Spacing.md)
                    .accessibilityIdentifier("DiveBuddiesEditSheet.ShareUnrecorded")
                }
                if ownedBuddies.isEmpty {
                    emptyRoster
                } else if filteredBuddies.isEmpty {
                    ContentUnavailableView.search(text: searchQuery)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    buddyList
                }

                TaggingSheetBottomSearchChrome(
                    searchText: $searchQuery,
                    isSearchFocused: $isSearchFocused,
                    placeholder: "Search buddies",
                    searchFieldAccessibilityIdentifier: "DiveBuddiesEditSheet.SearchField",
                    cancelAccessibilityIdentifier: "DiveBuddiesEditSheet.SearchCancel"
                )
            }
            .taggingSheetToolbar(
                cancelAccessibilityIdentifier: "DiveBuddiesEditSheet.Cancel",
                doneAccessibilityIdentifier: "DiveBuddiesEditSheet.Done",
                plusAccessibilityIdentifier: "DiveBuddiesEditSheet.AddBuddy",
                plusAccessibilityLabel: "Add buddy",
                onCancel: { dismiss() },
                onDone: {
                    commitDraftTaggedBuddies()
                    dismiss()
                },
                onPlus: { showsAddBuddySheet = true }
            )
        }
        .diveActivityOverviewPanelModalSheetPresentation()
        .onAppear(perform: reloadDraftTaggedBuddyIDs)
        .sheet(isPresented: $showsAddBuddySheet) {
            DiveActivityAddBuddySheet(
                activity: activity,
                deferActivityTagging: true,
                onBuddyCreated: { buddy in
                    draftTaggedBuddyIDs.insert(buddy.id)
                    draftRosterOverrides[buddy.id] = buddy
                }
            )
        }
        .accessibilityIdentifier("DiveBuddiesEditSheet.Root")
        .task(id: shareRecipientKey) {
            await reloadShareStatuses()
        }
        .onReceive(NotificationCenter.default.publisher(for: .activityShareInvitesDidChange)) { _ in
            Task { await reloadShareStatuses() }
        }
        .sheet(isPresented: $showsUnrecordedShare) {
            ActivityShareUnrecordedBuddySheet(
                title: ActivityShareInviteMapping.sharePromptTitleDive,
                buddies: goDiveShareBuddies
            ) { buddyUID, shareNotes, shareMedia in
                await shareUnrecorded(
                    buddyUID: buddyUID,
                    shareNotes: shareNotes,
                    shareMedia: shareMedia
                )
            }
        }
    }

    private var goDiveShareBuddies: [ActivityShareBuddyCandidate] {
        var seen: Set<String> = []
        return ownedBuddies.compactMap { buddy in
            let uid = buddy.linkedFirebaseUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !uid.isEmpty, seen.insert(uid).inserted else { return nil }
            return ActivityShareBuddyCandidate(id: uid, displayName: buddy.displayName)
        }
    }

    private func shareUnrecorded(buddyUID: String, shareNotes: Bool, shareMedia: Bool) async -> String? {
        do {
            try await ActivityShareInviteSync.send(
                dive: activity,
                recipientUID: buddyUID,
                shareNotes: shareNotes,
                shareMedia: shareMedia,
                sharerDisplayName: accountSession.currentProfile?.displayName,
                modelContext: modelContext
            )
            tagUnrecordedShare(buddyUID: buddyUID)
            await reloadShareStatuses()
            if shareStatusByUID[buddyUID] == nil {
                shareStatusByUID[buddyUID] = .pending
            }
            return nil
        } catch {
            return ActivityShareInviteMapping.sendFailedMessage
        }
    }

    private var emptyRoster: some View {
        Text("No buddies in your roster yet. Tap + to add someone and tag them on this dive.")
            .font(.body)
            .foregroundStyle(AppTheme.Colors.tabUnselected)
            .multilineTextAlignment(.center)
            .padding(AppTheme.Spacing.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("DiveBuddiesEditSheet.EmptyRoster")
    }

    private var buddyList: some View {
        TaggingSheetListChrome {
            ForEach(Array(filteredBuddies.enumerated()), id: \.element.id) { index, buddy in
                TaggingSheetListRowContainer(showsDivider: index < filteredBuddies.count - 1) {
                    TaggingSheetSelectionRow(
                        title: buddy.displayName,
                        subtitle: rosterSubtitle(for: buddy),
                        isSelected: isBuddyTaggedOnDive(buddy),
                        accessibilityValueSelected: "Tagged on this dive",
                        accessibilityValueUnselected: "Not on this dive",
                        onTap: { toggleBuddyOnDive(buddy) },
                        leading: {
                            ProfileAvatarView(
                                profilePhoto: buddy.profilePhoto,
                                diameter: TaggingSheetSelectionPresentation.leadingArtDiameter,
                                iconFont: .callout,
                                placeholderInitials: DiveBuddyPresentation.initials(from: buddy.displayName)
                            )
                        }
                    )
                    .accessibilityIdentifier("DiveBuddiesEditSheet.RosterRow.\(buddy.id.uuidString)")
                }
            }
        }
    }

    private var shareRecipientKey: String {
        ownedBuddies.compactMap { linkedUID($0.linkedFirebaseUID) }.sorted().joined(separator: "|")
    }

    private func linkedUID(_ raw: String?) -> String? {
        let uid = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return uid.isEmpty ? nil : uid
    }

    private func rosterSubtitle(for buddy: DiveBuddy) -> String? {
        if let uid = linkedUID(buddy.linkedFirebaseUID),
           let caption = ActivityShareInviteMapping.buddyTagCaption(for: shareStatusByUID[uid]) {
            return caption
        }
        return linkedUID(buddy.linkedFirebaseUID) == nil ? nil : "GoDive friend"
    }

    private func reloadShareStatuses() async {
        let fetched = await ActivityShareInviteSync.outgoingStatuses(
            sourceActivityID: activity.id.uuidString,
            recipientUIDs: ownedBuddies.compactMap { linkedUID($0.linkedFirebaseUID) }
        )
        var next = shareStatusByUID
        for (uid, status) in fetched {
            next[uid] = status
        }
        shareStatusByUID = next
    }

    private func tagUnrecordedShare(buddyUID: String) {
        guard let buddy = ownedBuddies.first(where: { linkedUID($0.linkedFirebaseUID) == buddyUID }) else { return }
        draftTaggedBuddyIDs.insert(buddy.id)
        DiveBuddyActivityAssociation.tagBuddy(buddy, on: activity, modelContext: modelContext)
        try? modelContext.save()
    }

    private func reloadDraftTaggedBuddyIDs() {
        draftTaggedBuddyIDs = DiveBuddyActivityTagDraftPresentation.taggedBuddyIDs(on: activity)
    }

    private func isBuddyTaggedOnDive(_ buddy: DiveBuddy) -> Bool {
        draftTaggedBuddyIDs.contains(buddy.id)
    }

    private func toggleBuddyOnDive(_ buddy: DiveBuddy) {
        if draftTaggedBuddyIDs.contains(buddy.id) {
            draftTaggedBuddyIDs.remove(buddy.id)
        } else {
            draftTaggedBuddyIDs.insert(buddy.id)
        }
    }

    private func commitDraftTaggedBuddies() {
        DiveBuddyActivityTagDraftPresentation.apply(
            draftTaggedBuddyIDs: draftTaggedBuddyIDs,
            to: activity,
            rosterByID: rosterByID,
            modelContext: modelContext
        )
        try? modelContext.save()
    }
}
