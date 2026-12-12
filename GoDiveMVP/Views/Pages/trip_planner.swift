import SwiftData
import SwiftUI

/// Lists planned **`DiveTrip`** rows for the signed-in profile; new trips are created from a sheet.
struct TripPlannerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openTripDetail) private var openTripDetail
    @Environment(\.openTripDetailMedia) private var openTripDetailMedia
    @Environment(AccountSession.self) private var accountSession

    @Query(
        sort: [
            SortDescriptor(\DiveTrip.startDate, order: .reverse),
            SortDescriptor(\DiveTrip.createdAt, order: .reverse),
        ]
    )
    private var allTrips: [DiveTrip]
    @Query(
        sort: [
            SortDescriptor(\DiveActivity.startTime, order: .reverse),
            SortDescriptor(\DiveActivity.id, order: .forward),
        ]
    )
    private var diveActivities: [DiveActivity]

    @State private var showsAddTripSheet = false
    /// Buddy shared media for shared trips, filled after the list is on screen.
    @State private var sharedCarouselMediaByTripID: [UUID: [TripPlannerListCarouselSlide.SharedMedia]] = [:]

    private var ownerProfileID: UUID? {
        accountSession.currentProfile?.id
    }

    private var ownedTrips: [DiveTrip] {
        guard let ownerID = ownerProfileID else { return [] }
        return allTrips.filter { $0.ownerProfileID == ownerID }
    }

    private var tripListSections: [TripPlannerListSection] {
        TripPlannerPresentation.listSections(from: ownedTrips)
    }

    private var ownedDiveActivities: [DiveActivity] {
        guard let ownerID = ownerProfileID else { return [] }
        return diveActivities.filter { $0.ownerProfileID == ownerID }
    }

    private var autoLinkSyncToken: String {
        let tripPart = ownedTrips.map { "\($0.id.uuidString)-\($0.activityLinks.count)" }.joined(separator: ",")
        let divePart = ownedDiveActivities.map(\.id.uuidString).joined(separator: ",")
        return "\(tripPart)|\(divePart)"
    }

    var body: some View {
        AppPage(
            title: TripPlannerPresentation.pageTitle,
            showsBackButton: true,
            showsBrandWordmark: false,
            scrollContentUnderHeader: true,
            collapsibleInlineTitleHeader: true,
            trailingContent: {
                addTripToolbarButton
            },
            content: {
                if ownedTrips.isEmpty {
                    AppScrollUnderHeaderEmptyState {
                        emptyTripsState
                    }
                } else {
                    tripsList
                }
            }
        )
        .hidesBottomTabBarWhenPushed()
        .sheet(isPresented: $showsAddTripSheet) {
            TripAddSheetView(ownerProfileID: ownerProfileID) {
                showsAddTripSheet = false
            }
        }
        .task(id: autoLinkSyncToken) {
            syncStartedTripActivityLinks()
        }
        .task(id: sharedCarouselLoadToken) {
            await loadSharedCarouselMedia()
        }
        .accessibilityIdentifier("TripPlanner.Root")
    }

    private func syncStartedTripActivityLinks() {
        guard let ownerProfileID else { return }
        _ = try? DiveTripActivityLinking.applyAutoLinkForOwner(
            ownerProfileID: ownerProfileID,
            trips: ownedTrips,
            activities: ownedDiveActivities,
            modelContext: modelContext
        )
    }

    private var addTripToolbarButton: some View {
        Button {
            showsAddTripSheet = true
        } label: {
            Image(systemName: "plus")
                .appToolbarIconButtonLabel()
        }
        .appStandaloneIconButtonStyle()
        .accessibilityLabel(TripPlannerPresentation.addTripToolbarAccessibilityLabel)
        .accessibilityIdentifier("TripPlanner.AddNew")
    }

    private var emptyTripsState: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            Image(systemName: TripPlannerPresentation.exploreChromeSystemImage)
                .font(.system(size: 40))
                .foregroundStyle(AppTheme.Colors.accent.opacity(0.85))

            Text(TripPlannerPresentation.emptyStateTitle)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)

            Text(TripPlannerPresentation.emptyStateMessage)
                .font(.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppTheme.Spacing.lg)
        .accessibilityIdentifier("TripPlanner.EmptyState")
    }

    private func linkedActivities(for trip: DiveTrip) -> [DiveActivity] {
        DiveTripPresentation.linkedDiveActivities(for: trip)
            .filter { activity in
                ownedDiveActivities.contains { $0.id == activity.id }
            }
    }

    private var tripsList: some View {
        AppScrollUnderHeaderList(listAccessibilityIdentifier: "TripPlanner.List") {
            ForEach(tripListSections) { section in
                Section {
                    ForEach(section.trips, id: \.id) { trip in
                        let linked = linkedActivities(for: trip)
                        let mediaIDs = TripDetailMediaPresentation.linkedMediaItems(from: linked).map(\.id)
                        let slides = TripPlannerPresentation.carouselSlides(
                            tripID: trip.id,
                            localMediaIDs: mediaIDs,
                            sharedMedia: sharedCarouselMediaByTripID[trip.id] ?? []
                        )
                        let buddyStrip = TripPlannerPresentation.buddyAvatarStrip(
                            buddies: DiveTripPlannedBuddyLinking.plannedBuddies(for: trip).map { buddy in
                                let sources = DiveBuddyAvatarChipPresentation.sources(for: buddy)
                                return TripPlannerListBuddyAvatar(
                                    id: buddy.id,
                                    displayName: buddy.displayName,
                                    profilePhoto: sources.localProfilePhoto,
                                    showsGoDiveUserPin: DiveBuddyFriendLinkPresentation.isLinkedFriend(buddy),
                                    photoURL: sources.photoURL
                                )
                            }
                        )
                        let rowData = TripPlannerPresentation.listRowDisplayData(
                            for: trip,
                            phase: section.phase,
                            previewMediaPhotoID: slides.compactMap(\.localPhotoID).first,
                            linkedDiveCount: linked.count,
                            buddyAvatars: buddyStrip.visible,
                            buddyOthersLabel: buddyStrip.othersLabel,
                            carouselMediaPhotoIDs: slides.compactMap(\.localPhotoID),
                            carouselSlides: slides
                        )
                        tripListRow(trip: trip, rowData: rowData)
                    }
                } header: {
                    TripPlannerListSectionHeader(
                        title: TripPlannerPresentation.sectionTitle(for: section.phase)
                    )
                    .accessibilityIdentifier("TripPlanner.Section.\(section.phase.rawValue.capitalized)")
                }
            }
        }
    }

    private func tripListRow(trip: DiveTrip, rowData: TripPlannerListRowDisplayData) -> some View {
        TripPlannerListRow(
            tripID: trip.id,
            data: rowData,
            onOpenTrip: openTripDetail.map { open in
                { open(trip.id) }
            },
            onTapMediaPreview: { mediaID in
                openTripMedia(tripID: trip.id, mediaID: mediaID)
            },
            onTapSharedMedia: openTripDetail.map { open in
                { open(trip.id) }
            }
        )
        .listRowInsets(tripCardRowInsets)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var tripCardRowInsets: EdgeInsets {
        EdgeInsets(
            top: 0,
            leading: AppScrollUnderHeaderListLayout.horizontalListRowInset,
            bottom: AppTheme.Spacing.sm,
            trailing: AppScrollUnderHeaderListLayout.horizontalListRowInset
        )
    }

    private var sharedCarouselLoadToken: String {
        ownedTrips.map { trip in
            let buddyUIDs = DiveTripPlannedBuddyLinking.plannedBuddies(for: trip)
                .compactMap { DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: $0) }
                .sorted()
                .joined(separator: ",")
            return [
                trip.id.uuidString,
                isSharedTrip(trip) ? "1" : "0",
                trip.sharedTripSourceID ?? "",
                trip.sharedFromFirebaseUID ?? "",
                trip.sharedWithFriendUIDs.sorted().joined(separator: ","),
                trip.tripShareAcceptedFriendUIDs.sorted().joined(separator: ","),
                trip.tripShareStatusRaw ?? "",
                buddyUIDs,
            ].joined(separator: ":")
        }.joined(separator: "|")
    }

    private func isSharedTrip(_ trip: DiveTrip) -> Bool {
        TripActivitySharePresentation.isSharedTrip(
            isAcceptedInvitee: DiveTripShareLineagePresentation.isAcceptedInvite(trip),
            sharedWithFriendCount: trip.sharedWithFriendUIDs.count,
            goDiveBuddyCount: TripActivitySharePresentation.goDiveBuddyCount(
                linkedUIDs: DiveTripPlannedBuddyLinking.plannedBuddies(for: trip).map {
                    DiveBuddyFriendLinkPresentation.linkedFirebaseUID(for: $0)
                }
            )
        )
    }

    private func loadSharedCarouselMedia() async {
        let trips = ownedTrips.filter { isSharedTrip($0) }
        guard !trips.isEmpty else {
            if !sharedCarouselMediaByTripID.isEmpty {
                sharedCarouselMediaByTripID = [:]
            }
            return
        }
        var loaded: [UUID: [TripPlannerListCarouselSlide.SharedMedia]] = [:]
        loaded.reserveCapacity(trips.count)
        for trip in trips {
            if Task.isCancelled { return }
            let rows = await TripDetailBuddyActivitiesFetch.loadSharedTripRows(for: trip)
            if Task.isCancelled { return }
            let media = TripPlannerPresentation.sharedCarouselMedia(from: rows)
            if !media.isEmpty {
                loaded[trip.id] = media
            }
        }
        guard !Task.isCancelled else { return }
        if sharedCarouselMediaByTripID != loaded {
            sharedCarouselMediaByTripID = loaded
        }
    }

    private func openTripMedia(tripID: UUID, mediaID: UUID) {
        let launch = TripDetailTripMediaLaunch(tripID: tripID, mediaID: mediaID)
        if let openTripDetailMedia {
            openTripDetailMedia(launch)
        } else {
            openTripDetail?(tripID)
        }
    }
}

// MARK: - Section header

private struct TripPlannerListSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.tabUnselected)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, AppTheme.Spacing.sm)
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview {
    TripPlannerView()
        .environment(AccountSession.shared)
        .modelContainer(try! AppSwiftDataSchema.makeContainer(isStoredInMemoryOnly: true))
}
