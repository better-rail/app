import Foundation

/// The timetable response as the rail API sends it (`rail-api.types.ts`). Decoding is lenient where the API is: a missing
/// list or flag shouldn't fail the whole day. `RouteNormalization` turns it into `RouteItem`s.
public enum RailAPI {
    public struct SearchResponse: Decodable, Sendable {
        public var result: SearchResult?
    }

    public struct SearchResult: Decodable, Sendable {
        /// The travels that decoded; a malformed one is dropped instead of failing the day
        public var travels: [Travel]?
        /// An open station's trains for hours the asked stations have none (the night line, apps/api
        /// `alternative-stations.ts`); absent when there are none. Unreadable, it's left out rather than failing the day.
        public var alternative: AlternativeTravels?
        /// "gtfs" when the Ministry of Transport's timetable stands in for a failing rail API; absent otherwise
        public var source: String?

        public init(travels: [Travel]?, alternative: AlternativeTravels? = nil, source: String? = nil) {
            self.travels = travels
            self.alternative = alternative
            self.source = source
        }

        enum CodingKeys: String, CodingKey { case travels, alternative, source }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            travels = try RailAPI.lenientTravels(in: container, forKey: .travels)
            alternative = try? container.decodeIfPresent(AlternativeTravels.self, forKey: .alternative)
            source = try? container.decodeIfPresent(String.self, forKey: .source)
        }
    }

    /// The server already kept only the travels that fill a gap in `travels`: the app shows them as they come.
    public struct AlternativeTravels: Decodable, Sendable {
        /// The asked origin, or the open station that replaces it
        public var fromStation: Int
        /// The asked destination, or the open station that replaces it
        public var toStation: Int
        public var travels: [Travel]

        public init(fromStation: Int, toStation: Int, travels: [Travel]) {
            self.fromStation = fromStation
            self.toStation = toStation
            self.travels = travels
        }

        enum CodingKeys: String, CodingKey { case fromStation, toStation, travels }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            fromStation = try container.decode(Int.self, forKey: .fromStation)
            toStation = try container.decode(Int.self, forKey: .toStation)
            travels = try RailAPI.lenientTravels(in: container, forKey: .travels) ?? []
        }
    }

    /// The travels that decoded, nil when the key is missing or null. A non-array is still an envelope error.
    fileprivate static func lenientTravels<Key: CodingKey>(
        in container: KeyedDecodingContainer<Key>, forKey key: Key
    ) throws -> [Travel]? {
        guard container.contains(key), try !container.decodeNil(forKey: key) else { return nil }
        var list = try container.nestedUnkeyedContainer(forKey: key)
        var decoded: [Travel] = []
        while !list.isAtEnd {
            if let travel = try? list.decode(Travel.self) {
                decoded.append(travel)
            } else {
                _ = try list.decode(Skipped.self)
            }
        }
        return decoded
    }

    /// Consumes one element without reading it
    private struct Skipped: Decodable {
        init(from decoder: any Decoder) throws {}
    }

    public struct Travel: Decodable, Sendable {
        public var departureTime: String
        public var arrivalTime: String
        public var trains: [Train]?
        /// True on a change the server added to the rail API's own travels (apps/api `rail-shortcuts.ts`); absent on the
        /// rail API's, and on every travel of a server that doesn't mark them yet
        public var isAdded: Bool?
    }

    public struct Train: Decodable, Sendable {
        public var trainNumber: Int
        /// Sic: the API's spelling
        public var orignStation: Int
        public var destinationStation: Int
        public var originPlatform: Int?
        public var destPlatform: Int?
        public var arrivalTime: String
        public var departureTime: String
        public var stopStations: [StopStation]?
        public var routeStations: [RouteStation]?
        public var trainPosition: TrainPosition?
        /// Entries can be null
        public var etaDiffTimes: [EtaDiffTime?]?
        public var visaWagonData: VisaWagonData?
        // Realtime (SIRI) fields, absent when there's no live data
        public var isCancelled: Bool?
        public var actualLastStationId: Int?
        public var originPlatformChanged: Bool?
        public var destPlatformChanged: Bool?
    }

    public struct StopStation: Decodable, Sendable {
        public var stationId: Int
        public var arrivalTime: String
        public var departureTime: String
        public var platform: Int?
        public var platformChanged: Bool?
        public var cancelled: Bool?
    }
}

/// The train's live position. Since December 2026 the server fills `calcDiffMinutes` from `etaDiffTimes`.
public struct TrainPosition: Sendable, Codable, Hashable {
    /// Nil when the API sends the position without a delay; read it as 0 where a delay is needed
    public var calcDiffMinutes: Int?
    /// The last station the train reached. Absent when there's no live position.
    public var currentLastStation: Int?
    /// 0 while the train stands at currentLastStation; otherwise the station it's heading to.
    public var nextStation: Int?

    public init(calcDiffMinutes: Int?, currentLastStation: Int? = nil, nextStation: Int? = nil) {
        self.calcDiffMinutes = calcDiffMinutes
        self.currentLastStation = currentLastStation
        self.nextStation = nextStation
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        calcDiffMinutes = try container.decodeLenientInt(forKey: .calcDiffMinutes)
        currentLastStation = try container.decodeLenientInt(forKey: .currentLastStation)
        nextStation = try container.decodeLenientInt(forKey: .nextStation)
    }
}

/// The live delay forecast (minutes) at one station ahead of the train. The rail API lists only some stations.
public struct EtaDiffTime: Sendable, Codable, Hashable {
    public var stationId: Int
    public var difMin: Double?

    public init(stationId: Int, difMin: Double?) {
        self.stationId = stationId
        self.difMin = difMin
    }
}

/// A station on the train's whole run; the API sends a bare "HH:mm" time here.
public struct RouteStation: Sendable, Codable, Hashable {
    public var stationId: Int
    public var arrivalTime: String
    public var platform: Int
    public var platformChanged: Bool
    public var cancelled: Bool

    public init(stationId: Int, arrivalTime: String, platform: Int, platformChanged: Bool = false, cancelled: Bool = false) {
        self.stationId = stationId
        self.arrivalTime = arrivalTime
        self.platform = platform
        self.platformChanged = platformChanged
        self.cancelled = cancelled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stationId = try container.decode(Int.self, forKey: .stationId)
        arrivalTime = try container.decodeIfPresent(String.self, forKey: .arrivalTime) ?? ""
        platform = try container.decodeLenientInt(forKey: .platform) ?? 0
        platformChanged = try container.decodeIfPresent(Bool.self, forKey: .platformChanged) ?? false
        cancelled = try container.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
    }
}

/// The train's cars (Israel Rail's `visaWagonData`), for the train's picture and info. Coded with the API's keys.
public struct VisaWagonData: Sendable, Codable, Hashable {
    public var totalCars: Int?
    /// The classes of the vehicles at the front and the back: a locomotive, which isn't in `wagons`, or one of its cars
    public var trainType: String?
    public var lastCarType: String?
    public var seats: Int?
    public var updateDate: String?
    public var updateTime: String?
    public var wagons: [Wagon]

    public init(
        totalCars: Int? = nil, trainType: String? = nil, lastCarType: String? = nil, seats: Int? = nil,
        updateDate: String? = nil, updateTime: String? = nil, wagons: [Wagon] = []
    ) {
        self.totalCars = totalCars
        self.trainType = trainType
        self.lastCarType = lastCarType
        self.seats = seats
        self.updateDate = updateDate
        self.updateTime = updateTime
        self.wagons = wagons
    }

    /// The locomotive's class, e.g. "KT20"; it's at either end of the train
    public var locomotive: String? { [trainType, lastCarType].compactMap { $0 }.first { $0.hasPrefix("KT") } }

    enum CodingKeys: String, CodingKey {
        case totalCars = "totkr"
        case trainType = "kvsgkR_MOVIL"
        case lastCarType = "kvsgkR_LAST"
        case seats = "seatplaces"
        case updateDate, updateTime, wagons
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        totalCars = try container.decodeLenientInt(forKey: .totalCars)
        trainType = try container.decodeIfPresent(String.self, forKey: .trainType)
        lastCarType = try container.decodeIfPresent(String.self, forKey: .lastCarType)
        seats = try container.decodeLenientInt(forKey: .seats)
        updateDate = try container.decodeIfPresent(String.self, forKey: .updateDate)
        updateTime = try container.decodeIfPresent(String.self, forKey: .updateTime)
        wagons = try container.decodeIfPresent([Wagon].self, forKey: .wagons) ?? []
    }
}

public struct Wagon: Sendable, Codable, Hashable {
    public var id: Int
    /// The car's place in the train; 1 is the front
    public var position: Int
    /// The train's model, e.g. "DD", "EMU", "SIM"
    public var type: String?
    public var typeDisplay: String?
    public var model: String?
    public var handicapped: Bool
    public var bicycle: Bool
    /// Has a driver's cab
    public var driving: Bool

    public init(
        id: Int, position: Int, type: String? = nil, typeDisplay: String? = nil, model: String? = nil,
        handicapped: Bool = false, bicycle: Bool = false, driving: Bool = false
    ) {
        self.id = id
        self.position = position
        self.type = type
        self.typeDisplay = typeDisplay
        self.model = model
        self.handicapped = handicapped
        self.bicycle = bicycle
        self.driving = driving
    }

    enum CodingKeys: String, CodingKey {
        case id = "krsid"
        case position = "shurA2"
        case type = "krsG3"
        case typeDisplay = "wagoN_TEUR_DISPLAY"
        case model = "kvsgkr"
        case handicapped, bicycle, driving
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeLenientInt(forKey: .id) ?? 0
        position = try container.decodeLenientInt(forKey: .position) ?? 0
        type = try container.decodeIfPresent(String.self, forKey: .type)
        typeDisplay = try container.decodeIfPresent(String.self, forKey: .typeDisplay)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        handicapped = try container.decodeIfPresent(Bool.self, forKey: .handicapped) ?? false
        bicycle = try container.decodeIfPresent(Bool.self, forKey: .bicycle) ?? false
        driving = try container.decodeIfPresent(Bool.self, forKey: .driving) ?? false
    }
}

extension KeyedDecodingContainer {
    /// An integer the API may send as a float (JSON numbers carry no type); rounded like the server does.
    func decodeLenientInt(forKey key: Key) throws -> Int? {
        if let int = try? decodeIfPresent(Int.self, forKey: key) { return int }
        return try decodeIfPresent(Double.self, forKey: key).map { Int($0.rounded()) }
    }
}
