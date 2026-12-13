import Foundation
import Testing

@testable import BetterRailKit

/// Opening the Service Status screens: links, and tapped station alerts and Delay Notifications
/// (`open-station-alert.ts`, `open-delay-guard.ts`)
struct ServiceStatusLinkTests {
    let stations = Stations([
        Station(id: "1", hebrew: "אחת", english: "One", russian: "Один", arabic: "واحد", lat: 0, lon: 0),
        Station(id: "2", hebrew: "שתיים", english: "Two", russian: "Два", arabic: "اثنان", lat: 0, lon: 0),
    ])
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func route(_ url: String) -> Route? {
        guard case .open(let route)? = AppLink.parse(url, now: now)?.resolve(stations: stations, now: now).navigation
        else { return nil }
        return route
    }

    @Test func statusLinksOpenTheirScreens() {
        #expect(route("betterrail://service-status") == .serviceStatus)
        #expect(route("betterrail://service-status/line?lineId=3X") == .serviceStatusLine(lineId: "3X"))
        #expect(route("betterrail://service-status/line") == nil)
        #expect(route("betterrail://station?stationId=1") == .station(stationId: "1"))
        #expect(route("betterrail://settings/notifications") == .settings(.notifications))
        #expect(route("betterrail://settings/notifications-stations") == .settings(.notificationsStations))
        #expect(route("betterrail://settings/notifications-station?stationId=1") == .notificationsStation(stationId: "1"))
        #expect(
            AppLink.parse("betterrail://service-status/station?stationId=2")?.resolve(stations: stations, now: now)
                .navigation == .serviceStatusStation(stationId: "2"))
    }

    @Test func aLineOpensOverTheListAndInsideTheStatusModal() {
        #expect(Route.serviceStatusLine(lineId: "1").flow == .serviceStatus)
        #expect(Route.serviceStatusLine(lineId: "1").flowRoot == .serviceStatus)
        #expect(Route.station(stationId: "1").presentation == .stationSheet)
        #expect(Route.notificationsStation(stationId: "1").flow == .settings)
    }

    @Test func aTappedStationAlertOpensTheStationsCardOverServiceStatus() throws {
        let link = try #require(AppLink.notification(userInfo: ["type": "station-alert", "stationId": "2"]))
        let resolved = link.resolve(stations: stations, now: now)
        #expect(resolved.navigation == .serviceStatusStation(stationId: "2"))
        #expect(resolved.event == LinkEvent("station_alert_opened", ["stationId": "2"]))
        // A station the app doesn't know opens nothing
        let unknown = try #require(AppLink.notification(userInfo: ["type": "station-alert", "stationId": "99"]))
        #expect(unknown.resolve(stations: stations, now: now).navigation == LinkResolution.Navigation.none)
    }

    @Test func aTappedDelayNotificationOpensTheTrainsFromTheBoardingStationNow() throws {
        let link = try #require(
            AppLink.notification(userInfo: [
                "type": "delay-guard", "trainNumber": "230", "originStationId": "1", "destinationStationId": "2",
            ]))
        let resolved = link.resolve(stations: stations, now: now)
        #expect(resolved.planner == PlannerChange(originId: "1", destinationId: "2", date: now))
        #expect(resolved.navigation == .open(.routeList(RouteListParams(originId: "1", destinationId: "2", time: now))))
        #expect(resolved.event == LinkEvent("delay_guard_opened", ["trainNumber": "230"]))
    }
}
