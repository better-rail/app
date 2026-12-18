import Foundation

/// The server's `/stations/:id/buses`.
public struct BusesAPI: Sendable {
    public var client: APIClient

    public init(client: APIClient) {
        self.client = client
        self.client.timeout = 15
    }

    /// The buses leaving the station's stops in the 30 minutes from `time` (from now, once it has passed), with names
    /// in `language`. No buses is an empty answer, not an error.
    public func getBuses(stationId: Int, time: Date, language: AppLanguage) async throws(APIError) -> StationBuses {
        let millis = Int64((time.timeIntervalSince1970 * 1000).rounded())
        let request = try client.makeRequest(
            method: "GET", path: "stations/\(stationId)/buses",
            query: [URLQueryItem(name: "time", value: String(millis)), URLQueryItem(name: "locale", value: language.rawValue)]
        )
        return try await client.send(request, as: StationBuses.self)
    }
}
