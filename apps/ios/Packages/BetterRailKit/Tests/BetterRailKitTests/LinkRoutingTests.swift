import Foundation
import Testing

@testable import BetterRailKit

/// `use-deep-linking.ts`'s handlers, after the stores load, and its cold-launch queue
struct LinkRoutingTests {
    let stations = Stations([
        Station(id: "1", hebrew: "אחת", english: "One", russian: "Один", arabic: "واحد", lat: 0, lon: 0),
        Station(id: "2", hebrew: "שתיים", english: "Two", russian: "Два", arabic: "اثنان", lat: 0, lon: 0),
    ])
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func widgetTapsReplaceTheLinkedListAndClearUnknownStations() {
        let known = AppLink.parse("betterrail://modern_widget2x2?originId=1&destinationId=2")?.resolve(
            stations: stations, now: now)
        #expect(known?.planner == PlannerChange(originId: "1", destinationId: "2"))
        #expect(
            known?.navigation
                == .deepLinkedRouteList(RouteListParams(originId: "1", destinationId: "2", time: now, deepLink: true)))
        #expect(known?.event == LinkEvent("deep_link_widget", ["family": "compact"]))

        // RN clears the unknown station but still opens the list with its raw id
        let unknown = AppLink.parse("widget://route?originId=1&destinationId=99")?.resolve(stations: stations, now: now)
        #expect(unknown?.planner == PlannerChange(originId: "1", destinationId: nil))
        #expect(
            unknown?.navigation
                == .deepLinkedRouteList(RouteListParams(originId: "1", destinationId: "99", time: now, deepLink: true)))

        // A missing one ends on the planner, as the list's redirect does
        let missing = AppLink.parse("widget://route?originId=1")?.resolve(stations: stations, now: now)
        #expect(missing?.navigation == .home)
    }

    @Test func websiteLinksNeedTwoKnownDifferentStations() throws {
        let link = "https://better-rail.co.il/routes/1/2?date=2026-10-06&time=09:30&trip=101&viaStation=99"
        let opened = try #require(AppLink.parse(link, now: now)?.resolve(stations: stations, now: now))
        let time = try #require(IsraelTime.date(fromAPI: "2026-10-06T09:30"))
        #expect(opened.planner == PlannerChange(originId: "1", destinationId: "2", date: time, dateType: .departure))
        // An unknown change station is dropped
        #expect(
            opened.navigation
                == .deepLinkedRouteList(
                    RouteListParams(originId: "1", destinationId: "2", time: time, trip: "101", deepLink: true)))

        let same = AppLink.parse("https://better-rail.co.il/routes/1/1", now: now)?.resolve(stations: stations)
        #expect(same == LinkResolution(navigation: .none, event: LinkEvent("deep_link_website", ["page": "routes"])))
        let other = AppLink.parse("https://better-rail.co.il/about", now: now)?.resolve(stations: stations)
        #expect(other == LinkResolution(navigation: .none, event: LinkEvent("deep_link_website", ["page": "other"])))
    }

    @Test func shortcutsAndRemindersOpenTheirRoute() {
        let shortcut = AppLink.shortcut(userInfo: ["originId": "1", "destinationId": 2]).resolve(
            stations: stations, now: now)
        #expect(shortcut.planner == PlannerChange(originId: "1", destinationId: "2", date: now))
        #expect(
            shortcut.navigation
                == .deepLinkedRouteList(RouteListParams(originId: "1", destinationId: "2", time: now, deepLink: true)))
        // An unknown station leaves the list without one, which redirects to the planner
        #expect(AppLink.shortcut(userInfo: ["originId": "1", "destinationId": "99"]).resolve(stations: stations).navigation == .home)

        let departure = now.addingTimeInterval(3600)
        let reminder = AppLink.recurringRideReminder(
            RecurringRideReminder(recurringRideId: "r", originId: 1, destinationId: 2, departureAt: departure)
        ).resolve(stations: stations, now: now)
        #expect(reminder.planner == PlannerChange(originId: "1", destinationId: "2", date: departure, dateType: .departure))
        #expect(
            reminder.navigation
                == .deepLinkedRouteList(
                    RouteListParams(originId: "1", destinationId: "2", time: departure, deepLink: true)))
        let unknown = AppLink.recurringRideReminder(
            RecurringRideReminder(recurringRideId: "r", originId: 1, destinationId: 99, departureAt: departure))
        #expect(unknown.resolve(stations: stations).navigation == .none)
    }

    @Test func routerLinksOpenTheirScreenWithItsPresentation() {
        func route(_ url: String) -> Route? {
            guard case .open(let route) = AppLink.parse(url)?.resolve(stations: stations).navigation else { return nil }
            return route
        }
        #expect(route("betterrail://settings/tip-jar") == .settings(.tipJar))
        #expect(route("betterrail://settings/tip-jar")?.presentation == .sheet)
        #expect(route("betterrail://settings/tip-jar")?.flow == .settings)
        #expect(route("betterrail://voucher/ticket?code=7") == .voucher(.ticket(code: "7")))
        #expect(route("il.co.better-rail://select-station?selectionType=origin")?.presentation == .fullScreenCover)
        #expect(route("betterrail://filter")?.presentation == .formSheet)
        #expect(route("betterrail://train-info")?.presentation == .formSheet)
        #expect(route("betterrail://widget-onboarding/step-2")?.path == "widget-onboarding/step-2")
    }

    @Test func serviceStatusLinksKeepTheListBeneathThem() {
        func route(_ url: String) -> Route? {
            guard case .open(let route) = AppLink.parse(url)?.resolve(stations: stations).navigation else { return nil }
            return route
        }
        #expect(route("betterrail://service-status") == .serviceStatus)
        #expect(route("betterrail://service-status")?.presentation == .sheet)
        #expect(route("betterrail://service-status")?.initialRoute == nil)

        // A line pushes inside the service status modal, with the list beneath a link straight to it
        let line = route("betterrail://service-status/line?lineId=1")
        #expect(line == .serviceLine(lineId: "1"))
        #expect(line?.flow == .serviceStatus)
        #expect(line?.initialRoute == .serviceStatus)
        #expect(line?.path == "service-status/line")
        // `line-screen.tsx` redirects to the list without a line it knows
        #expect(route("betterrail://service-status/line") == .serviceStatus)
        #expect(route("betterrail://service-status/line?lineId=nope") == .serviceStatus)

        // A station is a card over the list, not a page of its stack
        let station = route("betterrail://service-status/station?stationId=1")
        #expect(station == .serviceStation(stationId: "1"))
        #expect(station?.presentation == .stationSheet)
        #expect(station?.flow == nil)
        #expect(station?.initialRoute == .serviceStatus)
        #expect(route("betterrail://service-status/station") == .serviceStatus)
        // The main stack's card has no list beneath it
        #expect(route("betterrail://station?stationId=1") == .station(stationId: "1"))
        #expect(route("betterrail://station?stationId=1")?.initialRoute == nil)
        #expect(AppLink.parse("betterrail://station") == nil)
        // Nor does the page of a route's two stations, which has the service status's map and takes its pages
        let routeStations = Route.routeStations(originId: "1", destinationId: "2")
        #expect(routeStations.presentation == .sheet)
        #expect(routeStations.initialRoute == nil)
        #expect(routeStations.isStatusRoot && Route.serviceStatus.isStatusRoot)
        #expect(Route.serviceLine(lineId: "1").pushesIn(routeStations.flow))
        #expect(!Route.serviceLine(lineId: "1").isStatusRoot)

        // The pages for followed stations push inside the service status modal, with the list beneath a link to them
        #expect(route("betterrail://settings/notifications") == .settings(.notifications))
        #expect(route("betterrail://settings/notifications")?.flow == .serviceStatus)
        #expect(route("betterrail://settings/notifications")?.initialRoute == .serviceStatus)
        #expect(Route.settings(.notifications).pushesIn(.serviceStatus))
        #expect(Route.settings(.notifications).pushesIn(.settings))
        #expect(!Route.settings(.notifications).pushesIn(.voucher))
        #expect(route("betterrail://settings/notifications-stations") == .settings(.notificationsStations))
        let alert = route("betterrail://settings/notifications-station?stationId=1")
        #expect(alert == .stationAlertSettings(stationId: "1"))
        #expect(alert?.flow == .serviceStatus)
        #expect(alert?.initialRoute == .serviceStatus)
        #expect(alert?.presentation == .sheet)
        #expect(route("betterrail://settings/notifications-station") == .settings(.notifications))
    }

    @Test func aTappedStationAlertOpensTheStationsCard() {
        let known = AppLink.stationAlert(stationId: "1").resolve(stations: stations)
        #expect(known.navigation == .open(.serviceStation(stationId: "1")))
        #expect(known.event == LinkEvent("station_alert_opened", ["stationId": "1"]))
        #expect(known.planner == nil)
        // `openStationAlert` does nothing for a station the app doesn't know
        let unknown = AppLink.stationAlert(stationId: "99").resolve(stations: stations)
        #expect(unknown.navigation == .none)
        #expect(unknown.event == nil)
    }

    @Test func coldLaunchLinksWaitAndOnlyTheLatestOpensOnce() {
        var queue = PendingLinkQueue()
        #expect(queue.receive(.home) == nil)
        #expect(queue.receive(.liveRide) == nil)
        #expect(queue.markReady() == nil)
        #expect(queue.markRideReady() == .liveRide)
        #expect(queue.markRideReady() == nil)
        #expect(queue.receive(.home) == .home)
    }

    @Test func rideLinksWaitForTheRideWhileOthersOpenOnceTheStoresAreRead() {
        var queue = PendingLinkQueue()
        #expect(queue.receive(.screen(.activeRide)) == nil)
        #expect(queue.markReady() == nil)
        #expect(queue.receive(.liveRide) == nil)
        // A newer link replaces the waiting one
        #expect(queue.receive(.home) == .home)
        #expect(queue.markRideReady() == nil)
        #expect(queue.receive(.liveRide) == .liveRide)
    }
}
