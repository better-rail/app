import BetterRailKit
import Foundation

/// The ride's route as `route-api.ts` stored it (`RouteItem` in `rail-api.types.ts`). Times are read from the API's
/// `…TimeString`s, which carry Israel's wall clock; the live parts (position, forecasts, cars) are the API's own JSON.
struct LegacyRoute: Decodable {
    var departureTimeString: String
    var arrivalTimeString: String
    var trains: [LegacyTrain]
    var delay: Int?
    var isCancelled: Bool?
    var isMuchLonger: Bool?
    var isMuchShorter: Bool?
    var overtakenBy: Overtaking?
    var viaStationId: String?

    struct Overtaking: Decodable {
        /// RN's convention: Israel's wall clock read in the device's zone
        var departureTime: Double
        var arrivalTime: Double
        var trainNumbers: [Int]
    }

    enum CodingKeys: String, CodingKey {
        case departureTimeString, arrivalTimeString, trains, delay, isCancelled, isMuchLonger, isMuchShorter
        case overtakenBy, viaStationId
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        departureTimeString = try c.decode(String.self, forKey: .departureTimeString)
        arrivalTimeString = try c.decode(String.self, forKey: .arrivalTimeString)
        trains = try c.decode([LegacyTrain].self, forKey: .trains)
        delay = c.lenientInt(.delay)
        isCancelled = try? c.decodeIfPresent(Bool.self, forKey: .isCancelled)
        isMuchLonger = try? c.decodeIfPresent(Bool.self, forKey: .isMuchLonger)
        isMuchShorter = try? c.decodeIfPresent(Bool.self, forKey: .isMuchShorter)
        overtakenBy = try? c.decodeIfPresent(Overtaking.self, forKey: .overtakenBy)
        viaStationId =
            (try? c.decodeIfPresent(String.self, forKey: .viaStationId)) ?? c.lenientInt(.viaStationId).map(String.init)
    }

    func route(deviceTimeZone: TimeZone) throws -> RouteItem {
        guard let departure = IsraelTime.date(fromAPI: departureTimeString),
            let arrival = IsraelTime.date(fromAPI: arrivalTimeString)
        else { throw LegacyJSON.Failure("route times") }
        guard !trains.isEmpty else { throw LegacyJSON.Failure("route without trains") }
        let overtaking = overtakenBy.flatMap { o -> OvertakingRoute? in
            guard let departure = IsraelTime.date(fromLegacyMillis: o.departureTime, deviceTimeZone: deviceTimeZone),
                let arrival = IsraelTime.date(fromLegacyMillis: o.arrivalTime, deviceTimeZone: deviceTimeZone)
            else { return nil }
            return OvertakingRoute(departureTime: departure, arrivalTime: arrival, trainNumbers: o.trainNumbers)
        }
        let trains = try trains.map { try $0.train() }
        return RouteItem(
            departureTime: departure,
            departureTimeString: departureTimeString,
            arrivalTime: arrival,
            arrivalTimeString: arrivalTimeString,
            trains: trains,
            delay: delay ?? trains[0].delay,
            isCancelled: isCancelled ?? false,
            isMuchLonger: isMuchLonger ?? false,
            isMuchShorter: isMuchShorter ?? false,
            overtakenBy: overtaking,
            viaStationId: viaStationId
        )
    }
}

struct LegacyTrain: Decodable {
    var trainNumber: Int
    var originStationId: Int
    var destinationStationId: Int
    var departureTimeString: String
    var arrivalTimeString: String
    var originPlatform: Int?
    var destinationPlatform: Int?
    var stopStations: [Stop]
    var routeStations: [RouteStation]
    var isLastStopChanged: Bool?
    var isCancelled: Bool?
    var originCancelled: Bool?
    var destinationCancelled: Bool?
    var originPlatformChanged: Bool?
    var destinationPlatformChanged: Bool?
    var delay: Int?
    var trainPosition: TrainPosition?
    var etaDiffTimes: [EtaDiffTime]?
    var visaWagonData: VisaWagonData?

    struct Stop: Decodable {
        var stationId: Int
        var arrivalTimeString: String
        var departureTimeString: String
        var platform: Int?
        var platformChanged: Bool?
        var cancelled: Bool?
    }

    enum CodingKeys: String, CodingKey {
        case trainNumber, originStationId, destinationStationId, departureTimeString, arrivalTimeString
        case originPlatform, destinationPlatform, stopStations, routeStations, isLastStopChanged, isCancelled
        case originCancelled, destinationCancelled, originPlatformChanged, destinationPlatformChanged, delay
        case trainPosition, etaDiffTimes, visaWagonData
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trainNumber = try c.decode(Int.self, forKey: .trainNumber)
        originStationId = try c.decode(Int.self, forKey: .originStationId)
        destinationStationId = try c.decode(Int.self, forKey: .destinationStationId)
        departureTimeString = try c.decode(String.self, forKey: .departureTimeString)
        arrivalTimeString = try c.decode(String.self, forKey: .arrivalTimeString)
        originPlatform = c.lenientInt(.originPlatform)
        destinationPlatform = c.lenientInt(.destinationPlatform)
        stopStations = try c.decodeIfPresent([Stop].self, forKey: .stopStations) ?? []
        routeStations = try c.decodeIfPresent([RouteStation].self, forKey: .routeStations) ?? []
        isLastStopChanged = try? c.decodeIfPresent(Bool.self, forKey: .isLastStopChanged)
        isCancelled = try? c.decodeIfPresent(Bool.self, forKey: .isCancelled)
        originCancelled = try? c.decodeIfPresent(Bool.self, forKey: .originCancelled)
        destinationCancelled = try? c.decodeIfPresent(Bool.self, forKey: .destinationCancelled)
        originPlatformChanged = try? c.decodeIfPresent(Bool.self, forKey: .originPlatformChanged)
        destinationPlatformChanged = try? c.decodeIfPresent(Bool.self, forKey: .destinationPlatformChanged)
        delay = c.lenientInt(.delay)
        // Live data the ride refetches anyway: a part that doesn't decode is left out
        trainPosition = try? c.decodeIfPresent(TrainPosition.self, forKey: .trainPosition)
        etaDiffTimes = try? c.decodeIfPresent([EtaDiffTime].self, forKey: .etaDiffTimes)
        visaWagonData = try? c.decodeIfPresent(VisaWagonData.self, forKey: .visaWagonData)
    }

    func train() throws -> Train {
        guard let departure = IsraelTime.date(fromAPI: departureTimeString),
            let arrival = IsraelTime.date(fromAPI: arrivalTimeString)
        else { throw LegacyJSON.Failure("train \(trainNumber) times") }
        let stops = try stopStations.map { stop in
            guard let stopArrival = IsraelTime.date(fromAPI: stop.arrivalTimeString),
                let stopDeparture = IsraelTime.date(fromAPI: stop.departureTimeString)
            else { throw LegacyJSON.Failure("train \(trainNumber) stop times") }
            return StopStation(
                stationId: stop.stationId, arrivalTime: stopArrival, arrivalTimeString: stop.arrivalTimeString,
                departureTime: stopDeparture, departureTimeString: stop.departureTimeString, platform: stop.platform ?? 0,
                platformChanged: stop.platformChanged ?? false, cancelled: stop.cancelled ?? false
            )
        }
        let changed = isLastStopChanged ?? false
        return Train(
            trainNumber: trainNumber,
            originStationId: originStationId,
            destinationStationId: destinationStationId,
            departureTime: departure,
            departureTimeString: departureTimeString,
            arrivalTime: arrival,
            arrivalTimeString: arrivalTimeString,
            originPlatform: originPlatform ?? 0,
            destinationPlatform: destinationPlatform ?? 0,
            stopStations: stops,
            routeStations: routeStations,
            // RN stored only the changed last stop's name; the ride's next refetch fills its id
            lastStopStationId: changed ? nil : routeStations.last?.stationId,
            isLastStopChanged: changed,
            isCancelled: isCancelled ?? false,
            originCancelled: originCancelled ?? false,
            destinationCancelled: destinationCancelled ?? false,
            originPlatformChanged: originPlatformChanged ?? false,
            destinationPlatformChanged: destinationPlatformChanged ?? false,
            delay: delay ?? trainPosition?.calcDiffMinutes ?? 0,
            trainPosition: trainPosition,
            etaDiffTimes: etaDiffTimes,
            visaWagonData: visaWagonData
        )
    }
}

extension LegacyTrain.Stop {
    enum CodingKeys: String, CodingKey {
        case stationId, arrivalTimeString, departureTimeString, platform, platformChanged, cancelled
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stationId = try c.decode(Int.self, forKey: .stationId)
        arrivalTimeString = try c.decode(String.self, forKey: .arrivalTimeString)
        departureTimeString = try c.decode(String.self, forKey: .departureTimeString)
        platform = c.lenientInt(.platform)
        platformChanged = try? c.decodeIfPresent(Bool.self, forKey: .platformChanged)
        cancelled = try? c.decodeIfPresent(Bool.self, forKey: .cancelled)
    }
}

extension KeyedDecodingContainer {
    /// A whole number JSON may carry as a float
    fileprivate func lenientInt(_ key: Key) -> Int? {
        if let int = try? decodeIfPresent(Int.self, forKey: key) { return int }
        // Int(exactly:) is nil for a value Int can't hold (1e30) instead of trapping
        guard let double = try? decodeIfPresent(Double.self, forKey: key) else { return nil }
        return Int(exactly: double.rounded())
    }
}
