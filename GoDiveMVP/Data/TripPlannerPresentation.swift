import Foundation

/// Lifecycle bucket for the Trips list (**`TripPlannerView`**).
enum TripPlannerListPhase: String, Sendable, CaseIterable, Identifiable {
    case upcoming
    case active
    case past

    var id: String { rawValue }
}

struct TripPlannerListSection: Identifiable {
    let phase: TripPlannerListPhase
    let trips: [DiveTrip]

    var id: TripPlannerListPhase { phase }
}

struct TripPlannerListBuddyAvatar: Equatable, Sendable, Identifiable {
    let id: UUID
    let displayName: String
    let profilePhoto: Data?
    let showsGoDiveUserPin: Bool
    var photoURL: String? = nil
}

/// One row on **`TripPlannerView`** — title, dates, countries, buddies, dive count, and optional media.
struct TripPlannerListRowDisplayData: Equatable, Sendable {
    let title: String
    let dateRangeLine: String
    let countriesLine: String?
    let linkedDiveCountLabel: String?
    /// Dive count for the signed-in user, shown on the Trips list card for every phase.
    var listCardDiveCountLabel: String = ""
    let previewMediaPhotoID: UUID?
    /// Pending trip-share invite badge (invitee copies only).
    let inviteBadgeTitle: String?
    var buddyAvatars: [TripPlannerListBuddyAvatar] = []
    var buddyOthersLabel: String? = nil
    /// Pages in the card carousel. Empty hides it. One page shows at a time.
    var carouselMediaPhotoIDs: [UUID] = []

    var secondaryDetailLine: String {
        TripPlannerPresentation.listRowSecondaryDetail(
            dateRange: dateRangeLine,
            countriesLine: countriesLine
        )
    }
}

/// Copy and chrome for the Explore → Trip Planner flow.
enum TripPlannerPresentation: Sendable {
    nonisolated static let pageTitle = "Trips"
    nonisolated static let exploreChromeAccessibilityLabel = "Plan a trip"
    nonisolated static let exploreChromeSystemImage = "airplane"
    nonisolated static let newTripSheetTitle = "Plan a trip"
    nonisolated static let tripNameSectionTitle = "Trip name"
    nonisolated static let tripNameFieldPlaceholder = "e.g. Bonaire 2026"
    nonisolated static let countriesEmptySelectionMessage = "None selected yet"
    nonisolated static let addCountriesButtonTitle = "Add countries"
    nonisolated static let addCountriesAccessibilityLabel = "Add countries to trip"
    nonisolated static let countriesPickerSearchPrompt = "Search countries"
    nonisolated static let countriesPickerFooter =
        "Tap countries to add or remove them. Changes save when you tap Done."
    nonisolated static let countriesPickerEmptySearchMessage = "No countries match your search."
    nonisolated static let buddiesSectionTitle = "Buddies"
    nonisolated static let addBuddiesButtonTitle = "Add buddies"
    nonisolated static let addBuddiesAccessibilityLabel = "Add buddies to trip"
    nonisolated static let buddiesEmptySelectionMessage = "None selected yet"
    nonisolated static let newTripFormFooterHint =
        "Name the trip, pick countries and dates, and optionally invite buddies."
    nonisolated static let editTripSheetTitle = "Edit trip"
    nonisolated static let addTripBuddiesAccessibilityIdentifier = "TripAddSheet.AddBuddies"
    nonisolated static let editTripBuddiesAccessibilityIdentifier = "TripEditSheet.AddBuddies"
    nonisolated static let addTripCountriesAccessibilityIdentifier = "TripAddSheet.AddCountries"
    nonisolated static let editTripCountriesAccessibilityIdentifier = "TripEditSheet.AddCountries"
    nonisolated static let countryPickerCancelAccessibilityIdentifier = "TripCountryPicker.Cancel"
    nonisolated static let countryPickerDoneAccessibilityIdentifier = "TripCountryPicker.Done"
    nonisolated static let addTripCancelAccessibilityIdentifier = "TripAddSheet.Cancel"
    nonisolated static let addTripDoneAccessibilityIdentifier = "TripAddSheet.Done"
    nonisolated static let editTripCancelAccessibilityIdentifier = "TripEditSheet.Cancel"
    nonisolated static let editTripDoneAccessibilityIdentifier = "TripEditSheet.Done"
    nonisolated static let addTripToolbarAccessibilityLabel = "Plan a new trip"
    nonisolated static let editTripToolbarAccessibilityLabel = "Edit trip"
    nonisolated static let deleteTripConfirmationTitle = "Delete trip?"
    nonisolated static let upcomingSectionTitle = "Upcoming"
    nonisolated static let activeSectionTitle = "Active"
    nonisolated static let pastSectionTitle = "Past"
    nonisolated static func deleteTripConfirmationMessage(displayTitle: String) -> String {
        "This removes \(displayTitle) and unlinks it from your logbook dives. This cannot be undone."
    }
    nonisolated static let emptyStateTitle = "No trips planned"
    nonisolated static let emptyStateMessage = "Tap + in the corner to plan your first trip."

    nonisolated static func sectionTitle(for phase: TripPlannerListPhase) -> String {
        switch phase {
        case .upcoming:
            return upcomingSectionTitle
        case .active:
            return activeSectionTitle
        case .past:
            return pastSectionTitle
        }
    }

    nonisolated static func lifecyclePhase(
        for trip: DiveTrip,
        referenceDate: Date = .now,
        calendar: Calendar = .current
    ) -> TripPlannerListPhase {
        if !DiveTripActivityLinking.hasStarted(
            trip: trip,
            referenceDate: referenceDate,
            calendar: calendar
        ) {
            return .upcoming
        }

        let range = DiveTripDateRange.normalizedRange(
            start: trip.startDate,
            end: trip.endDate,
            calendar: calendar
        )
        let referenceDay = calendar.startOfDay(for: referenceDate)
        if referenceDay <= range.end {
            return .active
        }
        return .past
    }

    nonisolated static func listSections(
        from trips: [DiveTrip],
        referenceDate: Date = .now,
        calendar: Calendar = .current
    ) -> [TripPlannerListSection] {
        var buckets = Dictionary(uniqueKeysWithValues: TripPlannerListPhase.allCases.map { ($0, [DiveTrip]()) })
        for trip in trips {
            let phase = lifecyclePhase(for: trip, referenceDate: referenceDate, calendar: calendar)
            buckets[phase, default: []].append(trip)
        }

        return TripPlannerListPhase.allCases.compactMap { phase in
            let sectionTrips = sortedForSection(
                buckets[phase] ?? [],
                phase: phase,
                calendar: calendar
            )
            guard !sectionTrips.isEmpty else { return nil }
            return TripPlannerListSection(phase: phase, trips: sectionTrips)
        }
    }

    nonisolated static func sortedForList(_ trips: [DiveTrip], calendar: Calendar = .current) -> [DiveTrip] {
        sortedForSection(trips, phase: .past, calendar: calendar)
    }

    nonisolated static func sortedForSection(
        _ trips: [DiveTrip],
        phase: TripPlannerListPhase,
        calendar: Calendar = .current
    ) -> [DiveTrip] {
        switch phase {
        case .upcoming:
            return trips.sorted { lhs, rhs in
                let lhsStart = DiveTripDateRange.normalizedRange(
                    start: lhs.startDate,
                    end: lhs.endDate,
                    calendar: calendar
                ).start
                let rhsStart = DiveTripDateRange.normalizedRange(
                    start: rhs.startDate,
                    end: rhs.endDate,
                    calendar: calendar
                ).start
                if lhsStart != rhsStart { return lhsStart < rhsStart }
                return lhs.createdAt < rhs.createdAt
            }
        case .active:
            return trips.sorted { lhs, rhs in
                let lhsEnd = DiveTripDateRange.normalizedRange(
                    start: lhs.startDate,
                    end: lhs.endDate,
                    calendar: calendar
                ).end
                let rhsEnd = DiveTripDateRange.normalizedRange(
                    start: rhs.startDate,
                    end: rhs.endDate,
                    calendar: calendar
                ).end
                if lhsEnd != rhsEnd { return lhsEnd < rhsEnd }
                let lhsStart = DiveTripDateRange.normalizedRange(
                    start: lhs.startDate,
                    end: lhs.endDate,
                    calendar: calendar
                ).start
                let rhsStart = DiveTripDateRange.normalizedRange(
                    start: rhs.startDate,
                    end: rhs.endDate,
                    calendar: calendar
                ).start
                if lhsStart != rhsStart { return lhsStart > rhsStart }
                return lhs.createdAt > rhs.createdAt
            }
        case .past:
            return trips.sorted { lhs, rhs in
                let lhsStart = DiveTripDateRange.normalizedRange(
                    start: lhs.startDate,
                    end: lhs.endDate,
                    calendar: calendar
                ).start
                let rhsStart = DiveTripDateRange.normalizedRange(
                    start: rhs.startDate,
                    end: rhs.endDate,
                    calendar: calendar
                ).start
                if lhsStart != rhsStart { return lhsStart > rhsStart }
                return lhs.createdAt > rhs.createdAt
            }
        }
    }

    nonisolated static func listRowSubtitle(for trip: DiveTrip) -> String {
        listRowSecondaryDetail(
            dateRange: DiveTripPresentation.formattedDateRange(start: trip.startDate, end: trip.endDate),
            countriesLine: formattedCountries(from: trip.countries)
        )
    }

    nonisolated static func listRowSecondaryDetail(
        dateRange: String,
        countriesLine: String?
    ) -> String {
        if let countriesLine, !countriesLine.isEmpty {
            return "\(dateRange) · \(countriesLine)"
        }
        return dateRange
    }

    nonisolated static let maxVisibleBuddyAvatars = 3
    nonisolated static let carouselExtraMediaCount = 3

    nonisolated static func listRowDisplayData(
        for trip: DiveTrip,
        phase: TripPlannerListPhase,
        previewMediaPhotoID: UUID? = nil,
        linkedDiveCount: Int? = nil,
        buddyAvatars: [TripPlannerListBuddyAvatar] = [],
        buddyOthersLabel: String? = nil,
        carouselMediaPhotoIDs: [UUID] = []
    ) -> TripPlannerListRowDisplayData {
        let dateRange = DiveTripPresentation.formattedDateRange(start: trip.startDate, end: trip.endDate)
        let diveCount = linkedDiveCount ?? trip.activityLinks.count
        return TripPlannerListRowDisplayData(
            title: trip.displayTitle,
            dateRangeLine: dateRange,
            countriesLine: formattedCountries(from: trip.countries),
            linkedDiveCountLabel: showsLinkedDiveCount(for: phase)
                ? linkedDiveCountLabel(count: diveCount)
                : nil,
            listCardDiveCountLabel: linkedDiveCountLabel(count: diveCount),
            previewMediaPhotoID: showsLinkedDiveCount(for: phase) ? previewMediaPhotoID : nil,
            inviteBadgeTitle: DiveTripShareLineagePresentation.isPendingInvite(trip)
                ? DiveTripShareInvitePresentation.pendingListBadgeTitle
                : nil,
            buddyAvatars: Array(buddyAvatars.prefix(maxVisibleBuddyAvatars)),
            buddyOthersLabel: buddyOthersLabel,
            carouselMediaPhotoIDs: carouselMediaPhotoIDs
        )
    }

    /// Page dots when the card can swipe to another photo.
    nonisolated static func showsCarouselPageControl(mediaCount: Int) -> Bool {
        mediaCount > 1
    }

    /// Trip-card media is square (width equals height).
    nonisolated static let listCardMediaAspectRatio: CGFloat = 1

    /// Only the slide on screen in a visible card plays.
    nonisolated static func isListCardSlidePlaybackActive(
        slideID: UUID,
        visibleSlideID: UUID?,
        isCardVisible: Bool
    ) -> Bool {
        isCardVisible && visibleSlideID == slideID
    }

    /// Active trip-card videos loop, same rule as the home carousel.
    nonisolated static func listCardSlideLoopsVideo(isSlidePlaybackActive: Bool) -> Bool {
        HomeMediaCarouselPresentation.shouldLoopCarouselVideo(isPagePlaybackActive: isSlidePlaybackActive)
    }

    /// How long the visible slide stays before the next one. `nil` when a single video should loop in place.
    nonisolated static func listCardAutoAdvanceSeconds(
        isVideo: Bool,
        videoDurationSeconds: Double?,
        slideCount: Int
    ) -> TimeInterval? {
        guard HomeMediaCarouselPresentation.shouldAutoAdvance(slideCount: slideCount) else { return nil }
        if isVideo {
            return HomeMediaCarouselPresentation.videoAutoAdvanceSeconds(
                assetDurationSeconds: videoDurationSeconds,
                slideCount: slideCount
            )
        }
        return HomeMediaCarouselPresentation.photoDisplaySeconds
    }

    struct ListCardSlideAdvance: Equatable, Sendable {
        let index: Int
        /// Last → first jumps without a backward scrub.
        let animates: Bool
    }

    nonisolated static func listCardAdvance(from index: Int, slideCount: Int) -> ListCardSlideAdvance {
        let next = HomeMediaCarouselPresentation.nextIndex(after: index, count: slideCount)
        let animates = !HomeMediaCarouselPresentation.shouldDisableAnimationForAutoAdvanceWrap(
            fromIndex: index,
            toIndex: next,
            slideCount: slideCount
        )
        return ListCardSlideAdvance(index: next, animates: animates)
    }

    /// First id is a stable pick from the trip. Up to three more follow, one page at a time. Empty when the trip has no media.
    nonisolated static func carouselMediaPhotoIDs(tripID: UUID, mediaIDs: [UUID]) -> [UUID] {
        guard !mediaIDs.isEmpty else { return [] }
        let ranked = mediaIDs.enumerated().sorted { lhs, rhs in
            let left = carouselRank(tripID: tripID, mediaID: lhs.element)
            let right = carouselRank(tripID: tripID, mediaID: rhs.element)
            if left != right { return left < right }
            return lhs.offset < rhs.offset
        }
        return Array(ranked.prefix(1 + carouselExtraMediaCount).map(\.element))
    }

    nonisolated static func buddyAvatarStrip(
        buddies: [TripPlannerListBuddyAvatar]
    ) -> (visible: [TripPlannerListBuddyAvatar], othersLabel: String?) {
        (
            visible: Array(buddies.prefix(maxVisibleBuddyAvatars)),
            othersLabel: buddyOthersLabel(additionalCount: max(0, buddies.count - maxVisibleBuddyAvatars))
        )
    }

    nonisolated static func buddyOthersLabel(additionalCount: Int) -> String? {
        switch additionalCount {
        case ..<1:
            nil
        case 1:
            "+1 other"
        default:
            "+\(additionalCount) others"
        }
    }

    private nonisolated static func carouselRank(tripID: UUID, mediaID: UUID) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in tripID.uuidString.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        for byte in mediaID.uuidString.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        return hash
    }

    @MainActor
    static func listRowPreviewMediaPhotoID(
        phase: TripPlannerListPhase,
        linkedActivities: [DiveActivity]
    ) -> UUID? {
        guard showsLinkedDiveCount(for: phase) else { return nil }
        return TripDetailMediaPresentation.linkedMediaItems(from: linkedActivities).first?.id
    }

    nonisolated static func listRowAccessibilityLabel(for row: TripPlannerListRowDisplayData) -> String {
        var parts = [row.title]
        if let linkedDiveCountLabel = row.linkedDiveCountLabel {
            parts.append(linkedDiveCountLabel)
        } else if !row.listCardDiveCountLabel.isEmpty {
            parts.append(row.listCardDiveCountLabel)
        }
        if !row.buddyAvatars.isEmpty {
            parts.append("\(row.buddyAvatars.count) buddies")
        }
        if let buddyOthersLabel = row.buddyOthersLabel {
            parts.append(buddyOthersLabel)
        }
        parts.append(
            listRowSecondaryDetail(
                dateRange: row.dateRangeLine,
                countriesLine: row.countriesLine
            )
        )
        if row.previewMediaPhotoID != nil {
            parts.append("Trip media preview available")
        }
        return parts.joined(separator: ", ")
    }

    nonisolated static func showsLinkedDiveCount(for phase: TripPlannerListPhase) -> Bool {
        switch phase {
        case .upcoming:
            false
        case .active, .past:
            true
        }
    }

    nonisolated static func linkedDiveCountLabel(count: Int) -> String {
        count == 1 ? "1 dive" : "\(count) dives"
    }

    nonisolated static func formattedCountries(from countries: [String]) -> String? {
        let trimmed = countries
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmed.isEmpty else { return nil }
        return trimmed.joined(separator: ", ")
    }
}
