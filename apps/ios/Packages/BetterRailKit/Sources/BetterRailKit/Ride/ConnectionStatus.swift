import Foundation

/// What the live positions say about a connecting train the late train may not make (`connection-status.ts`).
public enum ConnectionStatus: String, Sendable, Hashable {
    /// Its departure time has passed but it's still standing at the change station
    case stillAtStation
    /// It left the change station before the first train got there
    case left
    /// Nothing to add to the delay-based prediction
    case unknown

    public init(first: Train, second: Train, now: Date) {
        self = Self.status(first, second, now: now)
    }

    private static func status(_ first: Train, _ second: Train, now: Date) -> ConnectionStatus {
        let stationId = second.originStationId
        // Once the first train is at the station, the rider can see for themselves
        guard isBefore(first, stationId) else { return .unknown }
        guard let current = second.trainPosition?.currentLastStation, current != 0 else { return .unknown }

        if current == stationId {
            // Without the next station we can't tell standing from leaving
            guard let next = second.trainPosition?.nextStation else { return .unknown }
            if next != 0 { return .left }
            // Standing there before its departure time is just the timetable
            return now >= second.departureTime ? .stillAtStation : .unknown
        }

        if let currentIndex = runIndex(second, current), let stationIndex = runIndex(second, stationId),
            currentIndex > stationIndex
        {
            return .left
        }
        return .unknown
    }

    private static func runIndex(_ train: Train, _ stationId: Int) -> Int? {
        train.routeStations.firstIndex { $0.stationId == stationId }
    }

    /// True while the train hasn't reached the station yet. Unknown positions count as false.
    private static func isBefore(_ train: Train, _ stationId: Int) -> Bool {
        guard let current = train.trainPosition?.currentLastStation, current != 0,
            let currentIndex = runIndex(train, current), let stationIndex = runIndex(train, stationId)
        else { return false }
        return currentIndex < stationIndex
    }
}
