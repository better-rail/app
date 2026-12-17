import Foundation

/// Where a ride's train is along the route at a moment: on one of the route's trains, between two of its calls.
/// An estimate from the timetable and each station's delay forecast, at an even speed between two calls; the rail
/// API says which station a train last reached, never where it is between two.
public struct RidePosition: Sendable, Hashable {
    /// The train's index in the route's `trains`
    public var trainIndex: Int
    /// The stretch of that train the ride is on: the index of the call it left among `RouteItem.calls(of:)`, 0 being
    /// the station the rider boarded at
    public var stretch: Int
    /// How far along the stretch: 0 leaving its first call, 1 at its second, where it stays while the train stands
    /// there or the rider waits there for the next train
    public var fraction: Double

    public init(trainIndex: Int, stretch: Int, fraction: Double) {
        self.trainIndex = trainIndex
        self.stretch = stretch
        self.fraction = fraction
    }
}

extension Train {
    /// The stations the train calls at on the route, in order: where the rider boards, the stops it doesn't skip,
    /// and where the rider gets off
    public var callStationIds: [Int] {
        [originStationId] + stopStations.compactMap { $0.cancelled ? nil : $0.stationId } + [destinationStationId]
    }

    /// When the train reaches and leaves each of `callStationIds`, by each station's own delay forecast. It "reaches"
    /// the boarding station when it leaves it, and "leaves" the last one when it gets there.
    fileprivate var callTimes: [(arrival: Date, departure: Date)] {
        let origin = departureTime.addingRideMinutes(departureDelay)
        let destination = arrivalTime.addingRideMinutes(arrivalDelay)
        let stops = stopStations.filter { !$0.cancelled }.map { stop in
            let delay = stationDelay(at: stop.stationId)
            return (stop.arrivalTime.addingRideMinutes(delay), stop.departureTime.addingRideMinutes(delay))
        }
        return [(origin, origin)] + stops + [(destination, destination)]
    }
}

extension RouteItem {
    /// Where the ride is at `now`; nil before its first train leaves, and for a route without trains
    public func ridePosition(at now: Date) -> RidePosition? {
        var position: RidePosition?
        for (trainIndex, train) in trains.enumerated() {
            let times = train.callTimes
            // Not on this train yet: still where the last one left the rider, if there was one
            guard now >= times[0].departure else { return position }
            for stretch in 0..<(times.count - 1) {
                let (start, end) = (times[stretch].departure, times[stretch + 1].arrival)
                if now < end {
                    let length = end.timeIntervalSince(start)
                    let fraction = length > 0 ? now.timeIntervalSince(start) / length : 1
                    return RidePosition(trainIndex: trainIndex, stretch: stretch, fraction: min(max(fraction, 0), 1))
                }
                position = RidePosition(trainIndex: trainIndex, stretch: stretch, fraction: 1)
                // Standing at the stretch's end
                if now < times[stretch + 1].departure { return position }
            }
        }
        return position
    }
}

extension RouteItem {
    /// The stations the ride has reached by `position`, in order: the one it boarded at, and every call since
    public func stationIds(reachedBy position: RidePosition) -> [Int] {
        trains.enumerated().flatMap { index, train -> [Int] in
            let calls = train.callStationIds
            if index < position.trainIndex { return calls }
            guard index == position.trainIndex else { return [] }
            // The call the stretch started at, and the one it ends at once the train is there
            return Array(calls.prefix(position.stretch + (position.fraction >= 1 ? 2 : 1)))
        }
    }
}
