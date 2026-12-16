import Foundation

extension APIError {
    /// The request never reached the server (offline, DNS, timeout), rather than the server answering with an error
    /// (`isConnectionError` in `fares-api.ts`).
    public var isConnectionError: Bool {
        if case .transport = self { return true }
        return false
    }
}

/// The server's `/fares` (`fares-api.ts`).
public struct FaresAPI: Sendable {
    public var client: APIClient

    public init(client: APIClient) {
        self.client = client
        // RN's axios timeout for fares
        self.client.timeout = 15
    }

    /// The fare for a station pair, or nil when the server has none for it.
    public func getRouteFare(originId: String, destinationId: String) async throws(APIError) -> RouteFare? {
        let request = try client.makeRequest(
            method: "GET", path: "fares",
            query: [URLQueryItem(name: "from", value: originId), URLQueryItem(name: "to", value: destinationId)]
        )
        do throws(APIError) {
            return try await client.send(request, as: RouteFare.self)
        } catch {
            if case .httpStatus(404, _) = error { return nil }
            throw error
        }
    }

    public func getProfiles() async throws(APIError) -> [FareProfile] {
        let request = try client.makeRequest(method: "GET", path: "fares/profiles")
        return try await client.send(request, as: FareProfilesResult.self).profiles
    }
}
