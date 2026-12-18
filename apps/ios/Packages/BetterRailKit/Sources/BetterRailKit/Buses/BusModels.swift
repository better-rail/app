import Foundation

// The server's `/stations/:id/buses` (apps/api `requests/station-buses.ts`): the buses leaving a train station's stops
// in the 30 minutes from a time, from Israel Railways' onward-transport ("תחבורת המשך") data. RN has no such screen.

/// A bus stop by the station.
public struct BusStop: Sendable, Codable, Hashable, Identifiable {
    /// The stop's public code, as printed on its sign
    public var code: String
    public var name: String
    /// Metres from the train station in a straight line; nil when the stop has no coordinates
    public var distance: Int?
    public var lat: Double
    public var lon: Double

    public var id: String { code }

    public init(code: String, name: String, distance: Int? = nil, lat: Double = 0, lon: Double = 0) {
        self.code = code
        self.name = name
        self.distance = distance
        self.lat = lat
        self.lon = lon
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

    public var windowStart: Date { Date(timeIntervalSince1970: time / 1000) }
}

/// A line the rider opened lately at a station, shown with route details' buses row: enough to find it among the
/// departures, and to name it in the meantime.
public struct RecentBusLine: Sendable, Codable, Hashable, Identifiable {
    /// `BusDeparture.lineId`
    public var id: String
    public var line: String

    public init(id: String, line: String) {
        self.id = id
        self.line = line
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
