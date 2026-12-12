#if DEBUG
import BetterRailKit
import SwiftUI

/// Routes for previews and the shared gallery: Tel Aviv Savidor (3700) → Jerusalem Yitzhak Navon (680), today.
enum RouteFixtures {
    static let originId = "3700"
    static let destinationId = "680"

    /// A route leaving at `hour:minute` Israel time, `legs` trains long
    static func route(
        _ hour: Int, _ minute: Int, minutes: Int = 38, legs: Int = 1, delay: Int = 0, platform: Int = 3,
        platformChanged: Bool = false, cancelled: Bool = false, muchShorter: Bool = false, overtaken: Bool = false
    ) -> RouteItem {
        let start = IsraelTime.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
        let end = start.addingTimeInterval(Double(minutes) * 60)
        let legLength = (end.timeIntervalSince(start)) / Double(legs)
        let trains = (0..<legs).map { index in
            let departure = start.addingTimeInterval(legLength * Double(index))
            return Train(
                trainNumber: 517 + index * 100 + hour, originStationId: index == 0 ? 3700 : 4900,
                destinationStationId: index == legs - 1 ? 680 : 4900, departureTime: departure,
                departureTimeString: "", arrivalTime: departure.addingTimeInterval(legLength), arrivalTimeString: "",
                originPlatform: platform, destinationPlatform: 1, isCancelled: cancelled,
                originPlatformChanged: platformChanged, delay: delay)
        }
        return RouteItem(
            departureTime: start, departureTimeString: "", arrivalTime: end, arrivalTimeString: "", trains: trains,
            delay: delay, isCancelled: cancelled, isMuchShorter: muchShorter,
            overtakenBy: overtaken
                ? OvertakingRoute(departureTime: end, arrivalTime: end.addingTimeInterval(600), trainNumbers: [1])
                : nil)
    }

    struct Card: Identifiable {
        let id: String
        let route: RouteItem
        var showTrainInfo = false
        var isActiveRide = false
        var isPast = false
        var voucherLabel: String?

        var view: RouteCard {
            RouteCard(
                route: route, showTrainInfo: showTrainInfo, isActiveRide: isActiveRide, isPast: isPast,
                voucherLabel: voucherLabel)
        }
    }

    /// One card per state the RN card draws
    static let cards: [Card] = [
        Card(id: "past", route: route(7, 5), isPast: true),
        Card(id: "direct", route: route(8, 5)),
        Card(id: "delayed", route: route(8, 35, delay: 6)),
        Card(id: "change", route: route(9, 5, minutes: 72, legs: 2)),
        Card(id: "change-delayed", route: route(9, 35, minutes: 72, legs: 2, delay: 4)),
        Card(id: "short", route: route(10, 5, minutes: 31, muchShorter: true)),
        Card(id: "short-change-delayed", route: route(10, 35, minutes: 65, legs: 2, delay: 3, muchShorter: true)),
        Card(id: "wait", route: route(11, 5, minutes: 52, overtaken: true)),
        Card(id: "wait-change-delayed", route: route(20, 20, minutes: 114, legs: 2, delay: 7, overtaken: true)),
        Card(id: "cancelled", route: route(11, 35, cancelled: true)),
        Card(id: "active", route: route(12, 5, muchShorter: true), isActiveRide: true),
        Card(id: "voucher", route: route(12, 35), voucherLabel: "Voucher"),
        Card(id: "info", route: route(13, 5), showTrainInfo: true),
        Card(id: "info-platform-changed", route: route(13, 35, delay: 2, platformChanged: true), showTrainInfo: true),
        Card(id: "info-no-platform", route: route(14, 5, platform: 0), showTrainInfo: true),
    ]
}
#endif
