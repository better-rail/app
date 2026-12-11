import Foundation

/// Which stops the arrival alarm rings before, and when (`arrival-alarm-helpers.ts`).
public enum ArrivalAlarmHelpers {
    /// When a stop's alarm should ring: `leadMinutes` before its train's forecast arrival
    public static func fireDate(route: RouteItem, train: Int, leadMinutes: Int) -> Date {
        let leg = route.trains[train]
        let arrival = leg.arrivalTime.addingTimeInterval(TimeInterval(arrivalDelay(leg) * 60))
        let departure = leg.departureTime.addingTimeInterval(TimeInterval(departureDelay(leg) * 60))
        // A train ride shorter than the lead time rings as it departs, not at the stop before.
        return max(arrival.addingTimeInterval(TimeInterval(-leadMinutes * 60)), departure)
    }

    /// The first train that hasn't reached its stop yet, delays included, or nil once the ride arrived
    public static func nextStopTrain(route: RouteItem, now: Date) -> Int? {
        route.trains.firstIndex { $0.arrivalTime.addingTimeInterval(TimeInterval(arrivalDelay($0) * 60)) > now }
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

    // `station-delay.ts`; switch to the shared port once the ride logic lands.

    /// The train's expected delay in minutes at `stationId`: its live forecast there, or the train's delay. Never negative.
    private static func stationDelay(_ train: Train, stationId: Int) -> Int {
        let forecast = train.etaDiffTimes?.first { $0.stationId == stationId }?.difMin
        let delay = forecast.flatMap { $0.isFinite ? Int($0.rounded(.toNearestOrAwayFromZero)) : nil } ?? train.delay
        return max(0, delay)
    }

    private static func departureDelay(_ train: Train) -> Int { stationDelay(train, stationId: train.originStationId) }
    private static func arrivalDelay(_ train: Train) -> Int { stationDelay(train, stationId: train.destinationStationId) }
}
