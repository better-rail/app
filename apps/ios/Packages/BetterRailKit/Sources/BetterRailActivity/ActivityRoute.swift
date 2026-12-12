import BetterRailKit
import Foundation

// The route inside `BetterRailActivityAttributes`: the widget's `Route` (`targets/widget/Shared/RouteModel.swift`),
// which keeps the rail API's names (`orignStation`, `destPlatform`) and time strings. apps/api builds the same shape
// (`toActivityRoute` in `devices/auto-start.ts`). Keep the synthesized Codable; it's part of the attributes' JSON.

public struct ActivityRoute: Codable, Sendable, Hashable {
    /// "2026-12-13T07:45:00", Israel wall clock
    public var departureTime: String
    public var arrivalTime: String
    public var trains: [ActivityTrain]
    public var viaStationId: String?

    public init(departureTime: String, arrivalTime: String, trains: [ActivityTrain], viaStationId: String? = nil) {
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.trains = trains
        self.viaStationId = viaStationId
    }
}

public struct ActivityTrain: Codable, Sendable, Hashable {
    public var trainNumber: Int
    /// Sic: the rail API's spelling
    public var orignStation: Int
    public var destinationStation: Int
    public var arrivalTime: String
    public var departureTime: String
    public var stopStations: [ActivityStopStation]
    public var routeStations: [ActivityRouteStation]
    public var originPlatform: Int
    public var destPlatform: Int
    public var trainPosition: ActivityTrainPosition?

    public init(
        trainNumber: Int, orignStation: Int, destinationStation: Int, arrivalTime: String, departureTime: String,
        stopStations: [ActivityStopStation], routeStations: [ActivityRouteStation], originPlatform: Int,
        destPlatform: Int, trainPosition: ActivityTrainPosition?
    ) {
        self.trainNumber = trainNumber
        self.orignStation = orignStation
        self.destinationStation = destinationStation
        self.arrivalTime = arrivalTime
        self.departureTime = departureTime
        self.stopStations = stopStations
        self.routeStations = routeStations
        self.originPlatform = originPlatform
        self.destPlatform = destPlatform
        self.trainPosition = trainPosition
    }

    public var delay: Int { trainPosition?.calcDiffMinutes ?? 0 }
}

public struct ActivityStopStation: Codable, Sendable, Hashable {
    public var stationId: Int
    public var platform: Int
    public var arrivalTime: String
    public var departureTime: String

    public init(stationId: Int, platform: Int, arrivalTime: String, departureTime: String) {
        self.stationId = stationId
        self.platform = platform
        self.arrivalTime = arrivalTime
        self.departureTime = departureTime
    }
}

public struct ActivityRouteStation: Codable, Sendable, Hashable {
    public var stationId: Int
    /// "HH:mm"
    public var arrivalTime: String
    public var platform: Int

    public init(stationId: Int, arrivalTime: String, platform: Int) {
        self.stationId = stationId
        self.arrivalTime = arrivalTime
        self.platform = platform
    }
}

public struct ActivityTrainPosition: Codable, Sendable, Hashable {
    /// The server sends null when the rail API has no position
    public var calcDiffMinutes: Int?

    public init(calcDiffMinutes: Int?) {
        self.calcDiffMinutes = calcDiffMinutes
    }
}

extension ActivityRoute {
    /// The app's route in the activity's shape, as `prepareDataForLiveActivities` (`ios-helpers.tsx`) hands it over:
    /// the API's time strings and field names back in place of the normalized ones.
    public init(_ route: RouteItem) {
        self.init(
            departureTime: route.departureTimeString,
            arrivalTime: route.arrivalTimeString,
            trains: route.trains.map { train in
                ActivityTrain(
                    trainNumber: train.trainNumber,
                    orignStation: train.originStationId,
                    destinationStation: train.destinationStationId,
                    arrivalTime: train.arrivalTimeString,
                    departureTime: train.departureTimeString,
                    stopStations: train.stopStations.map {
                        ActivityStopStation(
                            stationId: $0.stationId, platform: $0.platform, arrivalTime: $0.arrivalTimeString,
                            departureTime: $0.departureTimeString
                        )
                    },
                    routeStations: train.routeStations.map {
                        ActivityRouteStation(stationId: $0.stationId, arrivalTime: $0.arrivalTime, platform: $0.platform)
                    },
                    originPlatform: train.originPlatform,
                    destPlatform: train.destinationPlatform,
                    trainPosition: train.trainPosition.map { ActivityTrainPosition(calcDiffMinutes: $0.calcDiffMinutes) }
                )
            },
            viaStationId: route.viaStationId
        )
    }

    /// The app's model of this route, so the activity reads its state with the app's ride helpers. Times are Israel
    /// time; an unreadable one counts as `fallback` (the widget's `isoDateStringToDate` used now). Each train keeps
    /// only its own delay: the activity's route carries no per-station forecasts.
    public func routeItem(fallback: Date) -> RouteItem {
        func date(_ string: String) -> Date { IsraelTime.date(fromAPI: string) ?? fallback }
        let trains = trains.map { train in
            Train(
                trainNumber: train.trainNumber,
                originStationId: train.orignStation,
                destinationStationId: train.destinationStation,
                departureTime: date(train.departureTime),
                departureTimeString: train.departureTime,
                arrivalTime: date(train.arrivalTime),
                arrivalTimeString: train.arrivalTime,
                originPlatform: train.originPlatform,
                destinationPlatform: train.destPlatform,
                stopStations: train.stopStations.map {
                    StopStation(
                        stationId: $0.stationId, arrivalTime: date($0.arrivalTime), arrivalTimeString: $0.arrivalTime,
                        departureTime: date($0.departureTime), departureTimeString: $0.departureTime,
                        platform: $0.platform)
                },
                routeStations: train.routeStations.map {
                    RouteStation(stationId: $0.stationId, arrivalTime: $0.arrivalTime, platform: $0.platform)
                },
                lastStopStationId: train.routeStations.last?.stationId,
                delay: train.delay,
                trainPosition: train.trainPosition.map { TrainPosition(calcDiffMinutes: $0.calcDiffMinutes) }
            )
        }
        return RouteItem(
            departureTime: date(departureTime),
            departureTimeString: departureTime,
            arrivalTime: date(arrivalTime),
            arrivalTimeString: arrivalTime,
            trains: trains,
            delay: trains.first?.delay ?? 0,
            viaStationId: viaStationId
        )
    }

    /// ActivityKit rejects attributes over 4 KB, which full `routeStations` push 3-train routes past. The activity only
    /// reads each train's last stop, so keep just that.
    public func trimmedForActivity() -> ActivityRoute {
        var route = self
        for index in route.trains.indices {
            route.trains[index].routeStations = Array(route.trains[index].routeStations.suffix(1))
        }
        return route
    }
}
