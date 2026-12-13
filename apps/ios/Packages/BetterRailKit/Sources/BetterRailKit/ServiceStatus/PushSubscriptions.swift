import Foundation

/// A station to get pushed about when it's disrupted (`StationAlert` in `models/settings/settings.ts`): on every line
/// calling there (nil) or only some, and always (nil) or only on some of the timetable's days.
public struct StationAlert: Codable, Sendable, Hashable {
    public var stationId: String
    public var lineIds: [String]?
    public var dayTypes: [DayType]?

    public init(stationId: String, lineIds: [String]? = nil, dayTypes: [DayType]? = nil) {
        self.stationId = stationId
        self.lineIds = lineIds
        self.dayTypes = dayTypes
    }

    /// The server's schema wants `lineIds` present, null for every line
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(stationId, forKey: .stationId)
        try container.encode(lineIds, forKey: .lineIds)
        try container.encode(dayTypes, forKey: .dayTypes)
    }
}

/// A train the rider usually takes, to be told about when it runs late enough that they could still catch it
/// (`DelayGuard` in `delay-guards.types.ts`).
public struct DelayGuard: Codable, Sendable, Hashable, Identifiable {
    public var trainNumber: Int
    /// Where the rider boards: the delay that matters is the one there
    public var originStationId: String
    public var destinationStationId: String
    /// Scheduled departure from the origin, "HH:mm"
    public var departureTime: String
    /// Minutes late from which to notify
    public var thresholdMinutes: Int

    public init(
        trainNumber: Int, originStationId: String, destinationStationId: String, departureTime: String,
        thresholdMinutes: Int = DelayGuard.defaultMinutes
    ) {
        self.trainNumber = trainNumber
        self.originStationId = originStationId
        self.destinationStationId = destinationStationId
        self.departureTime = departureTime
        self.thresholdMinutes = thresholdMinutes
    }

    public static let defaultMinutes = 3
    /// The thresholds the rider picks from
    public static let minutesOptions = [1, 2, 3, 5, 10, 15]

    /// One guard per train and boarding station (`guardKey`)
    public static func key(trainNumber: Int, originStationId: String) -> String { "\(trainNumber)@\(originStationId)" }
    public var key: String { Self.key(trainNumber: trainNumber, originStationId: originStationId) }
    public var id: String { key }
}

/// What the Delay Notifications sheet is about: a train from a route, or a guard already kept (`DelayGuardDraft`).
public struct DelayGuardDraft: Sendable, Hashable {
    public var trainNumber: Int
    public var originStationId: String
    public var destinationStationId: String
    public var departureTime: String
    public var thresholdMinutes: Int?

    public init(
        trainNumber: Int, originStationId: String, destinationStationId: String, departureTime: String,
        thresholdMinutes: Int? = nil
    ) {
        self.trainNumber = trainNumber
        self.originStationId = originStationId
        self.destinationStationId = destinationStationId
        self.departureTime = departureTime
        self.thresholdMinutes = thresholdMinutes
    }

    public init(_ delayGuard: DelayGuard) {
        self.init(
            trainNumber: delayGuard.trainNumber, originStationId: delayGuard.originStationId,
            destinationStationId: delayGuard.destinationStationId, departureTime: delayGuard.departureTime,
            thresholdMinutes: delayGuard.thresholdMinutes)
    }
}

// MARK: The lists (settings.ts actions)

/// A set of ids without repeats, or nil for "every one" when it's empty (`someOrNull`)
func someOrNil<T: Hashable>(_ ids: [T]?) -> [T]? {
    guard let ids, !ids.isEmpty else { return nil }
    var seen = Set<T>()
    return ids.filter { seen.insert($0).inserted }
}

extension Array where Element == StationAlert {
    /// Adds the station (every line, always), or changes the lines or days of one already there, keeping its place
    /// (`setStationAlert`). `.none` leaves a choice as it is; `.some(nil)` (or an empty list) means every one.
    public mutating func setStationAlert(_ stationId: String, lineIds: [String]?? = .none, dayTypes: [DayType]?? = .none) {
        let at = firstIndex { $0.stationId == stationId }
        let current = at.map { self[$0] } ?? StationAlert(stationId: stationId)
        let alert = StationAlert(
            stationId: stationId, lineIds: someOrNil(lineIds ?? current.lineIds),
            dayTypes: someOrNil(dayTypes ?? current.dayTypes))
        if let at { self[at] = alert } else { append(alert) }
    }

    public mutating func removeStationAlert(_ stationId: String) {
        removeAll { $0.stationId == stationId }
    }

    /// The station's alert, when it's on the list (`stationAlertFor`)
    public func alert(for stationId: String) -> StationAlert? {
        first { $0.stationId == stationId }
    }
}

extension Array where Element == DelayGuard {
    /// Adds the guard, or changes the one for the same train and boarding station in place (`setDelayGuard`)
    public mutating func setDelayGuard(_ delayGuard: DelayGuard) {
        if let at = firstIndex(where: { $0.key == delayGuard.key }) { self[at] = delayGuard } else { append(delayGuard) }
    }

    public mutating func removeDelayGuard(key: String) {
        removeAll { $0.key == key }
    }

    /// The guard for a train boarded at a station, when there is one (`delayGuardFor`)
    public func delayGuard(trainNumber: Int, originStationId: String) -> DelayGuard? {
        first { $0.trainNumber == trainNumber && $0.originStationId == originStationId }
    }
}

/// Reading the lists back from storage, dropping anything malformed (`normalizeStationAlerts`,
/// `normalizeDelayGuards`).
public enum PushSubscriptionLists {
    public static func stationAlerts(fromJSON data: Data?) -> [StationAlert] {
        guard let data, let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        var alerts: [StationAlert] = []
        for item in raw {
            guard let object = item as? [String: Any], let stationId = object["stationId"] as? String,
                !alerts.contains(where: { $0.stationId == stationId })
            else { continue }
            let lineIds = (object["lineIds"] as? [Any])?.compactMap { $0 as? String }
            let dayTypes = (object["dayTypes"] as? [Any])?.compactMap { ($0 as? String).flatMap(DayType.init) }
            alerts.append(StationAlert(stationId: stationId, lineIds: someOrNil(lineIds), dayTypes: someOrNil(dayTypes)))
        }
        return alerts
    }

    public static func delayGuards(fromJSON data: Data?) -> [DelayGuard] {
        guard let data, let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        var guards: [DelayGuard] = []
        for item in raw {
            guard let object = item as? [String: Any],
                let trainNumber = object["trainNumber"] as? Int,
                let originStationId = object["originStationId"] as? String,
                let destinationStationId = object["destinationStationId"] as? String,
                let departureTime = object["departureTime"] as? String
            else { continue }
            let key = DelayGuard.key(trainNumber: trainNumber, originStationId: originStationId)
            guard !guards.contains(where: { $0.key == key }) else { continue }
            let threshold = object["thresholdMinutes"] as? Int
            guards.append(
                DelayGuard(
                    trainNumber: trainNumber, originStationId: originStationId,
                    destinationStationId: destinationStationId, departureTime: departureTime,
                    thresholdMinutes: threshold.flatMap { DelayGuard.minutesOptions.contains($0) ? $0 : nil }
                        ?? DelayGuard.defaultMinutes))
        }
        return guards
    }

    public static func json<T: Encodable>(_ list: [T]) -> Data {
        (try? APIClient.makeEncoder().encode(list)) ?? Data("[]".utf8)
    }
}

// MARK: The server's subscriptions (`push-subscription-api.ts`)

/// What every push subscription carries about this device, besides the list itself (`PushDevice`).
public struct PushDevice: Sendable, Hashable {
    /// The app's APNs token, as hex
    public var token: String
    public var provider = "ios"
    public var locale: AppLanguage

    public init(token: String, locale: AppLanguage) {
        self.token = token
        self.locale = locale
    }
}

/// A PUT / DELETE endpoint keeping the device's subscription: `station-alerts` or `delay-guards`
/// (`createPushSubscriptionApi`). A PUT replaces what the server held.
public struct PushSubscriptionAPI: Sendable {
    public enum Endpoint: String, Sendable {
        case stationAlerts = "station-alerts"
        case delayGuards = "delay-guards"
    }

    /// The server answered without `success`
    public struct NotAccepted: Error, Sendable {
        public var endpoint: Endpoint
    }

    public var client: APIClient
    public var endpoint: Endpoint

    public init(client: APIClient, endpoint: Endpoint) {
        self.client = client
        self.client.timeout = 20
        self.endpoint = endpoint
    }

    public func subscribeStationAlerts(device: PushDevice, stations: [StationAlert]) async throws {
        try await put(StationAlertSubscription(device: device, stations: stations))
    }

    public func subscribeDelayGuards(device: PushDevice, guards: [DelayGuard]) async throws {
        try await put(DelayGuardSubscription(device: device, guards: guards))
    }

    public func unsubscribe(token: String) async throws {
        try await send(method: "DELETE", body: Unsubscribe(token: token))
    }

    private func put(_ body: some Encodable) async throws {
        try await send(method: "PUT", body: body)
    }

    private func send(method: String, body: some Encodable) async throws {
        let request = try client.makeRequest(method: method, path: endpoint.rawValue, body: body)
        let response = try await client.send(request, as: Response.self)
        guard response.success == true else { throw NotAccepted(endpoint: endpoint) }
    }

    private struct Response: Decodable {
        let success: Bool?
    }

    private struct Unsubscribe: Encodable {
        let token: String
    }

    struct StationAlertSubscription: Encodable {
        let token: String
        let provider: String
        let locale: String
        let stations: [StationAlert]

        init(device: PushDevice, stations: [StationAlert]) {
            token = device.token
            provider = device.provider
            locale = device.locale.rawValue
            self.stations = stations
        }
    }

    struct DelayGuardSubscription: Encodable {
        let token: String
        let provider: String
        let locale: String
        let guards: [DelayGuard]

        init(device: PushDevice, guards: [DelayGuard]) {
            token = device.token
            provider = device.provider
            locale = device.locale.rawValue
            self.guards = guards
        }
    }
}

// MARK: Tapped alerts

/// The data a station alert push carries (`StationAlertPayload`; apps/api/src/station-alerts/notify.ts).
public struct StationAlertPayload: Sendable, Hashable {
    public var stationId: String

    public init(stationId: String) { self.stationId = stationId }

    public init?(userInfo: [AnyHashable: Any]) {
        guard userInfo["type"] as? String == "station-alert", let stationId = userInfo["stationId"] as? String else {
            return nil
        }
        self.stationId = stationId
    }
}

/// The data a Delay Notifications push carries (`DelayGuardPayload`; apps/api/src/delay-guards/watcher.ts).
public struct DelayGuardPayload: Sendable, Hashable {
    public var trainNumber: String
    public var originStationId: String
    public var destinationStationId: String

    public init(trainNumber: String, originStationId: String, destinationStationId: String) {
        self.trainNumber = trainNumber
        self.originStationId = originStationId
        self.destinationStationId = destinationStationId
    }

    public init?(userInfo: [AnyHashable: Any]) {
        guard userInfo["type"] as? String == "delay-guard", let origin = userInfo["originStationId"] as? String,
            let destination = userInfo["destinationStationId"] as? String
        else { return nil }
        self.init(
            trainNumber: userInfo["trainNumber"] as? String ?? "", originStationId: origin,
            destinationStationId: destination)
    }
}
