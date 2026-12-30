import Foundation

/// Live delays by station (`station-delay.ts`).
extension Train {
    /// The expected delay (minutes) at `stationId`: the station's own live forecast, or the train's delay when the rail
    /// API has none for it. Never negative: trains don't leave early, so an early forecast would only rush the rider.
    public func stationDelay(at stationId: Int) -> Int {
        let forecast = etaDiffTimes?.first { $0.stationId == stationId }?.difMin
        guard let forecast, forecast.isFinite else { return max(0, delay) }
        // Clamped so an absurd forecast can't trap the Int conversion
        return Int(min(max(forecast.rounded(), 0), Double(Int32.max)))
    }

    /// Whether the train has already left `stationId` by its live position. Standing there or unknown counts as false.
    public func hasPassedStation(_ stationId: Int) -> Bool {
        guard let current = trainPosition?.currentLastStation, current != 0,
            let currentIndex = routeStations.firstIndex(where: { $0.stationId == current }),
            let stationIndex = routeStations.firstIndex(where: { $0.stationId == stationId })
        else { return false }
        // nextStation is 0 while the train stands at currentLastStation, and missing when the API can't tell
        if stationIndex == currentIndex {
            guard let next = trainPosition?.nextStation else { return false }
            return next != 0
        }
        return stationIndex < currentIndex
    }

    /// The delay to show at `stationId`: none once the train left it, since the API has no actual times.
    public func displayedStationDelay(at stationId: Int) -> Int {
        hasPassedStation(stationId) ? 0 : stationDelay(at: stationId)
    }

    /// The delay at the station the rider boards the train.
    public var departureDelay: Int { stationDelay(at: originStationId) }

    /// The delay at the station the rider gets off the train.
    public var arrivalDelay: Int { stationDelay(at: destinationStationId) }
}

extension RouteItem {
    /// When the rider gets off the route's last train, by the live forecast for that station. The train's own delay is
    /// the one it had at the last station it left, so a train held up on the way arrives later than that delay says.
    /// Counted from the train's own arrival time: a refresh replaces the trains and keeps the route's times.
    public var expectedArrival: Date {
        guard let last = trains.last else { return arrivalTime.addingRideMinutes(delay) }
        return last.arrivalTime.addingRideMinutes(last.arrivalDelay)
    }

    /// `isRouteInThePast`: the route's last train has reached the rider's stop, by its live forecast there.
    public func isInThePast(now: Date) -> Bool { now > expectedArrival }

    /// The delay the route's card shows at `now`, counted as a ride on it would: the boarding station's forecast until
    /// the train leaves it, then the forecast for where the rider gets off. The train's own delay stops growing once it
    /// is held up between stations.
    public func currentDelay(at now: Date) -> Int {
        trains.isEmpty ? delay : rideStateDelay(nextStationId: closestStation(at: now), now: now)
    }

    /// The delay a ride state heading to `nextStationId` counts its times with, as the server pushes it (apps/api
    /// `notify-utils.ts`): the boarding station's while waiting for a train, the incoming train's arrival forecast while
    /// still riding to a change station, otherwise the alighting station's.
    public func rideStateDelay(nextStationId: Int, now: Date) -> Int {
        let index = trains.firstIndex { train in
            train.stopStations.contains { $0.stationId == nextStationId } || train.originStationId == nextStationId
        }
        guard let index else {
            return trains.first { $0.destinationStationId == nextStationId }?.arrivalDelay ?? 0
        }

        let train = trains[index]
        if train.originStationId != nextStationId { return train.arrivalDelay }

        if index > 0 {
            let incoming = trains[index - 1]
            if incoming.arrivalTime.addingRideMinutes(incoming.arrivalDelay) > now { return incoming.arrivalDelay }
        }
        return train.departureDelay
    }
}

extension Date {
    /// date-fns `addMinutes`
    func addingRideMinutes(_ minutes: Int) -> Date { addingTimeInterval(TimeInterval(minutes) * 60) }
}
