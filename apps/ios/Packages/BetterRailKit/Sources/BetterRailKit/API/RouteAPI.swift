import Foundation

/// The timetable search body, exactly as `route-api.ts` sends it.
public struct SearchTrainsRequest: Encodable, Sendable, Hashable {
    public var methodName = "searchTrainLuzForDateTime"
    public var fromStation: Int
    public var toStation: Int
    /// yyyy-MM-dd
    public var date: String
    /// HH:mm
    public var hour: String
    public var systemType = "1"
    public var scheduleType = "ByDeparture"
    public var languageId = "Hebrew"
    /// Omitted from the JSON when nil
    public var viaStation: Int?

    public init(fromStation: Int, toStation: Int, date: String, hour: String, viaStation: Int? = nil) {
        self.fromStation = fromStation
        self.toStation = toStation
        self.date = date
        self.hour = hour
        self.viaStation = viaStation
    }

    /// RN passes string ids and the server wants numbers.
    public init(originId: String, destinationId: String, date: String, hour: String, viaStation: String? = nil)
        throws(APIError)
    {
        guard let from = Int(originId), let to = Int(destinationId) else {
            throw .invalidRequest("Missing origin / destination data")
        }
        var via: Int?
        if let viaStation, !viaStation.isEmpty {
            guard let id = Int(viaStation) else { throw .invalidRequest("Invalid via station \(viaStation)") }
            via = id
        }
        self.init(fromStation: from, toStation: to, date: date, hour: hour, viaStation: via)
    }
}

/// A service day's routes between two stations (`route-api.ts`, `RouteApi.kt`).
public struct RouteAPI: Sendable {
    public static let searchPath = "rail-api/rjpa/api/v1/timetable/searchTrainForMobile"

    public var client: APIClient
    public var stations: Stations

    public init(client: APIClient, stations: Stations) {
        self.client = client
        self.stations = stations
    }

    public func getRoutes(
        originId: String, destinationId: String, date: String, hour: String, viaStation: String? = nil
    ) async throws(APIError) -> [RouteItem] {
        let body = try SearchTrainsRequest(
            originId: originId, destinationId: destinationId, date: date, hour: hour, viaStation: viaStation
        )
        guard let requestDay = IsraelTime.day(fromAPI: date) else { throw .invalidRequest("Invalid date \(date)") }
        let request = try client.makeRequest(method: "POST", path: Self.searchPath, body: body)
        let response = try await client.send(request, as: RailAPI.SearchResponse.self)
        guard let travels = response.result?.travels else { throw .missingResult }
        return RouteNormalization.routes(from: travels, requestDay: requestDay, stations: stations)
    }
}
