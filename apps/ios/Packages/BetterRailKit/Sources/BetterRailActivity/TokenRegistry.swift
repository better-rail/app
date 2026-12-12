import BetterRailKit
import Foundation

// Tracks each Live Activity's push token and server ride ID, keyed by activity ID, so a token (or its rotation) is always
// tied to the activity it belongs to and never starts a second ride (`targets/widget/Live Activity/TokenRegistry.swift`).
// Unlike RN, a rotation the server didn't acknowledge is kept and retried on the next token event or launch.

public struct ActivityRegistration: Sendable, Hashable {
    /// The activity's latest token
    public var token: String?
    /// nil until the server answers the start request.
    public var rideId: String?
    /// The token the server has for the ride
    public var acknowledgedToken: String?
    /// A rotation being sent now, so a replay of the same token doesn't send it twice
    var sendingToken: String?
    /// Set when the server didn't start the ride.
    public var failure: RideStartFailure?

    public init(
        token: String? = nil, rideId: String? = nil, acknowledgedToken: String? = nil, failure: RideStartFailure? = nil
    ) {
        self.token = token
        self.rideId = rideId
        self.acknowledgedToken = acknowledgedToken
        self.failure = failure
    }
}

/// Keeps each registered activity's ride ID and tokens across launches. ActivityKit hands a relaunched app the
/// activities (and push tokens) of earlier launches, and without these the registry would start a second ride for them.
/// Standard defaults key `liveActivityRegistrations`: activity ID → `["rideId": …, "token": …, "pendingToken": …]`.
/// `token` is the one the server has, as RN wrote it; `pendingToken` a newer one it hasn't acknowledged yet.
public struct ActivityRegistrationStore: Sendable {
    public static let key = "liveActivityRegistrations"
    /// Thread-safe, though not marked Sendable
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Activity ID → registration with a ride ID and an acknowledged token.
    public func load() -> [String: ActivityRegistration] {
        let stored = defaults.dictionary(forKey: Self.key) as? [String: [String: String]] ?? [:]
        return stored.compactMapValues { entry in
            guard let rideId = entry["rideId"], let token = entry["token"] else { return nil }
            return ActivityRegistration(token: entry["pendingToken"] ?? token, rideId: rideId, acknowledgedToken: token)
        }
    }

    public func save(_ registrations: [String: ActivityRegistration]) {
        let stored = registrations.compactMapValues { registration -> [String: String]? in
            guard let rideId = registration.rideId, let acknowledged = registration.acknowledgedToken else { return nil }
            var entry = ["rideId": rideId, "token": acknowledged]
            if let token = registration.token, token != acknowledged { entry["pendingToken"] = token }
            return entry
        }
        defaults.set(stored, forKey: Self.key)
    }
}

/// What the server needs after an activity reports a push token.
public enum TokenRegistration: Sendable, Hashable {
    case startRide
    /// Send the token, then report the outcome with `tokenUpdated`
    case updateToken(rideId: String)
    case nothing
}

public enum RideRegistrationResult: Sendable, Hashable {
    case registered(rideId: String)
    case failed(RideStartFailure)
    case ended
    /// `hadToken` is false when the push token never arrived, and true when the server didn't answer in time.
    case timedOut(hadToken: Bool)
}

public actor TokenRegistry {
    private let store: ActivityRegistrationStore
    private var registrations: [String: ActivityRegistration]
    /// Removed activities, so a token that arrives late can't re-register one and start an orphan ride.
    private var endedActivityIds: Set<String> = []

    /// Starts with the rides registered by earlier launches, so their activities' tokens don't start new rides.
    public init(store: ActivityRegistrationStore = ActivityRegistrationStore()) {
        self.store = store
        registrations = store.load()
    }

    /// Drops stored rides whose activities are gone. Their `.ended` event may have fired while the app wasn't running.
    public func prune(keeping activityIds: Set<String>) {
        registrations = registrations.filter { activityIds.contains($0.key) || $0.value.rideId == nil }
        store.save(registrations)
    }

    /// Called right after requesting an activity, so `awaitRideId` can tell "no token yet" from "ended".
    public func track(activityId: String) {
        if registrations[activityId] == nil {
            registrations[activityId] = ActivityRegistration()
        }
    }

    public func registerToken(activityId: String, token: String) -> TokenRegistration {
        if endedActivityIds.contains(activityId) { return .nothing }

        var registration = registrations[activityId] ?? ActivityRegistration()
        if registration.token == nil {
            registration.token = token
            registrations[activityId] = registration
            return .startRide
        }

        let changed = registration.token != token
        registration.token = token
        // A rotation during the start request is sent once `setRideId` returns the latest token.
        guard let rideId = registration.rideId else {
            registrations[activityId] = registration
            return .nothing
        }
        // The server has it, or it's being sent; an unacknowledged token is sent again
        if registration.acknowledgedToken == token || registration.sendingToken == token {
            registrations[activityId] = registration
            if changed { store.save(registrations) }
            return .nothing
        }
        registration.sendingToken = token
        registrations[activityId] = registration
        store.save(registrations)
        return .updateToken(rideId: rideId)
    }

    /// Stores the server's ride ID for the start request that sent `sentToken`. Returns the activity's latest token, or
    /// nil if the activity ended meanwhile. A different latest token is being sent: report it with `tokenUpdated`.
    public func setRideId(activityId: String, rideId: String, sentToken: String) -> String? {
        guard var registration = registrations[activityId] else { return nil }
        registration.rideId = rideId
        registration.acknowledgedToken = sentToken
        if let token = registration.token, token != sentToken { registration.sendingToken = token }
        registrations[activityId] = registration
        store.save(registrations)
        return registration.token
    }

    /// The outcome of sending a rotated token. A failed one stays pending and is sent again on the next token event.
    public func tokenUpdated(activityId: String, token: String, succeeded: Bool) {
        guard var registration = registrations[activityId] else { return }
        if registration.sendingToken == token { registration.sendingToken = nil }
        if succeeded { registration.acknowledgedToken = token }
        registrations[activityId] = registration
        if succeeded { store.save(registrations) }
    }

    public func markFailed(activityId: String, failure: RideStartFailure) {
        registrations[activityId]?.failure = failure
    }

    public func delete(activityId: String) {
        if registrations.removeValue(forKey: activityId)?.rideId != nil {
            store.save(registrations)
        }
        endedActivityIds.insert(activityId)
    }

    public func rideId(activityId: String) -> String? {
        registrations[activityId]?.rideId
    }

    public func activityId(rideId: String) -> String? {
        registrations.first(where: { $0.value.rideId == rideId })?.key
    }

    /// False for an activity this registry never saw, e.g. one whose ride never started before the app was relaunched.
    public func isKnown(activityId: String) -> Bool {
        registrations[activityId] != nil || endedActivityIds.contains(activityId)
    }

    func registration(activityId: String) -> ActivityRegistration? {
        registrations[activityId]
    }

    public func awaitRideId(activityId: String, timeout: TimeInterval) async -> RideRegistrationResult {
        let deadline = Date().addingTimeInterval(timeout)

        while true {
            guard let registration = registrations[activityId] else { return .ended }
            if let rideId = registration.rideId { return .registered(rideId: rideId) }
            if let failure = registration.failure { return .failed(failure) }

            // Check and drop in one actor turn, so a ride ID landing later makes `setRideId` return nil and end the
            // server ride.
            if Date() >= deadline {
                delete(activityId: activityId)
                return .timedOut(hadToken: registration.token != nil)
            }

            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}
