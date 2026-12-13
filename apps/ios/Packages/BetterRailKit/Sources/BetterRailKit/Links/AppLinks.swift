import Foundation

/// What an incoming link, quick action, Handoff or notification tap asks for (`use-deep-linking.ts`,
/// `+native-intent.tsx`), before the app checks its stations. Each case notes how RN opens it.
public enum AppLink: Sendable, Hashable {
    /// The planner: `betterrail://`, or a route list link missing its stations or time (RN redirects to "/").
    case home
    /// `betterrail://route-list?…`, expo-router's route list screen.
    case routeList(RouteListLink)
    /// `betterrail://fares?originId&destinationId`. RN loads the fare only with both stations; empty ones are nil here.
    case fares(originId: String?, destinationId: String?)
    /// A widget tap: sets the planner's stations (not its date or date type) and opens the route list at now. RN doesn't
    /// check the stations: an unknown one clears the planner's and a missing one ends on the planner.
    case widget(WidgetLink)
    /// `liveactivity://…` (the Live Activity sends `?trains=`, which RN ignores) or `betterrail://liveactivity`: the ride
    /// in progress, unless its route details are already showing.
    case liveRide
    /// A better-rail.co.il link; `route` is nil for other pages, which RN only counts. A route opens only when both
    /// stations exist and differ; it sets the planner's stations, date and "departure", and drops an unknown
    /// `viaStationId`.
    case website(route: WebsiteRoute?)
    /// A favorite's home screen quick action: sets the planner's stations and date (not its date type) and opens the
    /// route list at now.
    case shortcut(originId: String?, destinationId: String?)
    /// A tapped recurring ride reminder: opens only when both stations exist; sets the planner's stations, date and
    /// "departure" and opens the route list at the departure.
    case recurringRideReminder(RecurringRideReminder)
    /// A tapped station alert (`openStationAlert`): the station's card over Service Status, when the station exists.
    case stationAlert(StationAlertPayload)
    /// A tapped Delay Notification (`openDelayGuard`): the trains from the boarding station to the destination, now.
    case delayGuard(DelayGuardPayload)
    /// Any other expo-router screen reachable by URL
    case screen(AppScreen)
}

/// expo-router's route list params (`RouteListScreen`).
public struct RouteListLink: Sendable, Hashable {
    public var originId: String
    public var destinationId: String
    public var time: Date
    /// `enableQuery=true`
    public var enableQuery: Bool
    public var trip: String?
    public var viaStationId: String?

    public init(
        originId: String, destinationId: String, time: Date, enableQuery: Bool, trip: String? = nil,
        viaStationId: String? = nil
    ) {
        self.originId = originId
        self.destinationId = destinationId
        self.time = time
        self.enableQuery = enableQuery
        self.trip = trip
        self.viaStationId = viaStationId
    }
}

/// A widget link's raw params (`extractURLParams`, undecoded).
public struct WidgetLink: Sendable, Hashable {
    public var originId: String?
    public var destinationId: String?
    /// The widget kind for analytics (`getWidgetFamilyFromURL`)
    public var family: String?

    public init(originId: String?, destinationId: String?, family: String?) {
        self.originId = originId
        self.destinationId = destinationId
        self.family = family
    }
}

extension AppLink {
    /// The quick action type for a favorite route; its `userInfo` holds `originId` and `destinationId`.
    public static func shortcutType(favoriteId: String) -> String { "favorite-\(favoriteId)" }

    /// Widget and Live Activity links RN handles itself, after its stores load (`MANUAL_DEEP_LINK`, website links
    /// aside); the rest go to expo-router.
    static func isManual(_ url: String) -> Bool {
        let manual = /^(widget|liveactivity):\/\/|^betterrail:\/\/((modern_)?widget\w*|liveactivity)([\/?#]|$)/
        return url.lowercased().firstMatch(of: manual.asciiOnlyWordCharacters()) != nil
    }

    /// An opened URL (`handleDeepLinkURL` and expo-router); nil for links the app doesn't open.
    public static func parse(_ url: String, now: Date = .now) -> AppLink? {
        if WebLinks.isWebsiteURL(url) { return .website(route: WebLinks.route(fromURL: url, now: now)) }
        if isManual(url) {
            // Substring checks, as RN; a link holding both opens the widget's route
            if url.contains("widget") {
                let params = WidgetHelpers.extractURLParams(url)
                return .widget(
                    WidgetLink(
                        originId: params["originId"] ?? nil, destinationId: params["destinationId"] ?? nil,
                        family: WidgetHelpers.family(fromURL: url)
                    )
                )
            }
            return url.lowercased().contains("liveactivity") ? .liveRide : nil
        }
        return expoRoute(url)
    }

    /// An incoming Handoff: its `webpageURL`, else the `href` in its `userInfo`, when it's a website link
    /// (`getInitialWebsiteHandoffURL`).
    public static func handoff(webpageURL: URL?, href: String?, now: Date = .now) -> AppLink? {
        let url = [webpageURL?.absoluteString, href].compactMap(\.self).first(where: WebLinks.isWebsiteURL)
        return url.map { .website(route: WebLinks.route(fromURL: $0, now: now)) }
    }

    /// A tapped quick action, from its `userInfo`. RN opens any shortcut item, whatever its type.
    public static func shortcut(userInfo: [String: Any]?) -> AppLink {
        func text(_ key: String) -> String? {
            switch userInfo?[key] {
            case let value as String: value
            case let value as NSNumber: value.stringValue
            default: nil
            }
        }
        return .shortcut(originId: text("originId"), destinationId: text("destinationId"))
    }

    /// A tapped notification: a recurring ride reminder, a station alert or a Delay Notification.
    public static func notification(userInfo: [AnyHashable: Any]) -> AppLink? {
        if let reminder = RecurringRideReminder.find(in: userInfo) { return .recurringRideReminder(reminder) }
        if let alert = StationAlertPayload(userInfo: userInfo) { return .stationAlert(alert) }
        if let delay = DelayGuardPayload(userInfo: userInfo) { return .delayGuard(delay) }
        return nil
    }

    /// The schemes expo-router opens: the app's own, and the bundle-id scheme Expo also registers
    static let routerSchemes: Set<String> = ["betterrail", "il.co.better-rail"]

    /// The expo-router screen a link opens; nil for a path that isn't a screen (RN's not-found page).
    private static func expoRoute(_ url: String) -> AppLink? {
        guard let parsed = JSCoercion.url(url), let scheme = parsed.scheme?.lowercased(),
            routerSchemes.contains(scheme)
        else { return nil }
        let path = ((parsed.host(percentEncoded: false) ?? "") + parsed.path(percentEncoded: false))
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let params = JSCoercion.firstQueryValues(of: parsed)
        let nonEmpty = { (name: String) in params[name].flatMap { $0.isEmpty ? nil : $0 } }

        switch path {
        case "":
            return .home
        case "route-list":
            // RN reads `time` as an RN timestamp (Israel's wall clock in the device's zone)
            guard let origin = nonEmpty("originId"), let destination = nonEmpty("destinationId"),
                let time = IsraelTime.date(fromLegacyMillis: params["time"].map(JSCoercion.number) ?? .nan)
            else { return .home }
            return .routeList(
                RouteListLink(
                    originId: origin, destinationId: destination, time: time,
                    enableQuery: params["enableQuery"] == "true",
                    trip: nonEmpty("trip"), viaStationId: nonEmpty("viaStationId")
                )
            )
        case "fares":
            return .fares(originId: nonEmpty("originId"), destinationId: nonEmpty("destinationId"))
        default:
            return AppScreen.at(path: path, param: nonEmpty).map { .screen($0) }
        }
    }
}
