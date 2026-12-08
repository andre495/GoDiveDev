import Foundation
import Testing
@testable import GoDiveMVP

@Suite struct SnorkelActivityMapStatsEditingTests {

    @Test func snorkelMapStats_ownerDetailExposesEdit() {
        #expect(SnorkelActivityMapStatsEditing.mapStatsBoxShowsEditButton(isOwnerDetail: true))
        #expect(SnorkelActivityMapStatsEditing.mapStatsBoxShowsEditButton(isOwnerDetail: false) == false)
    }

    @Test func snorkelMapStats_metricStoresEnteredValuesAndBlankClearsOptionals() {
        let activity = SnorkelActivity(
            source: .manual,
            startTime: Date(timeIntervalSince1970: 1_700_000_000),
            durationMinutes: 20,
            swimDistanceMeters: 80,
            avgTemperatureCelsius: 24,
            maxDepthMeters: 2
        )

        var draft = SnorkelActivityMapStatsEditing.loadDraft(from: activity, displayUnits: .metric)
        #expect(draft.durationText == "20")
        #expect(draft.swimDistanceText == "80.0")
        #expect(draft.maxDepthText == "2.0")
        #expect(draft.avgTemperatureText == "24.0")

        draft.durationText = "45"
        draft.swimDistanceText = "210"
        draft.maxDepthText = "4.5"
        draft.avgTemperatureText = "26.5"
        SnorkelActivityMapStatsEditing.apply(draft, to: activity, displayUnits: .metric)

        #expect(activity.durationMinutes == 45)
        #expect(activity.swimDistanceMeters == 210)
        #expect(activity.maxDepthMeters == 4.5)
        #expect(activity.avgTemperatureCelsius == 26.5)

        draft.durationText = " "
        draft.swimDistanceText = ""
        draft.maxDepthText = "   "
        draft.avgTemperatureText = ""
        SnorkelActivityMapStatsEditing.apply(draft, to: activity, displayUnits: .metric)

        #expect(activity.durationMinutes == 45)
        #expect(activity.swimDistanceMeters == nil)
        #expect(activity.maxDepthMeters == nil)
        #expect(activity.avgTemperatureCelsius == nil)
    }

    @Test func snorkelMapStats_imperialConvertsWithFloatingPointDivision() {
        let feetPerMeter = 3.280839895013123
        let yardsPerMeter = feetPerMeter / 3.0

        let activity = SnorkelActivity(
            source: .manual,
            startTime: Date(timeIntervalSince1970: 1_700_000_000),
            durationMinutes: 12,
            swimDistanceMeters: nil,
            avgTemperatureCelsius: nil,
            maxDepthMeters: nil
        )
        let empty = SnorkelActivityMapStatsEditing.loadDraft(from: activity, displayUnits: .imperial)
        #expect(empty.swimDistanceText.isEmpty)
        #expect(empty.maxDepthText.isEmpty)
        #expect(empty.avgTemperatureText.isEmpty)

        var draft = empty
        draft.durationText = "30"
        draft.swimDistanceText = "100"
        draft.maxDepthText = "10"
        draft.avgTemperatureText = "68"
        SnorkelActivityMapStatsEditing.apply(draft, to: activity, displayUnits: .imperial)

        #expect(activity.durationMinutes == 30)
        #expect(abs((activity.swimDistanceMeters ?? -1) - (100.0 / yardsPerMeter)) < 0.000_001)
        #expect(abs((activity.maxDepthMeters ?? -1) - (10.0 / feetPerMeter)) < 0.000_001)
        #expect(abs((activity.avgTemperatureCelsius ?? -1) - ((68.0 - 32.0) * 5.0 / 9.0)) < 0.000_001)
    }

    @Test func snorkelMapStats_imperialDraftRoundTripsThroughDisplayUnits() {
        let activity = SnorkelActivity(
            source: .manual,
            startTime: Date(timeIntervalSince1970: 1_700_000_000),
            durationMinutes: 15,
            swimDistanceMeters: 91.44,
            avgTemperatureCelsius: 20,
            maxDepthMeters: 3.048
        )
        let draft = SnorkelActivityMapStatsEditing.loadDraft(from: activity, displayUnits: .imperial)
        #expect(draft.durationText == "15")
        #expect(draft.swimDistanceText == "100.0")
        #expect(draft.maxDepthText == "10.0")
        #expect(draft.avgTemperatureText == "68.0")

        let rewritten = SnorkelActivity(
            source: .manual,
            startTime: activity.startTime,
            durationMinutes: 0
        )
        SnorkelActivityMapStatsEditing.apply(draft, to: rewritten, displayUnits: .imperial)
        #expect(rewritten.durationMinutes == 15)
        #expect(abs((rewritten.swimDistanceMeters ?? 0) - 91.44) < 0.01)
        #expect(abs((rewritten.maxDepthMeters ?? 0) - 3.048) < 0.01)
        #expect(abs((rewritten.avgTemperatureCelsius ?? 0) - 20) < 0.01)
    }
}
