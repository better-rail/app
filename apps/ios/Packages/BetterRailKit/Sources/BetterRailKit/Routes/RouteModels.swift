import Foundation

// The app's route model (`RouteItem` / `Train` in `rail-api.types.ts`), shared by the app, widget, watch and Live
// Activity. Times are instants (see `IsraelTime`); the API's strings are kept for wire formats that need them. Station
// names aren't stored: look them up with `Stations`, so they follow the app language.

public struct StopStation: Sendable, Codable, Hashable {
    public var stationId: Int
    public var arrivalTime: Date
    public var arrivalTimeString: String
    public var departureTime: Date
    public var departureTimeString: String
    public var platform: Int
    public var platformChanged: Bool
    public var cancelled: Bool

    public init(
        stationId: Int, arrivalTime: Date, arrivalTimeString: String, departureTime: Date, departureTimeString: String,
        platform: Int, platformChanged: Bool = false, cancelled: Bool = false
    ) {
        self.stationId = stationId
        self.arrivalTime = arrivalTime
        self.arrivalTimeString = arrivalTimeString
        self.departureTime = departureTime
        self.departureTimeString = departureTimeString
        self.platform = platform
        self.platformChanged = platformChanged
        self.cancelled = cancelled
    }
}

public struct Train: Sendable, Codable, Hashable {
    public var trainNumber: Int
    public var originStationId: Int
    public var destinationStationId: Int
    public var departureTime: Date
    public var departureTimeString: String
    public var arrivalTime: Date
    public var arrivalTimeString: String
    public var originPlatform: Int
    public var destinationPlatform: Int
    public var stopStations: [StopStation]
    public var routeStations: [RouteStation]
    /// The train's last stop, live when the realtime feed changed it (RN's `lastStop` holds its name)
    public var lastStopStationId: Int?
    public var isLastStopChanged: Bool
    public var isCancelled: Bool
    /// The train skips this leg's boarding / alighting station
    public var originCancelled: Bool
    public var destinationCancelled: Bool
    public var originPlatformChanged: Bool
    public var destinationPlatformChanged: Bool
    /// Minutes, from `trainPosition.calcDiffMinutes`
    public var delay: Int
    public var trainPosition: TrainPosition?
    public var etaDiffTimes: [EtaDiffTime]?
    public var visaWagonData: VisaWagonData?

    public init(
        trainNumber: Int, originStationId: Int, destinationStationId: Int, departureTime: Date,
        departureTimeString: String, arrivalTime: Date, arrivalTimeString: String, originPlatform: Int,
        destinationPlatform: Int, stopStations: [StopStation] = [], routeStations: [RouteStation] = [],
        lastStopStationId: Int? = nil, isLastStopChanged: Bool = false, isCancelled: Bool = false,
        originCancelled: Bool = false, destinationCancelled: Bool = false, originPlatformChanged: Bool = false,
        destinationPlatformChanged: Bool = false, delay: Int = 0, trainPosition: TrainPosition? = nil,
        etaDiffTimes: [EtaDiffTime]? = nil, visaWagonData: VisaWagonData? = nil
    ) {
        self.trainNumber = trainNumber
        self.originStationId = originStationId
        self.destinationStationId = destinationStationId
        self.departureTime = departureTime
        self.departureTimeString = departureTimeString
        self.arrivalTime = arrivalTime
        self.arrivalTimeString = arrivalTimeString
        self.originPlatform = originPlatform
        self.destinationPlatform = destinationPlatform
        self.stopStations = stopStations
        self.routeStations = routeStations
        self.lastStopStationId = lastStopStationId
        self.isLastStopChanged = isLastStopChanged
        self.isCancelled = isCancelled
        self.originCancelled = originCancelled
        self.destinationCancelled = destinationCancelled
        self.originPlatformChanged = originPlatformChanged
        self.destinationPlatformChanged = destinationPlatformChanged
        self.delay = delay
        self.trainPosition = trainPosition
        self.etaDiffTimes = etaDiffTimes
        self.visaWagonData = visaWagonData
    }
}

/// A later train that arrives sooner with no more changes: the rider is better off waiting for it
public struct OvertakingRoute: Sendable, Codable, Hashable {
    public var departureTime: Date
    public var arrivalTime: Date
    public var trainNumbers: [Int]

    public init(departureTime: Date, arrivalTime: Date, trainNumbers: [Int]) {
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.trainNumbers = trainNumbers
    }
}

/// The stations an open station's trains run between when a picked station is closed at these hours (the night line),
/// e.g. Tel Aviv Savidor for Tel Aviv HaShalom. One or both differ from the picked ones (`RouteModels.kt`).
public struct AlternativeStations: Sendable, Codable, Hashable {
    public var originId: String
    public var destinationId: String

    public init(originId: String, destinationId: String) {
        self.originId = originId
        self.destinationId = destinationId
    }
}

public struct RouteItem: Sendable, Codable, Hashable, Identifiable {
    /// Train numbers repeat daily, so the departure instant tells days apart (`route-list-query.ts`); keyed on the
    /// parsed time, not its spelling, so adjacent service days' copies of a route merge. Stored, as a list asks every
    /// row for it time and again: it follows `departureTime` and `trains`, and isn't encoded.
    public private(set) var id: String
    public var departureTime: Date {
        didSet { id = Self.id(departureTime: departureTime, trains: trains) }
    }
    public var departureTimeString: String
    public var arrivalTime: Date
    public var arrivalTimeString: String
    public var trains: [Train] {
        didSet { id = Self.id(departureTime: departureTime, trains: trains) }
    }
    /// The first train's delay, in minutes
    public var delay: Int
    public var isCancelled: Bool
    public var isMuchLonger: Bool
    public var isMuchShorter: Bool
    public var overtakenBy: OvertakingRoute?
    /// Change station the rider picked
    public var viaStationId: String?
    /// Set on another station's trains the search added for hours the picked stations have none
    public var alternative: AlternativeStations?
    /// True when it comes from the Ministry of Transport's timetable, as Israel Railways' API didn't answer. Optional, so
    /// routes stored without it still decode.
    public var isFallback: Bool?

    public init(
        departureTime: Date, departureTimeString: String, arrivalTime: Date, arrivalTimeString: String, trains: [Train],
        delay: Int = 0, isCancelled: Bool = false, isMuchLonger: Bool = false, isMuchShorter: Bool = false,
        overtakenBy: OvertakingRoute? = nil, viaStationId: String? = nil, alternative: AlternativeStations? = nil
    ) {
        self.departureTime = departureTime
        self.departureTimeString = departureTimeString
        self.arrivalTime = arrivalTime
        self.arrivalTimeString = arrivalTimeString
        self.trains = trains
        self.delay = delay
        self.isCancelled = isCancelled
        self.isMuchLonger = isMuchLonger
        self.isMuchShorter = isMuchShorter
        self.overtakenBy = overtakenBy
        self.viaStationId = viaStationId
        self.alternative = alternative
        id = Self.id(departureTime: departureTime, trains: trains)
    }

    // `id` is left out, so stored routes and the wire formats stay as they were
    private enum CodingKeys: String, CodingKey {
        case departureTime, departureTimeString, arrivalTime, arrivalTimeString, trains, delay, isCancelled
        case isMuchLonger, isMuchShorter, overtakenBy, viaStationId, alternative, isFallback
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        departureTime = try container.decode(Date.self, forKey: .departureTime)
        departureTimeString = try container.decode(String.self, forKey: .departureTimeString)
        arrivalTime = try container.decode(Date.self, forKey: .arrivalTime)
        arrivalTimeString = try container.decode(String.self, forKey: .arrivalTimeString)
        trains = try container.decode([Train].self, forKey: .trains)
        delay = try container.decode(Int.self, forKey: .delay)
        isCancelled = try container.decode(Bool.self, forKey: .isCancelled)
        isMuchLonger = try container.decode(Bool.self, forKey: .isMuchLonger)
        isMuchShorter = try container.decode(Bool.self, forKey: .isMuchShorter)
        overtakenBy = try container.decodeIfPresent(OvertakingRoute.self, forKey: .overtakenBy)
        viaStationId = try container.decodeIfPresent(String.self, forKey: .viaStationId)
        alternative = try container.decodeIfPresent(AlternativeStations.self, forKey: .alternative)
        isFallback = try container.decodeIfPresent(Bool.self, forKey: .isFallback)
        id = Self.id(departureTime: departureTime, trains: trains)
    }

    private static func id(departureTime: Date, trains: [Train]) -> String {
        // Worked out as a route is decoded, so a time no `Int64` holds must not trap: a stored route with one would
        // crash on every launch
        let instant = (departureTime.timeIntervalSince1970 * 1000).rounded()
        let milliseconds = Int64(exactly: instant) ?? (instant < 0 ? .min : .max)
        return "\(milliseconds)-\(trains.map { String($0.trainNumber) }.joined(separator: ","))"
    }

    public var isExchange: Bool { trains.count > 1 }
    /// RN keeps this as a formatted string (`formatRouteDuration`); format it in the view
    public var duration: TimeInterval { arrivalTime.timeIntervalSince(departureTime) }
    public var trainNumbers: [Int] { trains.map(\.trainNumber) }
}
