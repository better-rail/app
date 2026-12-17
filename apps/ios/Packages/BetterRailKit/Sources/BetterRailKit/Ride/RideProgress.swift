import Foundation

/// The state of a stop's line segment or circle on the route timeline (`RouteElementStateType`).
public enum RouteElementState: String, Sendable, Hashable {
    case idle, inProgress, passed, hidden
}

/// The line above and below a stop station's circle.
public struct StopLineState: Sendable, Hashable {
    public var top: RouteElementState
    public var bottom: RouteElementState

    public init(top: RouteElementState, bottom: RouteElementState) {
        self.top = top
        self.bottom = bottom
    }

    static let idle = StopLineState(top: .idle, bottom: .idle)
    static let passed = StopLineState(top: .passed, bottom: .passed)
}

/// A ride state as the app derives it or the server pushes it (`RideState` in `use-ride-progress/utils.ts`).
public struct RideState: Sendable, Hashable {
    public var status: RideStatus
    /// Minutes
    public var delay: Int
    public var nextStationId: Int

    public init(status: RideStatus, delay: Int, nextStationId: Int) {
        self.status = status
        self.delay = delay
        self.nextStationId = nextStationId
    }
}

/// The ride's live state as route details derives it every minute (`useRideProgress` and `useRideRoute`).
public struct RideProgress: Sendable, Hashable {
    public var state: RideState
    /// Minutes until the current state ends; nil when that can't be told, so keep showing the last value
    public var minutesLeft: Int?
    public var stations: [Int: StopLineState]
}

/// Ride progress (`use-ride-progress/utils.ts`, `get-stop-stations-status.ts`).
extension RouteItem {
    /// Station, status, countdown and timeline at `now`, all from this route and clock. `enabled` (RN's
    /// `isRideOnThisRoute`) gates the timeline only.
    public func rideProgress(at now: Date, enabled: Bool) -> RideProgress {
        let nextStationId = closestStation(at: now)
        let delay = rideStateDelay(nextStationId: nextStationId, now: now)
        let status = rideStatus(
            train: train(atStation: nextStationId), nextStationId: nextStationId, delay: delay, now: now)
        let state = RideState(status: status, delay: delay, nextStationId: nextStationId)
        return RideProgress(
            state: state,
            minutesLeft: statusEndDate(state, now: now).map { RideProgress.minutesUntil($0, now: now) },
            stations: stopStationStates(nextStationId: nextStationId, status: status, enabled: enabled)
        )
    }

    /// When the current ride state ends (`getStatusEndDate`); nil when the station isn't part of the route.
    public func statusEndDate(_ state: RideState, now: Date) -> Date? {
        guard let train = train(atStation: state.nextStationId) else { return nil }
        let departure = train.departureTime.addingRideMinutes(state.delay)

        switch state.status {
        case .waitForTrain, .inExchange:
            return departure
        case .inTransit where train.originStationId == state.nextStationId && departure > now:
            let previous = previousTrain(atStation: state.nextStationId) ?? train
            return previous.arrivalTime.addingRideMinutes(state.delay)
        default:
            return train.arrivalTime.addingRideMinutes(state.delay)
        }
    }

    /// When the current ride state started, for the Live Activity's progress ring. No RN counterpart: this follows
    /// `getStatusStartDate` in the widget's `ActivityUtils.swift`. Nil when the station isn't part of the route.
    public func statusStartDate(_ state: RideState, activityStartDate: Date, now: Date) -> Date? {
        guard let train = train(atStation: state.nextStationId) else { return nil }
        let departure = train.departureTime.addingRideMinutes(state.delay)

        switch state.status {
        case .waitForTrain:
            return activityStartDate
        case .inExchange:
            // Since the incoming train's forecast arrival; state.delay is the onward train's departure forecast
            guard let previous = previousTrain(atStation: state.nextStationId) else {
                return now.addingRideMinutes(state.delay)  // the widget's fallback
            }
            return previous.arrivalTime.addingRideMinutes(previous.arrivalDelay)
        case .inTransit where train.originStationId == state.nextStationId && departure > now:
            let previous = previousTrain(atStation: state.nextStationId) ?? train
            return previous.departureTime.addingRideMinutes(state.delay)
        default:
            return departure
        }
    }

    /// The leg that ends at the station. At a change station `train(atStation:)` finds the onward train instead.
    public func alightingTrain(atStation stationId: Int) -> Train? {
        trains.first { $0.destinationStationId == stationId }
    }

    /// The Live Activity's pushed `getOff` (apps/api sends it a minute before a leg arrives, with that leg's arrival
    /// forecast): from the alighting train's departure to its arrival, both pushed by `delay`. Nil when no leg ends there.
    public func getOffInterval(nextStationId: Int, delay: Int) -> (start: Date, end: Date)? {
        guard let train = alightingTrain(atStation: nextStationId) else { return nil }
        return (train.departureTime.addingRideMinutes(delay), train.arrivalTime.addingRideMinutes(delay))
    }

    /// Stops left until the ride's destination, change stations and the destination included. Native only (Siri's
    /// current ride): while waiting for a train, its stops all count; at a change station, the onward train's.
    public func stopsLeft(nextStationId: Int, status: RideStatus) -> Int {
        let stops = trains.flatMap { $0.stopStations.map(\.stationId) + [$0.destinationStationId] }
        switch status {
        case .arrived: return 0
        case .inExchange:
            guard let index = stops.firstIndex(of: nextStationId) else { return stops.count }
            return stops.count - index - 1
        default:
            guard let index = stops.firstIndex(of: nextStationId) else { return stops.count }
            return stops.count - index
        }
    }

    /// RN's `rideProgress`: the next stop's index on its train and the train's stop count, the destination counting as
    /// the last; (0, 0) when the station isn't part of the route.
    public func stationProgress(nextStationId: Int) -> (index: Int, total: Int) {
        guard let train = train(atStation: nextStationId) else { return (0, 0) }
        if let index = train.stopStations.firstIndex(where: { $0.stationId == nextStationId }) {
            return (index, train.stopStations.count + 1)
        }
        if let destination = trains.first(where: { $0.destinationStationId == nextStationId }) {
            let count = destination.stopStations.count + 1
            return (count - 1, count)
        }
        return (0, 0)
    }

    /// The timeline's line states for every stop station, by station id (`getStopStationStatus`).
    public func stopStationStates(nextStationId: Int, status: RideStatus, enabled: Bool = true) -> [Int: StopLineState]
    {
        guard enabled else { return [:] }
        var states: [Int: StopLineState] = [:]
        for train in trains {
            for stop in train.stopStations { states[stop.stationId] = .idle }
        }

        // The next station isn't on the route, e.g. while a refetched route replaces the previous one
        guard let train = train(atStation: nextStationId) else { return states }
        let trainIndex = trains.firstIndex(of: train) ?? 0
        for previous in trains[..<trainIndex] {
            for stop in previous.stopStations { states[stop.stationId] = .passed }
        }

        // Past the origin, so the train has departed
        if train.originStationId != nextStationId {
            let nextIndex = train.stopStations.firstIndex { $0.stationId == nextStationId } ?? -1
            if nextIndex >= 0 { states[nextStationId] = StopLineState(top: .inProgress, bottom: .idle) }

            var lastVisitedIndex = nextIndex - 1
            if lastVisitedIndex >= 0 {
                states[train.stopStations[lastVisitedIndex].stationId] = StopLineState(
                    top: .passed, bottom: .inProgress)
            }
            // Heading to the destination, which isn't a stop station: every stop is behind
            if nextIndex < 0 { lastVisitedIndex = train.stopStations.count }
            for stop in train.stopStations.prefix(max(0, lastVisitedIndex)) { states[stop.stationId] = .passed }
        }

        if train.destinationStationId == nextStationId {
            if status != .arrived, let last = train.stopStations.last {
                states[last.stationId] = StopLineState(top: .passed, bottom: .inProgress)
            }
            states[nextStationId] = status == .arrived ? .passed : StopLineState(top: .passed, bottom: .inProgress)
        }
        return states
    }
}

extension RideProgress {
    /// date-fns `differenceInMinutes(date, now, { roundingMethod: "ceil" })`. The widget's `getMinutesLeft` rounds to
    /// the nearest minute and never goes below 1 instead.
    public static func minutesUntil(_ date: Date, now: Date) -> Int {
        let minutes = (date.timeIntervalSince(now) / 60).rounded(.up)
        return minutes.isFinite ? Int(minutes) : 0
    }
}
