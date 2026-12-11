import BetterRailKit
import Foundation

// The state a Live Activity starts in (`getActivityCurrentState` and helpers in `targets/widget/Live Activity/
// ActivityUtils.swift`). Unlike the app's ride status, it can be `getOff` locally, when the ride starts within a minute
// of alighting; later states come from the server's pushes.
// The route's times are read as Israel time (`IsraelTime`), whatever the device's zone. The widget read them in the
// device's zone, which was wrong abroad; Israel time is the kit-wide rule, as on Android.

public enum ActivityStateError: Error, Sendable, Hashable {
    case stationNotFound
}

extension ActivityRoute {
    /// - Parameter updatedDelay: overrides each train's own delay
    public func currentState(
        updatedDelay: Int? = nil, now: Date = .now
    ) throws(ActivityStateError) -> BetterRailActivityAttributes.ContentState {
        let nextStationId = closestStationId(updatedDelay: updatedDelay, now: now)
        guard let train = train(forStation: nextStationId) else { throw .stationNotFound }
        let status = try status(train: train, nextStationId: nextStationId, updatedDelay: updatedDelay, now: now)
        return .init(delay: updatedDelay ?? train.delay, nextStationId: nextStationId, status: status)
    }

    /// The train that stops at the station, else the one leaving from it, else the one ending there.
    func train(forStation stationId: Int) -> ActivityTrain? {
        trains.first { $0.stopStations.contains { $0.stationId == stationId } }
            ?? trains.first { $0.orignStation == stationId }
            ?? trains.first { $0.destinationStation == stationId }
    }

    /// The train before the one `train(forStation:)` finds.
    func previousTrain(forStation stationId: Int) -> ActivityTrain? {
        guard let train = train(forStation: stationId),
            let index = trains.firstIndex(where: { $0.trainNumber == train.trainNumber }), index > 0
        else { return nil }
        return trains[index - 1]
    }

    /// The first station the train hasn't left yet (a minute's grace), or the destination it's heading to.
    func closestStationId(updatedDelay: Int?, now: Date) -> Int {
        for train in trains {
            let delay = updatedDelay ?? train.delay
            if time(train.departureTime, plus: delay + 1, now: now) > now { return train.orignStation }
            for station in train.stopStations where time(station.departureTime, plus: delay + 1, now: now) > now {
                return station.stationId
            }
            if time(train.arrivalTime, plus: delay, now: now) > now { return train.destinationStation }
        }
        return trains.last?.destinationStation ?? 0
    }

    func status(
        train: ActivityTrain, nextStationId: Int, updatedDelay: Int?, now: Date
    ) throws(ActivityStateError) -> ActivityStatus {
        let delay = updatedDelay ?? train.delay

        if train.orignStation == nextStationId {
            if trains.first?.orignStation == train.orignStation { return .waitForTrain }

            // Uses the boarding train's delay for the previous train's arrival, as the widget does
            if let previousTrain = previousTrain(forStation: nextStationId) {
                let timeToExchange = time(previousTrain.arrivalTime, plus: delay, now: now).timeIntervalSince(now)
                if timeToExchange <= 0 {
                    // The widget drops updatedDelay here (it's nil when a ride starts)
                    return try status(train: previousTrain, nextStationId: nextStationId, updatedDelay: nil, now: now)
                } else if timeToExchange <= 60 {
                    return .getOff
                }
            }
        }

        if train.destinationStation == nextStationId {
            guard let nextTrain = self.train(forStation: nextStationId) else { throw .stationNotFound }
            let nextTrainDeparture = time(nextTrain.departureTime, plus: delay, now: now)
            let timeToArrival = time(train.arrivalTime, plus: delay, now: now).timeIntervalSince(now)

            if nextTrainDeparture >= now { return .inExchange }
            if timeToArrival >= 60 { return .inTransit }
            if timeToArrival >= 0 { return .getOff }
            return .arrived
        }

        return .inTransit
    }

    /// An API time plus minutes; an unreadable time counts as now, as the widget's `isoDateStringToDate` does.
    private func time(_ string: String, plus minutes: Int, now: Date) -> Date {
        (IsraelTime.date(fromAPI: string) ?? now).addingTimeInterval(TimeInterval(minutes * 60))
    }
}
