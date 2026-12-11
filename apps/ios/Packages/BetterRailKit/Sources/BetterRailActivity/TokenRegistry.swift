import BetterRailKit
import Foundation

// Tracks each Live Activity's push token and server ride ID, keyed by activity ID, so a token (or its rotation) is always
// tied to the activity it belongs to and never starts a second ride (`targets/widget/Live Activity/TokenRegistry.swift`).

public struct ActivityRegistration: Sendable, Hashable {
    public var token: String?
    /// nil until the server answers the start request.
    public var rideId: String?
    /// Set when the server didn't start the ride.
    public var failure: RideStartFailure?

    public init(token: String? = nil, rideId: String? = nil, failure: RideStartFailure? = nil) {
        self.token = token
        self.rideId = rideId
        self.failure = failure
    }
}

/// Keeps each registered activity's ride ID and token across launches. ActivityKit hands a relaunched app the
/// activities (and push tokens) of earlier launches, and without these the registry would start a second ride for them.
/// Standard defaults key `liveActivityRegistrations`: activity ID → `["rideId": …, "token": …]`.
public struct ActivityRegistrationStore: Sendable {
    public static let key = "liveActivityRegistrations"
    /// Thread-safe, though not marked Sendable
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Activity ID → registration with both a ride ID and a token.
    public func load() -> [String: ActivityRegistration] {
        let stored = defaults.dictionary(forKey: Self.key) as? [String: [String: String]] ?? [:]
        return stored.compactMapValues { entry in
            guard let rideId = entry["rideId"], let token = entry["token"] else { return nil }
            return ActivityRegistration(token: token, rideId: rideId)
        }
    }

    public func save(_ registrations: [String: ActivityRegistration]) {
        let stored = registrations.compactMapValues { registration -> [String: String]? in
            guard let rideId = registration.rideId, let token = registration.token else { return nil }
            return ["rideId": rideId, "token": token]
        }
        defaults.set(stored, forKey: Self.key)
    }
}

/// What the server needs after an activity reports a push token.
public enum TokenRegistration: Sendable, Hashable {
    case startRide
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
        if registration.token == token { return .nothing }

        let isFirstToken = registration.token == nil
        registration.token = token
        registrations[activityId] = registration

        if isFirstToken { return .startRide }
        // A rotation during the start request is sent once `setRideId` returns the latest token.
        guard let rideId = registration.rideId else { return .nothing }
        store.save(registrations)
        return .updateToken(rideId: rideId)
    }

    /// Stores the server's ride ID and returns the activity's latest token, or nil if the activity ended meanwhile.
    public func setRideId(activityId: String, rideId: String) -> String? {
        guard var registration = registrations[activityId] else { return nil }
        registration.rideId = rideId
        registrations[activityId] = registration
        store.save(registrations)
        return registration.token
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
