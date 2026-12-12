import BetterRailKit
import Foundation
import Observation

/// RN's `useNavigationParamsStore`: what a screen opens with when its route carries no params, e.g. route details.
@MainActor
@Observable
final class NavigationParams {
    /// `setRouteDetails`: the route the list or a link opened, with the searched stations
    var routeDetails: RouteDetailsParams?
}

struct RouteDetailsParams: Hashable, Sendable {
    var route: RouteItem
    var originId: String
    var destinationId: String
}
