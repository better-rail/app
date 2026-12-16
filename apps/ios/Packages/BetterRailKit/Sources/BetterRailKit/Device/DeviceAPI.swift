import Foundation

/// The device's whole state; every sync replaces what the server held (`DeviceSyncState` in `device-api.ts`, the
/// server's `DeviceStateSchema`).
public struct DeviceSyncState: Sendable, Hashable {
    public struct Tokens: Sendable, Hashable {
        public var apns: String?
        /// iOS 17.2+: the token the server starts the ride's Live Activity with. Without one, it reminds instead.
        public var pushToStart: String?

        public init(apns: String?, pushToStart: String?) {
            self.apns = apns
            self.pushToStart = pushToStart
        }
    }

    public var platform = "ios"
    public var locale: AppLanguage
    public var appVersion: String
    public var tokens: Tokens
    public var supportsPushToStart: Bool
    /// Live rides count down with per-station forecasts (station-delay.ts)
    public var stationForecasts = true
    public var recurringRides: [RecurringRide]

    /// RN's iOS `buildState`
    public init(
        locale: AppLanguage, appVersion: String, apnsToken: String, pushToStartToken: String?,
        recurringRides: [RecurringRide]
    ) {
        let pushToStart = pushToStartToken?.isEmpty == false ? pushToStartToken : nil
        self.locale = locale
        self.appVersion = appVersion
        tokens = Tokens(apns: apnsToken, pushToStart: pushToStart)
        supportsPushToStart = pushToStart != nil
        self.recurringRides = recurringRides
    }

    /// The JSON RN's `JSON.stringify` makes of the state, byte for byte, so the last-sync hash compares across the
    /// upgrade.
    public func json() -> Data {
        let tokens = OrderedJSON.object([
            ("apns", tokens.apns.map(OrderedJSON.string)), ("pushToStart", tokens.pushToStart.map(OrderedJSON.string)),
        ])
        let json = OrderedJSON.object([
            ("platform", .string(platform)),
            ("locale", .string(locale.rawValue)),
            ("appVersion", .string(appVersion)),
            ("tokens", tokens),
            ("supportsPushToStart", .bool(supportsPushToStart)),
            ("stationForecasts", .bool(stationForecasts)),
            ("recurringRides", .array(recurringRides.map(\.orderedJSON))),
        ])
        return Data(json.text.utf8)
    }
}

/// A failed `/device` call, carrying the HTTP status at most: never the request, whose headers hold the credentials.
public struct DeviceAPIError: Error, Sendable, CustomStringConvertible {
    public var message: String
    /// The HTTP status, when the server answered
    public var status: Int?

    public var description: String { message }
}

/// Syncs the device's state to its object on the server (`device-api.ts`). The device id and secret travel only in
/// headers (`X-Device-Id`, `Authorization: Bearer`), never in the URL.
public struct DeviceAPI: Sendable {
    public var client: APIClient
    public var identities: DeviceIdentityStore

    public init(client: APIClient, identities: DeviceIdentityStore) {
        self.client = client
        self.identities = identities
    }

    /// Replaces the server's copy of the device's state; the first sync registers the device. `body` is the state's
    /// JSON (`DeviceSyncState.json()`).
    public func syncDevice(body: Data) async throws {
        let identity = try await identities.identity()
        var request = try makeRequest(method: "PUT", identity: identity)
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do throws(APIError) {
            _ = try await client.send(request)
        } catch {
            throw Self.sanitize("sync", error)
        }
    }

    /// "Delete my data": wipes the device's state on the server, then forgets the identity so a later sync starts a
    /// new one. A 404 means the server holds nothing under this identity, which is what was asked for.
    public func deleteDevice() async throws {
        // Never synced: the server has nothing for this device
        guard let identity = try await identities.peek() else { return }
        let request = try makeRequest(method: "DELETE", identity: identity)
        do throws(APIError) {
            _ = try await client.send(request)
        } catch {
            if case .httpStatus(404, _) = error {} else { throw Self.sanitize("delete", error) }
        }
        try await identities.clear()
    }

    private func makeRequest(method: String, identity: DeviceIdentity) throws -> URLRequest {
        var request: URLRequest
        do {
            request = try client.makeRequest(method: method, path: "device")
        } catch {
            throw DeviceAPIError(message: "Couldn't build the device request", status: nil)
        }
        // Axios's default, as RN sends it
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(identity.deviceId, forHTTPHeaderField: "X-Device-Id")
        request.setValue("Bearer \(identity.secret)", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func sanitize(_ action: String, _ error: APIError) -> DeviceAPIError {
        switch error {
        case .httpStatus(let status, _):
            DeviceAPIError(message: "Couldn't \(action) the device: HTTP \(status)", status: status)
        case .transport, .cancelled:
            DeviceAPIError(message: "Couldn't \(action) the device: network error", status: nil)
        case .invalidRequest, .decoding, .missingResult:
            DeviceAPIError(message: "Couldn't \(action) the device: unexpected error", status: nil)
        }
    }
}
