import Foundation

/// Shapes a timetable response for the UI, as `route-api.ts` does. Unlike RN, a travel without trains or with an
/// unreadable time is skipped rather than failing the whole day (as on Android), and so is a slower alternative to
/// another travel's departure (`withoutSlowerAlternatives`).
public enum RouteNormalization {
    /// - Parameter requestDay: the start of the searched service day in Israel (`IsraelTime.day(fromAPI:)`)
    public static func routes(from travels: [RailAPI.Travel], requestDay: Date, stations: Stations) -> [RouteItem] {
        let routes = travels.compactMap { travel -> RouteItem? in
            guard let departure = IsraelTime.date(fromAPI: travel.departureTime),
                isOnServiceDay(departure, requestDay: requestDay)
            else { return nil }
            return route(from: travel, stations: stations)
        }
        return RouteDurationFlags.apply(to: withoutSlowerAlternatives(routes))
    }

    /// Drops a route when another leaves at the same time and gets there sooner with no more changes (or as soon with
    /// fewer). The timetable can offer one departure with a choice of where to change, e.g. Be'er Sheva's 12:12
    /// changing at Rishon LeTsiyon - Moshe Dayan for 13:48 or at Ashdod for 14:03; the slower choice is never worth
    /// taking, and the change-station picker still reaches it. A cancelled route never hides another.
    public static func withoutSlowerAlternatives(_ routes: [RouteItem]) -> [RouteItem] {
        let byDeparture = Dictionary(grouping: routes.indices, by: { routes[$0].departureTime })
        return routes.indices.filter { index in
            let route = routes[index]
            return !(byDeparture[route.departureTime] ?? []).contains { otherIndex in
                let other = routes[otherIndex]
                return otherIndex != index && !other.isCancelled && other.trains.count <= route.trains.count
                    && other.arrivalTime <= route.arrivalTime
                    && (other.arrivalTime < route.arrivalTime || other.trains.count < route.trains.count)
            }
        }
        .map { routes[$0] }
    }

    /// The API can return the next day's departures: keep only those between midnight and 02:00.
    public static func isOnServiceDay(_ departure: Date, requestDay: Date) -> Bool {
        let calendar = IsraelTime.calendar
        let day = calendar.startOfDay(for: departure)
        if day == calendar.startOfDay(for: requestDay) { return true }
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: requestDay)) else {
            return false
        }
        return day == nextDay && calendar.component(.hour, from: departure) < 2
    }

    static func route(from travel: RailAPI.Travel, stations: Stations) -> RouteItem? {
        guard let departure = IsraelTime.date(fromAPI: travel.departureTime),
            let arrival = IsraelTime.date(fromAPI: travel.arrivalTime)
        else { return nil }
        var trains: [Train] = []
        for apiTrain in travel.trains ?? [] {
            guard let train = train(from: apiTrain, stations: stations) else { return nil }
            trains.append(train)
        }
        guard let first = trains.first else { return nil }
        return RouteItem(
            departureTime: departure,
            departureTimeString: travel.departureTime,
            arrivalTime: arrival,
            arrivalTimeString: travel.arrivalTime,
            trains: trains,
            delay: first.delay,
            isCancelled: trains.contains { $0.isCancelled || $0.originCancelled || $0.destinationCancelled }
        )
    }

    static func train(from train: RailAPI.Train, stations: Stations) -> Train? {
        guard let departure = IsraelTime.date(fromAPI: train.departureTime),
            let arrival = IsraelTime.date(fromAPI: train.arrivalTime)
        else { return nil }
        var stopStations: [StopStation] = []
        for stop in train.stopStations ?? [] {
            guard let stopArrival = IsraelTime.date(fromAPI: stop.arrivalTime),
                let stopDeparture = IsraelTime.date(fromAPI: stop.departureTime)
            else { return nil }
            stopStations.append(
                StopStation(
                    stationId: stop.stationId,
                    arrivalTime: stopArrival,
                    arrivalTimeString: stop.arrivalTime,
                    departureTime: stopDeparture,
                    departureTimeString: stop.departureTime,
                    platform: stop.platform ?? 0,
                    platformChanged: stop.platformChanged ?? false,
                    cancelled: stop.cancelled ?? false
                )
            )
        }
        let routeStations = train.routeStations ?? []
        let scheduledLast = routeStations.last?.stationId
        // A "ghost" station the list doesn't have keeps the scheduled last stop
        let lastStop = train.actualLastStationId.flatMap { stations[$0] != nil ? $0 : nil } ?? scheduledLast
        let cancelled = { (id: Int) in routeStations.first { $0.stationId == id }?.cancelled ?? false }

        return Train(
            trainNumber: train.trainNumber,
            originStationId: train.orignStation,
            destinationStationId: train.destinationStation,
            departureTime: departure,
            departureTimeString: train.departureTime,
            arrivalTime: arrival,
            arrivalTimeString: train.arrivalTime,
            originPlatform: train.originPlatform ?? 0,
            destinationPlatform: train.destPlatform ?? 0,
            stopStations: stopStations,
            routeStations: routeStations,
            lastStopStationId: lastStop,
            isLastStopChanged: lastStop != scheduledLast,
            isCancelled: train.isCancelled ?? false,
            originCancelled: cancelled(train.orignStation),
            destinationCancelled: cancelled(train.destinationStation),
            originPlatformChanged: train.originPlatformChanged ?? false,
            destinationPlatformChanged: train.destPlatformChanged ?? false,
            delay: train.trainPosition?.calcDiffMinutes ?? 0,
            trainPosition: train.trainPosition,
            etaDiffTimes: train.etaDiffTimes?.compactMap { $0 },
            visaWagonData: train.visaWagonData
        )
    }
}
