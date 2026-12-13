import Foundation

/// The server's Service Status endpoints (`service-status-api.ts`, `station-info-api.ts`): the network's health per
/// line, a station's page from Israel Railways and its next trains.
public struct ServiceStatusAPI: Sendable {
    public var client: APIClient

    public init(client: APIClient) {
        self.client = client
        // RN's axios timeout for these
        self.client.timeout = 20
    }

    /// `GET /service-status`
    public func getServiceStatus() async throws(APIError) -> ServiceStatusSnapshot {
        let request = try client.makeRequest(method: "GET", path: "service-status")
        let snapshot = try await client.send(request, as: ServiceStatusSnapshot.self)
        guard snapshot.schemaVersion == 1 else { throw .decoding("Unexpected service status payload") }
        return snapshot
    }

    /// `GET /stations/:id/info`: the station's page in the language; nil when there's none to show (the server has
    /// no source for it, or doesn't know the station).
    public func getStationInfo(stationId: String, locale: AppLanguage) async throws(APIError) -> StationInfo? {
        let request = try client.makeRequest(
            method: "GET", path: "stations/\(stationId)/info", query: [URLQueryItem(name: "locale", value: locale.rawValue)])
        do throws(APIError) {
            let info = try await client.send(request, as: StationInfo.self)
            guard info.schemaVersion == 1 else { throw APIError.decoding("Unexpected station info payload") }
            return info
        } catch {
            if case .httpStatus(let status, _) = error, status == 404 || status == 503 { return nil }
            throw error
        }
    }

    /// `GET /stations/:id/departures`: the next trains calling there, per line and direction; nil when the server
    /// has no timetable to answer from.
    public func getDepartures(stationId: String) async throws(APIError) -> StationDepartures? {
        let request = try client.makeRequest(method: "GET", path: "stations/\(stationId)/departures")
        do throws(APIError) {
            let departures = try await client.send(request, as: StationDepartures.self)
            guard departures.schemaVersion == 1 else { throw APIError.decoding("Unexpected station departures payload") }
            return departures
        } catch {
            if case .httpStatus(let status, _) = error, status == 404 || status == 503 { return nil }
            throw error
        }
    }
}

// MARK: Queries

/// `["serviceStatus"]`
public struct ServiceStatusKey: QueryKey {
    public typealias Value = ServiceStatusSnapshot
    public static let queryName = "serviceStatus"

    public init() {}
}

/// `["stationInfo", stationId, locale]`; nil when the server has no page for the station
public struct StationInfoKey: QueryKey {
    public typealias Value = StationInfo?
    public static let queryName = "stationInfo"

    public var stationId: String
    public var locale: AppLanguage

    public init(stationId: String, locale: AppLanguage) {
        self.stationId = stationId
        self.locale = locale
    }
}

/// `["stationDepartures", stationId]`; nil when the server has no timetable to answer from
public struct StationDeparturesKey: QueryKey {
    public typealias Value = StationDepartures?
    public static let queryName = "stationDepartures"

    public var stationId: String

    public init(stationId: String) {
        self.stationId = stationId
    }
}

extension QueryOptions {
    /// `use-service-status.ts`: every half minute while a status screen is open; `background` (the planner's banner
    /// and icon, which only glance at it) every five minutes.
    public static func serviceStatus(background: Bool = false) -> QueryOptions {
        QueryOptions(
            staleTime: background ? 60 : 10, refetchInterval: background ? 5 * 60 : 30, refetchOnFocus: true,
            retry: .count(1))
    }

    /// `use-station-info.ts` `useStationDepartures`: every half minute while the station's card is up
    public static let stationDepartures = QueryOptions(staleTime: 10, refetchInterval: 30, retry: .count(1))
}
