import Foundation

// The Live Activity's attributes (`targets/widget/Live Activity/Activity.swift`). The type name and JSON are a wire
// format: apps/api builds push-to-start payloads against them (`devices/auto-start.ts`) and ActivityKit hands the
// native app activities the RN app started. Keep the synthesized Codable; don't rename a stored property.

public enum ActivityStatus: String, Codable, Sendable, Hashable {
    case waitForTrain
    case inTransit
    case inExchange
    case getOff
    case arrived
}

public struct BetterRailActivityAttributes: Codable, Sendable, Hashable {
    public struct ContentState: Codable, Sendable, Hashable {
        public var delay: Int
        public var nextStationId: Int
        public var status: ActivityStatus
        /// The platform of the train the rider waits for. The route above is fixed when the ride starts, so the server
        /// sends a platform changed since. Missing from older servers and from the app's own updates.
        public var platform: Int?

        public init(delay: Int, nextStationId: Int, status: ActivityStatus, platform: Int? = nil) {
            self.delay = delay
            self.nextStationId = nextStationId
            self.status = status
            self.platform = platform
        }
    }

    /// Coded as seconds since 2001 (Swift's default Date coding)
    public let activityStartDate: Date
    public var route: ActivityRoute
    public var frequentPushesEnabled: Bool
    /// The recurring ride the server started this activity for, with push-to-start. Nil for a ride started in the app.
    public var scheduleId: String?

    public init(activityStartDate: Date, route: ActivityRoute, frequentPushesEnabled: Bool = true, scheduleId: String? = nil) {
        self.activityStartDate = activityStartDate
        self.route = route
        self.frequentPushesEnabled = frequentPushesEnabled
        self.scheduleId = scheduleId
    }

    public var originStationId: Int { route.trains.first?.orignStation ?? 0 }
    public var destinationStationId: Int { route.trains.last?.destinationStation ?? 0 }
    public var departureTime: String { route.departureTime }
    public var arrivalTime: String { route.arrivalTime }
    public var trainNumbers: [Int] { route.trains.map(\.trainNumber) }
    public var viaStationId: Int? { route.viaStationId.flatMap { Int($0) } }
}

#if os(iOS) && canImport(ActivityKit)
import ActivityKit

extension BetterRailActivityAttributes: ActivityAttributes {}
#endif
