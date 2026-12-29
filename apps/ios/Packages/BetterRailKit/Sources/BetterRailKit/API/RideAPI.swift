import Foundation

/// The `POST /ride` body, exactly as the iOS Live Activity sends it (`ActivityNotificationsAPI.swift`).
public struct RideStartRequest: Encodable, Sendable, Hashable {
    /// The Live Activity's push token, hex
    public var token: String
    /// The route's departure, the API's Israel wall-clock string ("2026-12-13T07:45:00")
    public var departureDate: String
    public var originId: Int
    public var destinationId: Int
    public var trains: [Int]
    public var locale: String
    public let provider = "ios"
    /// Omitted from the JSON when nil
    public var viaStationId: Int?
    /// Asks the server for per-station forecasts (`station-delay.ts`)
    public let stationForecasts = true

    public init(
        token: String, departureDate: String, originId: Int, destinationId: Int, trains: [Int], locale: String,
        viaStationId: Int? = nil
    ) {
        self.token = token
        self.departureDate = departureDate
        self.originId = originId
        self.destinationId = destinationId
        self.trains = trains
        self.locale = locale
        self.viaStationId = viaStationId
    }
}

/// `POST /ride/push-start`: the ride's trains and the device's push-to-start token
public struct PushStartRequest: Encodable, Sendable, Hashable {
    public var token: String
    public var departureDate: String
    public var originId: Int
    public var destinationId: Int
    public var trains: [Int]
    public var locale: String
    public var viaStationId: Int?
    public let stationForecasts = true
    /// Names the activity the push starts
    public var scheduleId: String

    public init(
        token: String, departureDate: String, originId: Int, destinationId: Int, trains: [Int], locale: String,
        viaStationId: Int?, scheduleId: String
    ) {
        self.token = token
        self.departureDate = departureDate
        self.originId = originId
        self.destinationId = destinationId
        self.trains = trains
        self.locale = locale
        self.viaStationId = viaStationId
        self.scheduleId = scheduleId
    }
}

/// Why the server didn't return a ride ID.
public enum RideStartFailure: Error, Sendable, Hashable {
    /// No answer: the device is offline, the request timed out, or the app was suspended mid-request.
    case noResponse(URLError.Code?)
    /// The server answered without a ride ID; `reason` says why when it can, e.g. "ride_in_past".
    case rejected(status: Int, reason: String?)
}

/// The live ride endpoints (`ActivityNotificationsAPI.swift`, `ride-api.ts`).
public struct RideAPI: Sendable {
    public static let ridePath = "ride"
    public static let updateTokenPath = "ride/updateToken"
    public static let pushStartPath = "ride/push-start"
    /// Longer than the server may look the route up (its `RIDE_START_BUDGET`), leaving room within the Live Activity's
    /// 30 s start wait for the push token to arrive first
    public static let startTimeout: TimeInterval = 20

    public var client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    /// Starts tracking the ride and returns the server's ride ID.
    public func startRide(_ ride: RideStartRequest) async throws(RideStartFailure) -> String {
        var request: URLRequest
        do {
            request = try client.makeRequest(method: "POST", path: Self.ridePath, body: ride)
        } catch {
            throw .noResponse(nil)
        }
        request.timeoutInterval = Self.startTimeout

        // Any status: a rejection's body still carries the reason
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await client.transport.data(for: request)
        } catch {
            throw .noResponse((error as? URLError)?.code)
        }

        let result = try? JSONDecoder().decode(StartResult.self, from: data)
        if result?.success == true, let rideId = result?.rideId { return rideId }
        throw .rejected(status: (response as? HTTPURLResponse)?.statusCode ?? 0, reason: result?.reason)
    }

    /// Asks the server to start the ride's Live Activity with push-to-start, `ride.token` being the device's
    /// push-to-start token. For Siri, where iOS won't let the app start one from the background.
    public func pushStartRide(_ ride: PushStartRequest, timeout: TimeInterval) async throws(RideStartFailure) {
        var request: URLRequest
        do {
            request = try client.makeRequest(method: "POST", path: Self.pushStartPath, body: ride)
        } catch {
            throw .noResponse(nil)
        }
        request.timeoutInterval = timeout

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await client.transport.data(for: request)
        } catch {
            throw .noResponse((error as? URLError)?.code)
        }
        let result = try? JSONDecoder().decode(PushStartResult.self, from: data)
        guard result?.success != true else { return }
        throw .rejected(status: (response as? HTTPURLResponse)?.statusCode ?? 0, reason: result?.result)
    }

    private struct PushStartResult: Decodable {
        var success: Bool
        var result: String?
    }

    /// Stops the server's updates for the ride. Returns the server's `success`.
    @discardableResult
    public func endRide(rideId: String) async throws(APIError) -> Bool {
        let request = try client.makeRequest(method: "DELETE", path: Self.ridePath, body: ["rideId": rideId])
        return try await client.send(request, as: SuccessResult.self).success
    }

    /// Hands the server the Live Activity's rotated push token. Returns the server's `success`.
    @discardableResult
    public func updateRideToken(rideId: String, token: String) async throws(APIError) -> Bool {
        let request = try client.makeRequest(
            method: "PATCH", path: Self.updateTokenPath, body: ["rideId": rideId, "token": token]
        )
        return try await client.send(request, as: SuccessResult.self).success
    }

    private struct StartResult: Decodable {
        let success: Bool
        /// Missing when the server didn't start the ride
        let rideId: String?
        let reason: String?
    }

    private struct SuccessResult: Decodable {
        let success: Bool
    }
}
