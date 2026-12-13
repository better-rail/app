import Foundation

/// What opening a link does (`use-deep-linking.ts`): the planner fields it sets, where it navigates, and the event it
/// tracks.
public struct LinkResolution: Sendable, Hashable {
    public enum Navigation: Sendable, Hashable {
        case none
        /// Close every modal and pop to the planner
        case home
        /// Close the modals and the screens earlier links opened, then push this list (`dismissDeepLinkedScreens`)
        case deepLinkedRouteList(RouteListParams)
        /// expo-router's own navigation to a screen
        case open(Route)
        /// The ride in progress (`openActiveRide`), unless its route details are already showing
        case activeRide
        /// A station's card over the Service Status modal, reusing a card already open
        case serviceStatusStation(stationId: String)
    }

    public var planner: PlannerChange?
    public var navigation: Navigation
    public var event: LinkEvent?
    /// Widget taps reload the widgets' timelines and donate the route intent
    public var isWidgetTap: Bool

    public init(
        planner: PlannerChange? = nil, navigation: Navigation, event: LinkEvent? = nil, isWidgetTap: Bool = false
    ) {
        self.planner = planner
        self.navigation = navigation
        self.event = event
        self.isWidgetTap = isWidgetTap
    }
}

/// The planner's stations (always both; nil clears one, as RN's `setOrigin(undefined)`), and its date and date type
/// when the link sets them.
public struct PlannerChange: Sendable, Hashable {
    public var originId: String?
    public var destinationId: String?
    public var date: Date?
    public var dateType: DateType?

    public init(originId: String?, destinationId: String?, date: Date? = nil, dateType: DateType? = nil) {
        self.originId = originId
        self.destinationId = destinationId
        self.date = date
        self.dateType = dateType
    }
}

public struct LinkEvent: Sendable, Hashable {
    public var name: String
    public var properties: [String: String]

    public init(_ name: String, _ properties: [String: String] = [:]) {
        self.name = name
        self.properties = properties
    }
}

extension AppLink {
    /// What the link does once the app's stores are loaded, checking its stations against `stations`.
    public func resolve(stations: Stations, now: Date = .now) -> LinkResolution {
        func station(_ id: String?) -> String? { id.flatMap { stations[$0]?.id } }
        func nonEmpty(_ id: String?) -> String? { id.flatMap { $0.isEmpty ? nil : $0 } }

        switch self {
        case .home:
            return LinkResolution(navigation: .home)

        case .routeList(let link):
            return LinkResolution(
                navigation: .open(
                    .routeList(
                        RouteListParams(
                            originId: link.originId, destinationId: link.destinationId, time: link.time,
                            enableQuery: link.enableQuery, trip: link.trip, viaStationId: link.viaStationId))))

        case .fares(let originId, let destinationId):
            return LinkResolution(navigation: .open(.fares(originId: originId, destinationId: destinationId)))

        case .widget(let widget):
            // The list gets the raw ids, as RN; one that's missing ends on the planner (the list's redirect)
            let navigation: LinkResolution.Navigation =
                if let origin = nonEmpty(widget.originId), let destination = nonEmpty(widget.destinationId) {
                    .deepLinkedRouteList(
                        RouteListParams(originId: origin, destinationId: destination, time: now, deepLink: true))
                } else {
                    .home
                }
            return LinkResolution(
                planner: PlannerChange(originId: station(widget.originId), destinationId: station(widget.destinationId)),
                navigation: navigation,
                event: LinkEvent("deep_link_widget", widget.family.map { ["family": $0] } ?? [:]),
                isWidgetTap: true)

        case .liveRide:
            return LinkResolution(navigation: .activeRide, event: LinkEvent("deep_link_live_activity"))

        case .website(let route):
            let event = LinkEvent("deep_link_website", ["page": route == nil ? "other" : "routes"])
            guard let route, let origin = station(route.originId), let destination = station(route.destinationId),
                origin != destination
            else { return LinkResolution(navigation: .none, event: event) }
            return LinkResolution(
                planner: PlannerChange(
                    originId: origin, destinationId: destination, date: route.time, dateType: .departure),
                navigation: .deepLinkedRouteList(
                    RouteListParams(
                        originId: origin, destinationId: destination, time: route.time, trip: route.trip,
                        viaStationId: station(route.viaStationId), deepLink: true)),
                event: event)

        case .shortcut(let originId, let destinationId):
            let origin = station(originId)
            let destination = station(destinationId)
            let navigation: LinkResolution.Navigation =
                if let origin, let destination {
                    .deepLinkedRouteList(
                        RouteListParams(originId: origin, destinationId: destination, time: now, deepLink: true))
                } else {
                    .home
                }
            return LinkResolution(
                planner: PlannerChange(originId: origin, destinationId: destination, date: now),
                navigation: navigation)

        case .recurringRideReminder(let reminder):
            guard let origin = station(String(reminder.originId)),
                let destination = station(String(reminder.destinationId))
            else { return LinkResolution(navigation: .none) }
            return LinkResolution(
                planner: PlannerChange(
                    originId: origin, destinationId: destination, date: reminder.departureAt, dateType: .departure),
                navigation: .deepLinkedRouteList(
                    RouteListParams(
                        originId: origin, destinationId: destination, time: reminder.departureAt, deepLink: true)),
                event: LinkEvent("recurring_ride_reminder_opened"))

        case .stationAlert(let alert):
            guard let stationId = station(alert.stationId) else { return LinkResolution(navigation: .none) }
            return LinkResolution(
                navigation: .serviceStatusStation(stationId: stationId),
                event: LinkEvent("station_alert_opened", ["stationId": stationId]))

        case .delayGuard(let delay):
            guard let origin = station(delay.originStationId), let destination = station(delay.destinationStationId)
            else { return LinkResolution(navigation: .none) }
            return LinkResolution(
                planner: PlannerChange(originId: origin, destinationId: destination, date: now),
                navigation: .open(.routeList(RouteListParams(originId: origin, destinationId: destination, time: now))),
                event: LinkEvent("delay_guard_opened", ["trainNumber": delay.trainNumber]))

        case .screen(.serviceStatusStation(let stationId)):
            return LinkResolution(navigation: .serviceStatusStation(stationId: stationId))

        case .screen(let screen):
            return LinkResolution(navigation: .open(Route(screen)))
        }
    }
}

/// Links that arrive before the app may navigate (a cold launch, or before the legacy import read the stores). Only
/// the latest waits, as RN prefers the latest URL to a stale launch one, and each is handed out once. A link to the
/// ride in progress also waits for the ride: the RN ride imported and any push-started ride adopted.
public struct PendingLinkQueue: Sendable {
    public private(set) var isReady = false
    public private(set) var isRideReady = false
    private var pending: AppLink?

    public init() {}

    /// The link to open now, or nil when it waits. Either way it replaces a link still waiting.
    public mutating func receive(_ link: AppLink) -> AppLink? {
        pending = canOpen(link) ? nil : link
        return pending == nil ? link : nil
    }

    /// The stores are read; returns the link that waited, unless it still waits for the ride
    public mutating func markReady() -> AppLink? {
        isReady = true
        return release()
    }

    /// The ride is resolved
    public mutating func markRideReady() -> AppLink? {
        isRideReady = true
        return release()
    }

    private mutating func release() -> AppLink? {
        guard let link = pending, canOpen(link) else { return nil }
        pending = nil
        return link
    }

    private func canOpen(_ link: AppLink) -> Bool {
        isReady && (isRideReady || !link.opensRide)
    }
}

extension AppLink {
    /// Opens the ride in progress, so it needs the live ride resolved
    public var opensRide: Bool {
        switch self {
        case .liveRide, .screen(.activeRide): true
        default: false
        }
    }
}
