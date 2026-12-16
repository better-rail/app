import Foundation

/// Where a ride is along its route (`RideStatus` in `use-ride-progress.ts`). The Live Activity's extra `getOff` only
/// ever comes from the server's pushes.
public enum RideStatus: String, Sendable, Codable, Hashable {
    case waitForTrain, inTransit, inExchange, arrived, stale, loading
}

/// Ride matching and status (`ride-helpers.ts`).
extension RouteItem {
    /// Whether two routes are the same trip: departure time, first train and final destination (`isSameRoute`).
    public static func isSameRoute(_ a: RouteItem?, _ b: RouteItem) -> Bool {
        guard let a else { return false }
        return a.departureTime == b.departureTime && a.trains.first?.trainNumber == b.trains.first?.trainNumber
            && a.trains.last?.destinationStationId == b.trains.last?.destinationStationId
    }

    /// Whether `route` rides the same physical trains as the ride, even if it boards or leaves them at other stations
    /// (`isOnRideTrains`). Train numbers repeat daily, so the first trains' times must also overlap.
    public static func isOnRideTrains(ride: RouteItem?, route: RouteItem) -> Bool {
        guard let ride, ride.trainNumbers == route.trainNumbers, let a = ride.trains.first, let b = route.trains.first
        else { return false }
        return a.departureTime <= b.arrivalTime && b.departureTime <= a.arrivalTime
    }

    /// The station the ride is heading to next (`findClosestStationInRoute`); the final destination once it's over.
    public func closestStation(at now: Date) -> Int {
        for train in trains {
            // Each station by its own forecast, like the server's pushes
            if train.departureTime.addingRideMinutes(train.departureDelay + 1) > now { return train.originStationId }
            for station in train.stopStations
            where station.departureTime.addingRideMinutes(train.stationDelay(at: station.stationId) + 1) > now {
                return station.stationId
            }
            if train.arrivalTime.addingRideMinutes(train.arrivalDelay) > now { return train.destinationStationId }
        }
        // RN throws on a route without trains; 0 matches no station, so the ride reads as loading
        return trains.last?.destinationStationId ?? 0
    }

    /// The train that stops at the station, or else starts or ends there (`getTrainFromStationId`).
    public func train(atStation stationId: Int) -> Train? {
        trains.first { $0.stopStations.contains { $0.stationId == stationId } }
            ?? trains.first { $0.originStationId == stationId }
            ?? trains.first { $0.destinationStationId == stationId }
    }

    /// The leg before the one `train(atStation:)` finds (`getPreviousTrainFromStationId`).
    public func previousTrain(atStation stationId: Int) -> Train? {
        guard let train = train(atStation: stationId),
            let index = trains.firstIndex(where: { $0.trainNumber == train.trainNumber }), index > 0
        else { return nil }
        return trains[index - 1]
    }

    /// The train the rider is on or boards next: the first that hasn't reached its destination yet, delay included; the
    /// last one once the route is over (`getCurrentTrainIndex`).
    public func currentTrainIndex(at now: Date) -> Int {
        trains.firstIndex { $0.arrivalTime.addingRideMinutes($0.arrivalDelay) > now } ?? trains.count - 1
    }

    /// `getRideStatus`. `delay` defaults to the train's own.
    public func rideStatus(train: Train?, nextStationId: Int, delay: Int? = nil, now: Date) -> RideStatus {
        // The station isn't part of any train in this route: we can't tell where the ride is
        guard let train else { return .loading }
        let delay = delay ?? train.delay

        if train.originStationId == nextStationId {
            if trains.first?.originStationId == train.originStationId { return .waitForTrain }

            if let previousTrain = previousTrain(atStation: nextStationId) {
                // Each train by its own forecast at the change station, whatever delay the countdown uses
                let arrival = previousTrain.arrivalTime.addingRideMinutes(previousTrain.arrivalDelay)
                if secondsBetween(arrival, now) <= 0 {
                    return rideStatus(
                        train: previousTrain, nextStationId: nextStationId, delay: previousTrain.arrivalDelay, now: now
                    )
                }
            }
        }

        if train.destinationStationId == nextStationId {
            let nextTrain = self.train(atStation: nextStationId)
            let timeToArrival = secondsBetween(train.arrivalTime.addingRideMinutes(delay), now)

            if let nextTrain, nextTrain.departureTime.addingRideMinutes(nextTrain.departureDelay) >= now {
                return .inExchange
            } else if timeToArrival >= 0 || train.trainNumber != trains.last?.trainNumber {
                // Only the final leg arrives: once the onward train departs, the rider is on it
                return .inTransit
            } else {
                return .arrived
            }
        }

        return .inTransit
    }

    /// Whether a ride on this route has surely arrived by `now`: an hour after its arrival with the delay it last had,
    /// in case the delay grew since (`isRideOver`).
    public func isRideOver(at now: Date) -> Bool {
        now >= arrivalTime.addingRideMinutes(trains.last?.arrivalDelay ?? 0).addingTimeInterval(60 * 60)
    }
}

extension Array where Element == RouteItem {
    /// The route on exactly these trains, in order (`getSelectedRide`).
    public func selectedRide(trainNumbers: [Int]) -> RouteItem? {
        first { $0.trainNumbers == trainNumbers }
    }

    /// The route on these trains, carrying the rider's chosen transfer station (`getRideOnTrains`): the API doesn't echo
    /// it, and without it a refetch falls back to the default transfer station of the same trains.
    public func rideOnTrains(trainNumbers: [Int], viaStationId: Int? = nil) -> RouteItem? {
        // RN's falsy check skips 0 too
        guard var route = selectedRide(trainNumbers: trainNumbers), let viaStationId, viaStationId != 0 else {
            return selectedRide(trainNumbers: trainNumbers)
        }
        route.viaStationId = String(viaStationId)
        return route
    }
}

/// date-fns `differenceInSeconds`: whole seconds, truncated toward zero.
private func secondsBetween(_ date: Date, _ now: Date) -> Int {
    let seconds = date.timeIntervalSince(now)
    return seconds.isFinite ? Int(seconds.rounded(.towardZero)) : 0
}
