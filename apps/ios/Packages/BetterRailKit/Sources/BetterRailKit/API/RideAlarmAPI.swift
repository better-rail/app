import Foundation

/// `PUT /ride/alarm` body, as `ride-api.ts` `setRideAlarm` sends it
public struct SetRideAlarmRequest: Encodable, Sendable, Hashable {
    public var rideId: String
    /// The app's own APNs token, not the Live Activity's
    public var token: String
    public var alarmId: String
    public var leadMinutes: Int
    /// The trains to ring before getting off, by their index in the route
    public var stops: [Int]
    public var locale: String

    public init(rideId: String, token: String, alarmId: String, leadMinutes: Int, stops: [Int], locale: String) {
        self.rideId = rideId
        self.token = token
        self.alarmId = alarmId
        self.leadMinutes = leadMinutes
        self.stops = stops
        self.locale = locale
    }
}

/// The server's arrival alarm, which it moves as the delay changes.
public protocol RideAlarmServer: Sendable {
    /// When each stop should ring, or nil when the server didn't take the alarm
    func setRideAlarm(_ request: SetRideAlarmRequest) async -> [ArrivalAlarm.Stop]?
    func removeRideAlarm(rideId: String) async -> Bool
}

/// The ride alarm endpoints of `ride-api.ts`. Like RN, failures come back as nil / false.
public struct RideAlarmAPI: RideAlarmServer {
    public static let path = "ride/alarm"

    public var client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func setRideAlarm(_ request: SetRideAlarmRequest) async -> [ArrivalAlarm.Stop]? {
        guard let urlRequest = try? client.makeRequest(method: "PUT", path: Self.path, body: request),
            let response = try? await client.send(urlRequest, as: SetResponse.self),
            response.success == true, let stops = response.stops
        else { return nil }
        return stops.map { ArrivalAlarm.Stop(train: $0.train, fireDate: Date(timeIntervalSince1970: $0.fireDate / 1000)) }
    }

    public func removeRideAlarm(rideId: String) async -> Bool {
        guard let request = try? client.makeRequest(method: "DELETE", path: Self.path, body: RemoveRequest(rideId: rideId)),
            let response = try? await client.send(request, as: RemoveResponse.self)
        else { return false }
        return response.success == true
    }

    private struct RemoveRequest: Encodable {
        let rideId: String
    }

    private struct SetResponse: Decodable {
        struct Stop: Decodable {
            let train: Int
            /// Milliseconds
            let fireDate: Double
        }

        let success: Bool?
        let stops: [Stop]?
    }

    private struct RemoveResponse: Decodable {
        let success: Bool?
    }
}
