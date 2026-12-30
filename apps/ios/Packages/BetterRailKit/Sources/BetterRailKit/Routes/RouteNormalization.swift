import Foundation

/// Shapes a timetable response for the UI, as `route-api.ts` does. Unlike RN, a travel without trains or with an
/// unreadable time is skipped rather than failing the whole day (as on Android).
public enum RouteNormalization {
    /// - Parameter requestDay: the start of the searched service day in Israel (`IsraelTime.day(fromAPI:)`)
    public static func routes(from travels: [RailAPI.Travel], requestDay: Date, stations: Stations) -> [RouteItem] {
        RouteDurationFlags.apply(to: serviceDayRoutes(from: travels, requestDay: requestDay, stations: stations))
    }

    /// The asked travels and, when wanted, the alternative ones, in one list by departure (`RouteApi.mapResult`).
    public static func routes(
        from travels: [RailAPI.Travel], alternative: RailAPI.AlternativeTravels?, withAlternative: Bool,
        isFallback: Bool = false, requestDay: Date, stations: Stations
    ) -> [RouteItem] {
        day(from: travels, alternative: alternative, isFallback: isFallback, requestDay: requestDay, stations: stations)
            .routes(withAlternative: withAlternative)
    }

    /// The answer's asked and alternative travels, each mapped once, with what the answer covers (`RouteApi.mapDay`).
    public static func day(
        from travels: [RailAPI.Travel], alternative: RailAPI.AlternativeTravels?, isFallback: Bool = false,
        requestDay: Date, stations: Stations
    ) -> DayTimetable {
        func marked(_ routes: [RouteItem]) -> [RouteItem] {
            guard isFallback else { return routes }
            return routes.map {
                var route = $0
                route.isFallback = true
                return route
            }
        }
        // Every travel of the rail API's own counts, also one the app doesn't list: the server judges them all. The
        // changes it adds afterwards don't (`isAdded`): one leaving after the last listed train isn't a train the
        // server saw when it decided. A server that marks none is read as before.
        let departures = travels.filter { $0.isAdded != true }.map { IsraelTime.date(fromAPI: $0.departureTime) }
        let readable = departures.contains(nil) ? nil : departures.compactMap { $0 }
        let calendar = IsraelTime.calendar
        return DayTimetable(
            routes: marked(routes(from: travels, requestDay: requestDay, stations: stations)),
            alternative: alternative.map {
                marked(alternativeRoutes(from: $0, requestDay: requestDay, stations: stations))
            } ?? [],
            lastDeparture: readable?.max(),
            lastDepartureOnDay: readable?.filter { calendar.isDate($0, inSameDayAs: requestDay) }.max())
    }

    /// The open station's travels, marked with their stations. They get no duration flags: comparing them with the
    /// asked trains, which leave from another station, would mislead.
    public static func alternativeRoutes(
        from alternative: RailAPI.AlternativeTravels, requestDay: Date, stations: Stations
    ) -> [RouteItem] {
        let marked = AlternativeStations(
            originId: String(alternative.fromStation), destinationId: String(alternative.toStation))
        return serviceDayRoutes(from: alternative.travels, requestDay: requestDay, stations: stations).map {
            var route = $0
            route.alternative = marked
            return route
        }
    }

    private static func serviceDayRoutes(
        from travels: [RailAPI.Travel], requestDay: Date, stations: Stations
    ) -> [RouteItem] {
        travels.compactMap { travel -> RouteItem? in
            guard let departure = IsraelTime.date(fromAPI: travel.departureTime),
                isOnServiceDay(departure, requestDay: requestDay)
            else { return nil }
            return route(from: travel, stations: stations)
        }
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
