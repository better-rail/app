import Foundation

/// Which stops the arrival alarm rings before, and when (`arrival-alarm-helpers.ts`).
public enum ArrivalAlarmHelpers {
    /// When a stop's alarm should ring: `leadMinutes` before its train's forecast arrival
    public static func fireDate(route: RouteItem, train: Int, leadMinutes: Int) -> Date {
        let leg = route.trains[train]
        let arrival = leg.arrivalTime.addingRideMinutes(leg.arrivalDelay)
        let departure = leg.departureTime.addingRideMinutes(leg.departureDelay)
        // A train ride shorter than the lead time rings as it departs, not at the stop before.
        return max(arrival.addingRideMinutes(-leadMinutes), departure)
    }

    /// The first train that hasn't reached its stop yet, delays included, or nil once the ride arrived
    public static func nextStopTrain(route: RouteItem, now: Date) -> Int? {
        route.trains.firstIndex { $0.arrivalTime.addingRideMinutes($0.arrivalDelay) > now }
    }

    /// The stops to ring before, by train: the rider's choice while it has a stop ahead, otherwise the next stop
    public static func stops(route: RouteItem, chosen: [Int]?, now: Date) -> [Int] {
        guard let next = nextStopTrain(route: route, now: now) else { return [] }

        let ahead = chosen?.filter { $0 >= next && $0 < route.trains.count } ?? []
        return ahead.isEmpty ? [next] : ahead
    }

    /// The stops after checking or unchecking one, or nil when that would leave none
    public static func toggle(_ stops: [Int], train: Int) -> [Int]? {
        let toggled = stops.contains(train) ? stops.filter { $0 != train } : (stops + [train]).sorted()
        return toggled.isEmpty ? nil : toggled
    }

    /// The stop that rings next, or the last one once they all rang
    public static func nextStop(_ stops: [ArrivalAlarm.Stop], now: Date) -> ArrivalAlarm.Stop? {
        stops.first { $0.fireDate > now } ?? stops.last
    }

    /// A stop the alarm menu offers to ring before
    public struct StopOption: Sendable, Hashable {
        public var train: Int
        public var checked: Bool
        public var disabled: Bool
    }

    /// One option per train; none on a route without a transfer (`useArrivalAlarmStopOptions`)
    public static func stopOptions(route: RouteItem, chosen: [Int]?, rang: [Int], now: Date) -> [StopOption] {
        guard route.trains.count >= 2 else { return [] }
        let next = nextStopTrain(route: route, now: now)
        let checked = stops(route: route, chosen: chosen, now: now)
        let pending = checked.filter { !rang.contains($0) }
        return route.trains.indices.map { index in
            let isChecked = checked.contains(index)
            // A stop the train passed or whose alarm rang is done, and the only one left to ring can't be unchecked
            let isDone = next.map { index < $0 } ?? true
            let isLast = isChecked && pending == [index]
            return StopOption(train: index, checked: isChecked, disabled: isDone || rang.contains(index) || isLast)
        }
    }
}
