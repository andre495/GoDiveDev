import Foundation
import Testing
@testable import GoDiveMVP

struct GarminHistoryPresentationTests {
    @Test func listDecodesDiveRowsAndSortsNewestFirst() {
        let older = 1_700_000_000
        let newer = older + 86_400
        let data: [String: Any] = [
            "activities": [
                [
                    "summaryId": "dive-older",
                    "activityType": "DIVING",
                    "activityName": "  Blue   hole ",
                    "deviceName": "Descent Mk3i",
                    "startTimeInSeconds": older,
                ],
                [
                    "summaryId": "bad id",
                    "activityType": "DIVING",
                    "startTimeInSeconds": newer,
                ],
                [
                    "summaryId": "snorkel-newer",
                    "activityType": "SNORKELING",
                    "activityName": "",
                    "deviceName": "",
                    "startTimeInSeconds": newer,
                ],
            ],
        ]
        let rows = GarminHistoryActivity.decodedList(from: data)
        #expect(rows.map(\.summaryId) == ["snorkel-newer", "dive-older"])
        #expect(rows[1].activityName == "Blue hole")
        #expect(rows[0].activityName == nil)
        #expect(rows[0].deviceName == nil)
        #expect(GarminHistoryPresentation.rowTitle(activityName: rows[0].activityName, activityType: rows[0].activityType) == "Snorkel")
        #expect(GarminHistoryPresentation.rowTitle(activityName: rows[1].activityName, activityType: "DIVING") == "Blue hole")
        #expect(GarminHistoryPresentation.kindLabel(activityType: "APNEA_DIVING") == "Apnea")
        #expect(GarminHistoryPresentation.kindLabel(activityType: "OPEN_WATER_SWIMMING") == "Swim")
    }

    @Test func subtitleIncludesTheWatchWhenGarminSendsOne() {
        let seconds = 1_700_000_000
        let zone = TimeZone(secondsFromGMT: 0)!
        let dated = GarminHistoryPresentation.formattedStart(seconds: seconds, timeZone: zone)
        #expect(
            GarminHistoryPresentation.rowSubtitle(
                startTimeInSeconds: seconds,
                deviceName: "Descent Mk3i",
                timeZone: zone
            ) == "\(dated) · Descent Mk3i"
        )
        #expect(
            GarminHistoryPresentation.rowSubtitle(
                startTimeInSeconds: seconds,
                deviceName: nil,
                timeZone: zone
            ) == dated
        )
    }
}
