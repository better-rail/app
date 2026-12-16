import BetterRailKit
import Foundation
import Observation

/// RN's `useNavigationParamsStore`: what a screen opens with when its route carries no params, e.g. route details.
@MainActor
@Observable
final class NavigationParams {
    /// `setRouteDetails`: the route the list or a link opened, with the searched stations. Route details shows it, and
    /// the change-station picker and the overtaking warning replace its route.
    var routeDetails: RouteDetailsParams?
    /// `setTrainInfo`: the trains the train info sheet shows, and the one it opens on
    private(set) var trains: [Train] = []
    private(set) var initialTrainIndex = 0
    /// `setVoucherTrain`: the train the voucher order is for
    var voucherTrain: Train?

    func setTrainInfo(_ trains: [Train], initialIndex: Int) {
        self.trains = trains
        initialTrainIndex = initialIndex
    }
}

struct RouteDetailsParams: Hashable, Sendable {
    var route: RouteItem
    var originId: String
    var destinationId: String
    /// Another station's train: the stations the rider searched, which have no trains at its hours
    var askedOriginId: String?
    var askedDestinationId: String?
}
