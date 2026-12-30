import Foundation

// The server's `/stations/:id/buses` (apps/api `requests/station-buses.ts`): the buses leaving a train station's stops
// in the hour from a time, from the Ministry of Transport's live data (SIRI) and stops (GTFS). RN has no such screen.

/// A bus stop by the station.
public struct BusStop: Sendable, Codable, Hashable, Identifiable {
    /// The stop's public code, as printed on its sign
    public var code: String
    public var name: String
    /// As on its sign, which a search finds in every language; nil from a server that doesn't send it
    public var hebrewName: String?
    /// Metres from the train station in a straight line; nil when the stop has no coordinates
    public var distance: Int?
    public var lat: Double
    public var lon: Double
    /// Light rail calls here
    public var lightRail: Bool

    public var id: String { code }

    public init(
        code: String, name: String, hebrewName: String? = nil, distance: Int? = nil, lat: Double = 0, lon: Double = 0,
        lightRail: Bool = false
    ) {
        self.code = code
        self.name = name
        self.hebrewName = hebrewName
        self.distance = distance
        self.lat = lat
        self.lon = lon
        self.lightRail = lightRail
    }

    private enum CodingKeys: String, CodingKey { case code, name, hebrewName, distance, lat, lon, lightRail }

    // A server from before the light rail doesn't send it
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decode(String.self, forKey: .code)
        name = try container.decode(String.self, forKey: .name)
        hebrewName = try container.decodeIfPresent(String.self, forKey: .hebrewName)
        distance = try container.decodeIfPresent(Int.self, forKey: .distance)
        lat = try container.decode(Double.self, forKey: .lat)
        lon = try container.decode(Double.self, forKey: .lon)
        lightRail = try container.decodeIfPresent(Bool.self, forKey: .lightRail) ?? false
    }

    /// The server sends 0, 0 for a stop it couldn't place
    public var hasLocation: Bool { lat != 0 || lon != 0 }

    /// Whole minutes on foot from the station, at `BusWalk.metresPerMinute`; nil when the server has no distance
    public var walkMinutes: Int? { distance.map(BusWalk.minutes) }
}

public enum BusWalk {
    /// An unhurried walk with a bag, through a station's exits; the distances are in a straight line
    public static let metresPerMinute = 80.0

    /// At least a minute, rounded up
    public static func minutes(distance: Int) -> Int {
        max(1, Int((Double(distance) / metresPerMinute).rounded(.up)))
    }
}

public struct BusDeparture: Sendable, Codable, Hashable {
    /// The same for every departure of a line in one direction
    public var lineId: String
    /// The Ministry of Transport's id of this route (GTFS `route_id`): one direction and variant of the line
    public var routeId: String?
    /// The line number as riders know it ("60א")
    public var line: String
    public var `operator`: String?
    /// The operator's brand colour, "#RRGGBB", for the line's badge
    public var color: String?
    /// Where the bus ends; empty when unknown
    public var destination: String
    /// The last stop's place; nil when unknown
    public var destinationLat: Double?
    public var destinationLon: Double?
    public var stopCode: String
    /// The expected departure, epoch milliseconds
    public var time: Double
    /// By the timetable; nil when unknown
    public var scheduledTime: Double?
    /// The bus is on the road, so `time` follows its position
    public var live: Bool

    public init(
        lineId: String, routeId: String? = nil, line: String, operator: String? = nil, color: String? = nil,
        destination: String = "", destinationLat: Double? = nil, destinationLon: Double? = nil, stopCode: String,
        time: Double, scheduledTime: Double? = nil, live: Bool = false
    ) {
        self.destinationLat = destinationLat
        self.destinationLon = destinationLon
        self.lineId = lineId
        self.routeId = routeId
        self.line = line
        self.operator = `operator`
        self.color = color
        self.destination = destination
        self.stopCode = stopCode
        self.time = time
        self.scheduledTime = scheduledTime
        self.live = live
    }

    public var date: Date { Date(timeIntervalSince1970: time / 1000) }
}

public struct StationBuses: Sendable, Codable, Hashable {
    public var stationId: Int
    /// The start of the window the departures cover, epoch milliseconds
    public var time: Double
    /// The stops with a departure, nearest first
    public var stops: [BusStop]
    /// By time
    public var departures: [BusDeparture]

    public init(stationId: Int, time: Double, stops: [BusStop] = [], departures: [BusDeparture] = []) {
        self.stationId = stationId
        self.time = time
        self.stops = stops
        self.departures = departures
    }
}

/// A line the rider starred at one of a station's stops, which route details' buses section shows: enough to find it among
/// the departures, and to name it in the meantime.
public struct FavoriteBusLine: Sendable, Codable, Hashable, Identifiable {
    /// `BusDeparture.lineId`
    public var id: String
    public var line: String
    /// Where it goes and its operator's colour when starred, for its row when it doesn't leave in the hour
    public var destination: String
    public var color: String?
    /// The stop it was starred at (`BusStop.code`): the same line calls at several of the station's. Nil for a line starred
    /// before the stop was kept, which `BusLines` follows at the nearest stop it leaves from
    public var stopCode: String?
    /// The stop's name when starred, for its row when the line is starred at several
    public var stopName: String?

    /// The `BoardRow.id` of the line's row at its stop
    public var rowId: String { BoardRow.id(line: id, stop: stopCode ?? "") }

    public init(
        id: String, line: String, destination: String = "", color: String? = nil, stopCode: String? = nil,
        stopName: String? = nil
    ) {
        self.id = id
        self.line = line
        self.destination = destination
        self.color = color
        self.stopCode = stopCode
        self.stopName = stopName
    }

    private enum CodingKeys: String, CodingKey { case id, line, destination, color, stopCode, stopName }

    // Lines starred before the name, colour and stop were kept have none
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        line = try container.decode(String.self, forKey: .line)
        destination = try container.decodeIfPresent(String.self, forKey: .destination) ?? ""
        color = try container.decodeIfPresent(String.self, forKey: .color)
        stopCode = try container.decodeIfPresent(String.self, forKey: .stopCode)
        stopName = try container.decodeIfPresent(String.self, forKey: .stopName)
    }
}

/// `["stationBuses", stationId, time, language]`. `time` is the train's arrival, which every refresh asks again: the
/// server answers from now once it has passed.
public struct StationBusesKey: QueryKey {
    public typealias Value = StationBuses
    public static let queryName = "stationBuses"

    public var stationId: Int
    public var time: Date
    public var language: AppLanguage

    public init(stationId: Int, time: Date, language: AppLanguage) {
        self.stationId = stationId
        self.time = time
        self.language = language
    }
}

extension QueryOptions {
    /// Buses move by the minute: asked again every minute while shown, as the server keeps an answer for 30 seconds
    public static let stationBuses = QueryOptions(staleTime: 30, refetchInterval: 60, retry: .count(1))
}
