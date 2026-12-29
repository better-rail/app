import Foundation

/// A station to get pushed about when it is disrupted: on every line calling there (nil) or only on some, and always
/// (nil) or only on some of the timetable's days (`StationAlert` in `models/settings/settings.ts`). It is also what
/// `PUT /station-alerts` takes for a station (`StationAlertChoice`).
public struct StationAlert: Sendable, Hashable, Identifiable {
    public var stationId: String
    /// nil: every line calling there
    public private(set) var lineIds: [String]?
    /// nil: always
    public private(set) var dayTypes: [DayType]?

    public var id: String { stationId }

    /// An empty set means every one, and an id is kept once
    public init(stationId: String, lineIds: [String]? = nil, dayTypes: [DayType]? = nil) {
        self.stationId = stationId
        self.lineIds = Self.someOrNil(lineIds)
        self.dayTypes = Self.someOrNil(dayTypes)
    }

    /// A set of ids, without repeats, or nil for "every one" when it is empty (`someOrNull`)
    static func someOrNil<T: Hashable>(_ ids: [T]?) -> [T]? {
        guard let ids, !ids.isEmpty else { return nil }
        var seen = Set<T>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// A choice among `all` after one of them was tapped: from every one (nil) to just that one; then it joins or
    /// leaves the set. A set that empties, or grows to every one, means every one again. Used for the lines and for
    /// the days (`toggleChoice` in `station-alerts-lines.ts`).
    public static func toggle<T: Equatable>(_ id: T, in chosen: [T]?, of all: [T]) -> [T]? {
        let next: [T]
        if let chosen {
            next = chosen.contains(id) ? chosen.filter { $0 != id } : chosen + [id]
        } else {
            next = [id]
        }
        if next.isEmpty || all.allSatisfy(next.contains) { return nil }
        return all.filter(next.contains)
    }

    /// Whether a day choice is on, counting a night-only set as the weekdays: the night trains run after Sun–Thu
    public static func isChosen(_ day: DayType, in chosen: [DayType]?) -> Bool {
        chosen.map { Set($0.map { $0 == .night ? .weekday : $0 }).contains(day) } ?? false
    }
}

/// The three mutually exclusive schedules offered for station alerts: always, Sunday–Thursday (including the night
/// trains after them), or Friday–Saturday. Mirrors Android's `AlertDaySchedule`.
public enum StationAlertDaySchedule: Hashable, CaseIterable, Sendable {
    case always, weekday, weekend

    public init(dayTypes: [DayType]?) {
        guard let dayTypes, !dayTypes.isEmpty else {
            self = .always
            return
        }
        let hasWeekday = StationAlert.isChosen(.weekday, in: dayTypes)
        let hasWeekend = StationAlert.isChosen(.weekend, in: dayTypes)
        switch (hasWeekday, hasWeekend) {
        case (true, false): self = .weekday
        case (false, true): self = .weekend
        default: self = .always
        }
    }

    public var dayTypes: [DayType]? {
        switch self {
        case .always: nil
        case .weekday: [.weekday, .night]
        case .weekend: [.weekend]
        }
    }
}

/// Pure station suggestion ordering for station alerts: the rider's currently planned route first, then favorite
/// routes, deduplicated, excluding unknown and already-followed stations.
public enum StationAlertSuggestions {
    public static func stationIds(
        followed: [StationAlert],
        plannedOriginId: String?,
        plannedDestinationId: String?,
        favorites: [FavoriteRoute],
        knownStations: Stations,
        limit: Int? = nil
    ) -> [String] {
        var seen = Set(followed.map(\.stationId))
        let candidates =
            [plannedOriginId, plannedDestinationId].compactMap(\.self)
            + favorites.flatMap { [$0.originId, $0.destinationId] }
        let ordered = candidates.filter { knownStations[$0] != nil && seen.insert($0).inserted }
        if let limit { return Array(ordered.prefix(limit)) }
        return ordered
    }
}

/// On the wire the choices are always there: null for "every line" and "always"
extension StationAlert: Codable {
    private enum CodingKeys: String, CodingKey { case stationId, lineIds, dayTypes }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            stationId: try container.decode(String.self, forKey: .stationId),
            lineIds: try container.decodeIfPresent([String].self, forKey: .lineIds),
            dayTypes: try container.decodeIfPresent([DayType].self, forKey: .dayTypes))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(stationId, forKey: .stationId)
        try container.encode(lineIds, forKey: .lineIds)
        try container.encode(dayTypes, forKey: .dayTypes)
    }
}

/// The rider's list (`stationAlerts` in the settings store). Change it inside `SettingsStore.update`.
extension [StationAlert] {
    /// A station's alert, when it is on the list (`stationAlertFor`)
    public func alert(for stationId: String) -> StationAlert? { first { $0.stationId == stationId } }

    public func isFollowing(_ stationId: String) -> Bool { alert(for: stationId) != nil }

    /// The most stations the server takes in one subscription (`StationAlertSubscriptionSchema`, apps/api
    /// station-alerts.ts)
    public static var maxStations: Int { 30 }

    /// Whether the station can be followed: it already is, or the list has room for one more
    public func canFollow(_ stationId: String) -> Bool { isFollowing(stationId) || count < Self.maxStations }

    /// Adds the station on these lines (nil for every line), always; one already there stays as it is
    /// (`setStationAlert(stationId)`), and a full list stays full
    public mutating func follow(_ stationId: String, lineIds: [String]? = nil) {
        if !isFollowing(stationId) && canFollow(stationId) {
            append(StationAlert(stationId: stationId, lineIds: lineIds))
        }
    }

    /// Limits the station's alerts to some lines, or nil for every line. Its days and its place in the list stay; a
    /// station not yet on the list is added.
    public mutating func setLines(_ lineIds: [String]?, for stationId: String) {
        put(StationAlert(stationId: stationId, lineIds: lineIds, dayTypes: alert(for: stationId)?.dayTypes))
    }

    /// Limits the station's alerts to some of the timetable's days, or nil for always. Its lines and its place in the
    /// list stay; a station not yet on the list is added.
    public mutating func setDays(_ dayTypes: [DayType]?, for stationId: String) {
        put(StationAlert(stationId: stationId, lineIds: alert(for: stationId)?.lineIds, dayTypes: dayTypes))
    }

    /// `removeStationAlert`
    public mutating func unfollow(_ stationId: String) {
        removeAll { $0.stationId == stationId }
    }

    /// Stops alerts for every followed station at once
    public mutating func unfollowAll() {
        removeAll()
    }

    /// Restores a removed alert with its exact lines and days, reinserting near its original index when possible. A
    /// station followed again since it was removed keeps its newer lines and days.
    public mutating func restore(_ alert: StationAlert, at index: Int? = nil) {
        guard !isFollowing(alert.stationId), canFollow(alert.stationId) else { return }
        let pos = index.map { Swift.min(Swift.max($0, 0), count) } ?? count
        insert(alert, at: pos)
    }

    /// Restores a batch of removed alerts (for Undo after Remove all), respecting the server's max limit
    public mutating func restoreAll(_ alerts: [StationAlert]) {
        for alert in alerts { restore(alert) }
    }

    private mutating func put(_ alert: StationAlert) {
        if let index = firstIndex(where: { $0.stationId == alert.stationId }) {
            self[index] = alert
        } else {
            append(alert)
        }
    }

    /// One alert per station, the first kept (`normalizeStationAlerts`)
    public func normalized() -> [StationAlert] {
        var seen = Set<String>()
        return filter { seen.insert($0.stationId).inserted }
    }
}

// MARK: - Server

/// What `PUT /station-alerts` takes: this device and the stations it wants pushes about
/// (`StationAlertSubscription` in `station-alerts.types.ts`, the server's `apps/api/src/types/station-alerts.ts`)
public struct StationAlertSubscription: Encodable, Sendable, Hashable {
    /// The app's APNs token, as hex
    public var token: String
    public var provider = "ios"
    public var locale: String
    public var stations: [StationAlert]

    public init(token: String, language: AppLanguage, stations: [StationAlert]) {
        self.token = token
        locale = language.rawValue
        self.stations = stations
    }
}

/// The station alerts endpoints; `StationAlertsAPI` is the real one.
public protocol StationAlertsBackend: Sendable {
    /// PUT the device's whole subscription; the server replaces what it held
    func subscribe(_ subscription: StationAlertSubscription) async throws(APIError)
    /// DELETE the subscription held under `token`
    func unsubscribe(token: String) async throws(APIError)
}

/// `PUT` / `DELETE /station-alerts` (`station-alerts-api.ts`, `push-subscription-api.ts`)
public struct StationAlertsAPI: StationAlertsBackend {
    public static let path = "station-alerts"

    public var client: APIClient

    public init(client: APIClient) {
        self.client = client
        // RN's axios timeout for the subscriptions
        self.client.timeout = 20
    }

    public func subscribe(_ subscription: StationAlertSubscription) async throws(APIError) {
        let request = try client.makeRequest(method: "PUT", path: Self.path, body: subscription)
        guard try await client.send(request, as: Response.self).success == true else {
            throw .decoding("Station alerts subscription was not accepted")
        }
    }

    public func unsubscribe(token: String) async throws(APIError) {
        let request = try client.makeRequest(method: "DELETE", path: Self.path, body: Unsubscribe(token: token))
        guard try await client.send(request, as: Response.self).success == true else {
            throw .decoding("Station alerts unsubscribe was not accepted")
        }
    }

    private struct Unsubscribe: Encodable {
        let token: String
    }

    private struct Response: Decodable {
        let success: Bool?
    }
}

// MARK: - Sync

/// How the last sync of a push subscription went, for the settings screen (`PushSyncStatus` in
/// `push-subscription-sync.ts`)
public enum PushSyncStatus: String, Sendable, Hashable {
    /// The server holds what the rider asked for, or nothing was asked for
    case ok
    /// Not sent, as nothing could be shown; the screens say so already
    case noPermission
    /// The server couldn't be reached; it is retried
    case offline
    /// This device couldn't be registered (no push token, the server refused); it is retried
    case failed

    /// Whether the server now matches the rider's list
    public var isSettled: Bool { self == .ok || self == .noPermission }
}

/// One pass of keeping the server's subscription in step with the rider's list (`syncOnce` in
/// `push-subscription-sync.ts`).
///
/// The server needs this device's push token, its language and the full list, and a PUT replaces the subscription. An
/// emptied list is a DELETE, and so is a permission taken away: the server stops pushing to a device that can't show
/// the pushes, and is told again once it can. The token the server holds the subscription under is kept, so the
/// DELETE names it even after the token changed.
public struct StationAlertsSync: Sendable {
    public struct Result: Sendable, Hashable {
        public var status: PushSyncStatus
        /// The token the server holds the subscription under now, to store: nil for none. Unchanged by a failed pass.
        public var registeredToken: String?
    }

    public var backend: any StationAlertsBackend

    public init(backend: any StationAlertsBackend) {
        self.backend = backend
    }

    /// - Parameters:
    ///   - alerts: the rider's list
    ///   - registeredToken: the token the server holds this device's subscription under: nil for none, "" for one an
    ///     older build made without keeping its token (the current token is assumed)
    ///   - notificationsAllowed: whether the system would show a push
    ///   - pushToken: the app's APNs token, as hex; asked for only when a request needs it
    public func sync(
        alerts: [StationAlert], registeredToken: String?, notificationsAllowed: Bool, language: AppLanguage,
        pushToken: @Sendable () async throws -> String
    ) async -> Result {
        var held = registeredToken
        do {
            if alerts.isEmpty || !notificationsAllowed {
                // Nothing to push, or nothing could be shown: the server stops pushing until that changes
                if let token = held {
                    // An older build's subscription kept no token: it is the device's current one
                    let known = token.isEmpty ? try await pushToken() : token
                    try await backend.unsubscribe(token: known)
                    held = nil
                }
                return Result(status: alerts.isEmpty ? .ok : .noPermission, registeredToken: held)
            }

            let token: String
            do {
                token = try await pushToken()
            } catch {
                // No token (a simulator, APNs unreachable): retried
                return Result(status: .failed, registeredToken: held)
            }
            try await backend.subscribe(StationAlertSubscription(token: token, language: language, stations: alerts))
            // A subscription left under an older token would go on being pushed to until APNs rejects it
            if let old = held, !old.isEmpty, old != token { try? await backend.unsubscribe(token: old) }
            return Result(status: .ok, registeredToken: token)
        } catch APIError.transport {
            // No answer at all: the device is offline, or the server unreachable
            return Result(status: .offline, registeredToken: held)
        } catch {
            return Result(status: .failed, registeredToken: held)
        }
    }
}
