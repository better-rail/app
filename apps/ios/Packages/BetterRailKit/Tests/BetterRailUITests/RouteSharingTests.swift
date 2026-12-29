import BetterRailKit
import Foundation
import Testing

@testable import BetterRailUI

/// `createEventConfig` (`calendar-helpers.ts`)
struct RouteSharingTests {
    @Test func calendarNotesListEachLegWithItsChangeAndKnownPlatform() throws {
        let path = try #require(Bundle.module.path(forResource: "en", ofType: "lproj"))
        let english = try #require(Bundle(path: path))
        let stations = Stations([
            Station(id: "1", hebrew: "א", english: "Haifa", russian: "", arabic: "", lat: 0, lon: 0),
            Station(id: "2", hebrew: "ב", english: "Lod", russian: "", arabic: "", lat: 0, lon: 0),
            Station(id: "3", hebrew: "ג", english: "Beersheba", russian: "", arabic: "", lat: 0, lon: 0),
        ])
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        func train(_ number: Int, _ origin: Int, _ destination: Int, platform: Int, minutes: Double) -> Train {
            Train(
                trainNumber: number, originStationId: origin, destinationStationId: destination,
                departureTime: start.addingTimeInterval(minutes * 60), departureTimeString: "",
                arrivalTime: start.addingTimeInterval((minutes + 30) * 60), arrivalTimeString: "",
                originPlatform: platform,
                destinationPlatform: 1
            )
        }
        let route = RouteItem(
            departureTime: start, departureTimeString: "", arrivalTime: start.addingTimeInterval(80 * 60),
            arrivalTimeString: "",
            trains: [train(101, 1, 2, platform: 3, minutes: 0), train(202, 2, 3, platform: 0, minutes: 50)]
        )

        let event = try #require(
            RouteSharing.calendarEvent(for: route, language: .english, stations: stations, bundle: english))
        #expect(event.title == "Ride to Beersheba")
        #expect(event.location == "Haifa Train Station")
        // Platform 0 isn't known yet, so it's left out
        #expect(
            event.notes == """
                Train No. 101 from Haifa to Lod
                Platform 3
                Change at Lod
                Train No. 202 from Lod to Beersheba
                """
        )
        let url = try #require(event.url?.absoluteString)
        #expect(url.contains("/en/routes/1/3?") && url.contains("trip=101-202"))
        #expect(event.startDate == start && event.endDate == route.arrivalTime)
        #expect(
            RouteSharing.calendarEvent(
                for: RouteItem(
                    departureTime: start, departureTimeString: "", arrivalTime: start, arrivalTimeString: "", trains: []
                ), language: .english, stations: stations) == nil)
    }
}
