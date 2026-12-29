import Foundation

/// A live ride as the ride history keeps it, for the statistics screen (`RideRecord.kt`). Only what can't be worked out
/// later: distances, durations and station names come from the stations and times. An unknown value is nil, never a
/// default, so a ride without live data doesn't count as punctual.
public struct RideRecord: Codable, Sendable, Hashable, Identifiable {
    public enum Source: String, Codable, Sendable {
        /// The rider started it, in the app or through Siri
        case manual
        /// The server started it for a recurring ride
        case automatic
    }

    public enum End: String, Codable, Sendable {
        /// Seen reaching the destination
        case arrived
        /// The rider ended it, at `stoppedAt`: possibly long before the destination, or a while after it
        case stopped
    }

    public struct Leg: Codable, Sendable, Hashable {
        public var trainNumber: Int
        public var originStationId: Int
        public var destinationStationId: Int
        /// Scheduled
        public var departureTime: Date
        public var arrivalTime: Date
        /// The stops between the two stations, in order
        public var stopStationIds: [Int]
        /// Minutes late where the rider boards and gets off, as last forecast; nil when never known. Each with when it
        /// was forecast, so one from before the trip isn't taken for how it went.
        public var departureDelay: Int?
        public var departureDelayAt: Date?
        public var arrivalDelay: Int?
        public var arrivalDelayAt: Date?
        public var isCancelled: Bool
        /// The train skipped the boarding / alighting station
        public var originCancelled: Bool
        public var destinationCancelled: Bool

        init(_ train: Train, delaysAt: Date?) {
            trainNumber = train.trainNumber
            originStationId = train.originStationId
            destinationStationId = train.destinationStationId
            departureTime = train.departureTime
            arrivalTime = train.arrivalTime
            stopStationIds = train.stopStations.map(\.stationId)
            departureDelay = train.knownDelay(at: train.originStationId, due: train.departureTime, seenAt: delaysAt)
            departureDelayAt = departureDelay == nil ? nil : delaysAt
            arrivalDelay = train.knownDelay(at: train.destinationStationId, due: train.arrivalTime, seenAt: delaysAt)
            arrivalDelayAt = arrivalDelay == nil ? nil : delaysAt
            isCancelled = train.isCancelled
            originCancelled = train.originCancelled
            destinationCancelled = train.destinationCancelled
        }

        /// The newer known delays win, whichever arrives first; the schedule stays the one the ride started with
        mutating func merge(_ other: Leg) {
            if other.departureDelay != nil,
                departureDelay == nil || (other.departureDelayAt ?? .distantPast) >= (departureDelayAt ?? .distantPast)
            {
                departureDelay = other.departureDelay
                departureDelayAt = other.departureDelayAt
            }
            if other.arrivalDelay != nil,
                arrivalDelay == nil || (other.arrivalDelayAt ?? .distantPast) >= (arrivalDelayAt ?? .distantPast)
            {
                arrivalDelay = other.arrivalDelay
                arrivalDelayAt = other.arrivalDelayAt
            }
            isCancelled = isCancelled || other.isCancelled
            originCancelled = originCancelled || other.originCancelled
            destinationCancelled = destinationCancelled || other.destinationCancelled
        }
    }

    /// The server's ride id
    public var id: String
    /// Nil for a ride first seen when it ended, e.g. one the RN app started
    public var source: Source?
    public var startedAt: Date?
    /// Nil while it runs, and for good when the app never saw how it ended
    public var end: End?
    public var stoppedAt: Date?
    /// The delay the server reported the arrival with, over any forecast. The server also says 0 when it had no live
    /// data, so a 0 alone doesn't prove the train was on time.
    public var reportedArrivalDelay: Int?
    public var legs: [Leg]

    /// - Parameter delaysAt: when the route's live delays were read
    public init(
        id: String, route: RouteItem, delaysAt: Date?, source: Source? = nil, startedAt: Date? = nil, end: End? = nil,
        stoppedAt: Date? = nil
    ) {
        self.id = id
        self.source = source
        self.startedAt = startedAt
        self.end = end
        self.stoppedAt = stoppedAt
        legs = route.trains.map { Leg($0, delaysAt: delaysAt) }
    }

    /// Adds what another sighting of the same ride knows. The order doesn't matter: a late start fills in a ride that
    /// already ended, and never reopens it.
    mutating func merge(_ other: RideRecord) {
        // A ride Siri started registers as the server's first
        source = source == .manual || other.source == .manual ? .manual : source ?? other.source
        startedAt = startedAt ?? other.startedAt
        if end == nil || end == other.end { stoppedAt = stoppedAt ?? other.stoppedAt }
        end = end ?? other.end
        reportedArrivalDelay = reportedArrivalDelay ?? other.reportedArrivalDelay
        guard legs.map(\.trainNumber) == other.legs.map(\.trainNumber) else { return }
        for index in legs.indices { legs[index].merge(other.legs[index]) }
    }

    /// The server's last word on the ride: it arrived, this late
    mutating func arrive(delay: Int) {
        end = end ?? .arrived
        reportedArrivalDelay = reportedArrivalDelay ?? max(0, delay)
    }

    /// Whether a newer sighting still says all this one does. When it doesn't, e.g. a station's forecast is gone once
    /// the train left it, this one must be recorded before it's replaced.
    public func isCovered(by newer: RideRecord) -> Bool {
        var merged = self
        merged.merge(newer)
        return merged.legs == newer.legs
    }
}

/// Every ride, in the order they were first recorded
public struct RideHistory: Codable, Sendable, Equatable {
    public var rides: [RideRecord] = []

    public init() {}

    public mutating func record(_ ride: RideRecord) {
        // The ride is nearly always the newest
        if let index = rides.lastIndex(where: { $0.id == ride.id }) {
            rides[index].merge(ride)
        } else if !ride.legs.isEmpty {
            rides.append(ride)
        }
    }

    public mutating func recordArrival(rideId: String, delay: Int) {
        guard let index = rides.lastIndex(where: { $0.id == rideId }) else { return }
        rides[index].arrive(delay: delay)
    }
}

extension Train {
    /// `stationDelay`, but nil when the API didn't know the delay at this station, which `stationDelay` reads as the
    /// train's current delay or as on time. The train's own delay only counts without any station forecasts and until
    /// the train is through the station: later on it says how late the train is somewhere else.
    func knownDelay(at stationId: Int, due scheduled: Date, seenAt: Date?) -> Int? {
        let delay = stationDelay(at: stationId)
        let forecasts = (etaDiffTimes ?? []).filter { $0.difMin?.isFinite == true }
        if forecasts.contains(where: { $0.stationId == stationId }) { return delay }
        guard forecasts.isEmpty, trainPosition?.calcDiffMinutes != nil, !hasPassedStation(stationId), let seenAt,
            seenAt <= scheduled.addingTimeInterval(TimeInterval(delay + 2) * 60)
        else { return nil }
        return delay
    }
}
