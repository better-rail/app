import BetterRailKit
import Foundation
import Synchronization

/// Why a ride didn't start. `code` is what `RNBetterRail.startActivity` rejected with, which `toLiveActivityError`
/// (`ride-errors.ts`) maps for reporting.
public enum LiveActivityStartError: Error, Sendable, Hashable {
    /// The route has no trains
    case invalidRoute
    case activitiesDisabled
    /// ActivityKit refused the activity, or its initial state couldn't be worked out
    case activityRequest(String)
    /// The ride start request got no response
    case noResponse(urlErrorCode: Int?)
    case serverRejected(status: Int, reason: String?)
    /// Timed out waiting for the server's ride ID
    case serverTimedOut
    /// Timed out waiting for the Live Activity's push token
    case pushTokenTimeout
    /// The Live Activity ended before its ride started
    case ended

    public var code: String {
        switch self {
        case .invalidRoute: "invalid_route"
        case .activitiesDisabled: "activities_disabled"
        case .activityRequest: "activity_request"
        case .noResponse, .serverTimedOut: "no_response"
        case .serverRejected: "server_rejected"
        case .pushTokenTimeout: "push_token_timeout"
        case .ended: "ended"
        }
    }
}

/// A ride the server started with push-to-start, as its Live Activity holds it (`AutoStartedRide` in `ios-helpers.tsx`).
public struct AutoStartedRide: Sendable, Hashable {
    public var rideId: String
    public var originId: Int
    public var destinationId: Int
    /// "YYYY-MM-DDTHH:mm:ss", Israel's wall clock
    public var departureTime: String
    public var trainNumbers: [Int]
    public var viaStationId: Int?
}

public struct LiveActivityAuthorization: Sendable, Hashable {
    public var areActivitiesEnabled: Bool
    public var frequentPushesEnabled: Bool
}

/// Starts, tracks and ends ride Live Activities and registers them with the server (`LiveActivitiesController` in
/// `targets/widget/Live Activity/Activity.swift` and the Live Activity half of `RNBetterRail.swift`). Create one per
/// process and call `monitorLiveActivities()` at launch, before any screen: a push-started activity's update token can
/// arrive before a screen exists.
public final class LiveActivitiesController: Sendable {
    /// How long a start waits for the push token and the server's ride ID.
    public static let rideStartTimeout: TimeInterval = 30
    /// Standard defaults key of the latest push-to-start token (hex), which device sync sends to the server.
    public static let pushToStartTokenKey = "liveActivityPushToStartToken"
    /// The ride request's locale. The RN bridge always sent "en", so the server's ride alerts on iOS are English.
    public static let rideLocale = "en"

    public let registry: TokenRegistry
    private let system: any LiveActivitySystem
    private let rideAPI: RideAPI
    /// Thread-safe, though not marked Sendable
    private nonisolated(unsafe) let defaults: UserDefaults
    private let background: any BackgroundExecution
    private let initialState: @Sendable (ActivityRoute) throws -> BetterRailActivityAttributes.ContentState
    private let rideStartTimeout: TimeInterval
    private let pushToStartDelay: Duration
    private let onRideEvent: @Sendable (LiveActivityRideEvent) -> Void
    private let isMonitoring = Mutex(false)
    /// The schedules this launch asked the server to push-start, and those `endAllRides` ended before they arrived
    private let pushStarts = Mutex((requested: Set<String>(), ended: Set<String>()))

    /// - Parameters:
    ///   - initialState: the activity's state when it starts; tests pin it.
    ///   - background: `UIKitBackgroundExecution()` in the app, so a locked phone doesn't cut the start request off;
    ///     `ForegroundExecution()` only in tests.
    public init(
        system: any LiveActivitySystem,
        rideAPI: RideAPI,
        initialState: @escaping @Sendable (ActivityRoute) throws -> BetterRailActivityAttributes.ContentState = {
            try $0.currentState()
        },
        background: any BackgroundExecution,
        defaults: UserDefaults = .standard,
        registry: TokenRegistry? = nil,
        rideStartTimeout: TimeInterval = LiveActivitiesController.rideStartTimeout,
        pushToStartDelay: Duration = .seconds(1),
        onRideEvent: @escaping @Sendable (LiveActivityRideEvent) -> Void = { _ in }
    ) {
        self.system = system
        self.rideAPI = rideAPI
        self.initialState = initialState
        self.background = background
        self.defaults = defaults
        self.registry = registry ?? TokenRegistry(store: ActivityRegistrationStore(defaults: defaults))
        self.rideStartTimeout = rideStartTimeout
        self.pushToStartDelay = pushToStartDelay
        self.onRideEvent = onRideEvent
    }

    // MARK: - Monitoring

    /// Registers every ride activity's push tokens with the server and keeps the push-to-start token. Runs once.
    public func monitorLiveActivities() {
        let alreadyMonitoring = isMonitoring.withLock { monitoring in
            defer { monitoring = true }
            return monitoring
        }
        if alreadyMonitoring { return }

        // Activities from before this launch never show up in activityUpdates. A push-started one may still need its
        // first registration; one with a stored ride (started in an earlier launch, also by the RN app) is watched for
        // rotations, and its stored token keeps it from starting a second ride.
        let launchActivities = system.activities.filter { $0.state == .active }
        let launchObservers = Task {
            for activity in launchActivities {
                let hasRide = await registry.rideId(activityId: activity.id) != nil
                guard activity.attributes.scheduleId != nil || hasRide else { continue }
                monitorLiveActivity(activity)
                monitorLiveActivityTokenChanges(activity)
            }
        }

        Task {
            let activityIds = Set(system.activities.map(\.id))
            await registry.prune(keeping: activityIds)

            for await activity in system.activityUpdates {
                monitorLiveActivity(activity)
            }
        }

        Task {
            // Subscribing makes ActivityKit flush every pending token, the activities' update tokens included. Let the
            // observers above attach first, or a push-started activity's update token reaches nobody and isn't replayed.
            await launchObservers.value
            try? await Task.sleep(for: pushToStartDelay)
            for await token in system.pushToStartTokenUpdates {
                defaults.set(token.hexString, forKey: Self.pushToStartTokenKey)
            }
        }
    }

    private func monitorLiveActivity(_ activity: any LiveActivityHandle) {
        Task {
            for await _ in activity.stateUpdates {
                switch activity.state {
                case .active:
                    monitorLiveActivityTokenChanges(activity)
                case .dismissed, .ended:
                    let content = activity.contentState
                    if content.status == .arrived, let rideId = await registry.rideId(activityId: activity.id) {
                        onRideEvent(.arrived(rideId: rideId, delay: content.delay))
                    }
                    // Dropping the registration also releases a start still waiting on this activity.
                    await registry.delete(activityId: activity.id)
                case .stale, .other:
                    break
                }
            }
        }
    }

    private func monitorLiveActivityTokenChanges(_ activity: any LiveActivityHandle) {
        Task {
            if let scheduleId = activity.attributes.scheduleId, isEnded(scheduleId: scheduleId) {
                await end([activity])
                return
            }
            // A token issued before this observer attached (a push-started activity's) isn't replayed, so read it
            // first. The registry ignores a token it already has, so it and its replay register once.
            if let current = activity.pushToken {
                await handleToken(current, for: activity)
            }
            for await token in activity.pushTokenUpdates {
                await handleToken(token, for: activity)
            }
        }
    }

    private func handleToken(_ token: Data, for activity: any LiveActivityHandle) async {
        let hexToken = token.hexString
        switch await registry.registerToken(activityId: activity.id, token: hexToken) {
        case .startRide:
            registerLiveActivity(activity, token: hexToken)
        case .updateToken(let rideId):
            await sendRotatedToken(hexToken, rideId: rideId, activityId: activity.id)
        case .nothing:
            break
        }
    }

    private func registerLiveActivity(_ activity: any LiveActivityHandle, token: String) {
        let attributes = activity.attributes
        let ride = RideStartRequest(
            token: token, departureDate: attributes.departureTime, originId: attributes.originStationId,
            destinationId: attributes.destinationStationId, trains: attributes.trainNumbers, locale: Self.rideLocale,
            viaStationId: attributes.viaStationId
        )

        Task {
            let rideId: String
            do throws(RideStartFailure) {
                rideId = try await rideAPI.startRide(ride)
            } catch {
                // Flag it so the waiting start fails, saying why.
                await registry.markFailed(activityId: activity.id, failure: error)
                return
            }

            guard let latestToken = await registry.setRideId(activityId: activity.id, rideId: rideId, sentToken: token) else {
                // The activity ended (or the start timed out) while the request was in flight.
                _ = try? await rideAPI.endRide(rideId: rideId)
                return
            }

            if attributes.scheduleId != nil { onRideEvent(.pushStarted(rideId: rideId, attributes: attributes)) }

            if latestToken != token {
                await sendRotatedToken(latestToken, rideId: rideId, activityId: activity.id)
            }
        }
    }

    /// A failed send stays pending in the registry and is retried on the next token event or launch.
    private func sendRotatedToken(_ token: String, rideId: String, activityId: String) async {
        let succeeded = (try? await rideAPI.updateRideToken(rideId: rideId, token: token)) == true
        await registry.tokenUpdated(activityId: activityId, token: token, succeeded: succeeded)
    }

    // MARK: - Rides

    /// Starts the route's Live Activity and waits until the server tracks it. Returns the server's ride ID. On failure
    /// the activity is ended, since the server won't push updates to it.
    public func startRide(route: ActivityRoute) async throws(LiveActivityStartError) -> String {
        // Riders often lock the phone right after tapping start. Without a background task, iOS suspends the app
        // before the server answers, the request is cut off and the start fails.
        let result = await background.run("Start live activity") { () async -> Result<String, LiveActivityStartError> in
            let activityId: String
            do throws(LiveActivityStartError) {
                activityId = try await startLiveActivity(route: route)
            } catch {
                return .failure(error)
            }

            let registration = await registry.awaitRideId(activityId: activityId, timeout: rideStartTimeout)
            if case .registered(let rideId) = registration { return .success(rideId) }

            await endLiveActivity(activityId: activityId)
            return .failure(LiveActivityStartError(registration))
        }
        return try result.get()
    }

    /// Starts the ride's activity through the server's push-to-start, for when iOS won't let the app start it from the
    /// background (Siri). Returns once the activity is registered as a ride, all within `budget` seconds.
    public func pushStartRide(
        departureDate: String, originId: Int, destinationId: Int, trains: [Int], viaStationId: Int?, locale: String,
        budget: TimeInterval
    ) async throws(LiveActivityStartError) -> AutoStartedRide {
        let deadline = Date().addingTimeInterval(budget)
        guard system.areActivitiesEnabled else { throw .activitiesDisabled }
        guard let token = await pushToStartToken(waitingAtMost: min(3, budget / 4)) else {
            throw .activityRequest("No push-to-start token")
        }
        let scheduleId = UUID().uuidString.lowercased()
        pushStarts.withLock { _ = $0.requested.insert(scheduleId) }
        let request = PushStartRequest(
            token: token, departureDate: departureDate, originId: originId, destinationId: destinationId, trains: trains,
            locale: locale, viaStationId: viaStationId, scheduleId: scheduleId
        )
        do throws(RideStartFailure) {
            try await rideAPI.pushStartRide(request, timeout: max(1, deadline.timeIntervalSinceNow))
        } catch {
            switch error {
            case .noResponse(let code): throw .noResponse(urlErrorCode: code?.rawValue)
            case .rejected(let status, let reason): throw .serverRejected(status: status, reason: reason)
            }
        }
        // The push reaches the device and iOS shows the activity; then its update token registers the ride
        var activityId: String?
        while activityId == nil, Date() < deadline, !Task.isCancelled, !isEnded(scheduleId: scheduleId) {
            activityId = system.activities.first { $0.attributes.scheduleId == scheduleId && $0.state == .active }?.id
            if activityId == nil { try? await Task.sleep(for: .milliseconds(250)) }
        }
        // Not shown in time: nothing to clean up. A late one registers as usual and is adopted on the next launch.
        guard let activityId else { throw isEnded(scheduleId: scheduleId) ? .ended : .serverTimedOut }

        await registry.track(activityId: activityId)
        let registration = await registry.awaitRideId(
            activityId: activityId, timeout: max(0, deadline.timeIntervalSinceNow))
        if case .registered = registration, let ride = await autoStartedRide(scheduleId: scheduleId) { return ride }
        // Don't leave an activity on screen that no ride updates; a late registration then ends its server ride
        await endLiveActivity(activityId: activityId)
        throw LiveActivityStartError(registration)
    }

    /// Requests the activity; returns its ID. Fails when the system refuses it, so the caller doesn't wait for a push
    /// token that never comes.
    private func startLiveActivity(route: ActivityRoute) async throws(LiveActivityStartError) -> String {
        guard !route.trains.isEmpty else { throw .invalidRoute }
        guard system.areActivitiesEnabled else { throw .activitiesDisabled }

        // Only one ride runs at a time, so an activity still on screen lost its ride and no longer gets updates.
        await end(system.activities)

        let route = route.trimmedForActivity()
        do {
            let state = try initialState(route)
            let attributes = BetterRailActivityAttributes(activityStartDate: Date(), route: route)
            let activity = try system.request(attributes: attributes, state: state, staleDate: Date().addingTimeInterval(120))
            await registry.track(activityId: activity.id)
            return activity.id
        } catch {
            throw .activityRequest(String(describing: error))
        }
    }

    /// Ends the ride's activity on the device, then on the server (even if this launch didn't register it).
    public func endRide(rideId: String) async {
        await endLiveActivity(rideId: rideId)
        let rideAPI = rideAPI
        Task { _ = try? await rideAPI.endRide(rideId: rideId) }
    }

    private func isEnded(scheduleId: String) -> Bool { pushStarts.withLock { $0.ended.contains(scheduleId) } }

    /// Ends every activity and its ride, also one the server started that the app never opened, or whose push is still
    /// on its way ("Delete all data")
    public func endAllRides() async {
        pushStarts.withLock { $0.ended = $0.requested }
        let activities = system.activities
        var rideIds: [String] = []
        for activity in activities {
            if let rideId = await registry.rideId(activityId: activity.id) { rideIds.append(rideId) }
        }
        await end(activities)
        let rideAPI = rideAPI
        Task { [rideIds] in
            for rideId in rideIds { _ = try? await rideAPI.endRide(rideId: rideId) }
        }
    }

    /// Ends the ride's activity, and activities the registry doesn't know (e.g. their ride never started before a
    /// relaunch): otherwise the ride's activity stays on screen after the server stops updating it.
    public func endLiveActivity(rideId: String) async {
        let rideActivityId = await registry.activityId(rideId: rideId)

        var activities: [any LiveActivityHandle] = []
        for activity in system.activities {
            let isKnown = await registry.isKnown(activityId: activity.id)
            if activity.id == rideActivityId || !isKnown {
                activities.append(activity)
            }
        }
        await end(activities)
    }

    /// Ends an activity whose ride never started.
    public func endLiveActivity(activityId: String) async {
        let activity = system.activities.first { $0.id == activityId }
        await registry.delete(activityId: activityId)
        await activity?.end()
    }

    private func end(_ activities: [any LiveActivityHandle]) async {
        for activity in activities {
            await registry.delete(activityId: activity.id)
            await activity.end()
        }
    }

    /// Whether the ride's Live Activity is still there; when it's gone the ride is over. Only this ride's activity
    /// counts, so a recurring ride started by push doesn't keep an earlier ride looking active.
    public func isRideActive(rideId: String) async -> Bool {
        // The registry keeps ride IDs across launches; ActivityKit keeps the activities
        guard let activityId = await registry.activityId(rideId: rideId) else { return false }
        return system.activities.contains { $0.id == activityId }
    }

    /// The ride the server started with push-to-start, once it's registered. Nil when none runs.
    public func autoStartedRide(scheduleId: String? = nil) async -> AutoStartedRide? {
        for activity in system.activities where activity.attributes.scheduleId != nil && activity.state == .active {
            if let scheduleId, activity.attributes.scheduleId != scheduleId { continue }
            guard let rideId = await registry.rideId(activityId: activity.id) else { continue }
            let attributes = activity.attributes
            return AutoStartedRide(
                rideId: rideId, originId: attributes.originStationId, destinationId: attributes.destinationStationId,
                departureTime: attributes.departureTime, trainNumbers: attributes.trainNumbers,
                viaStationId: attributes.viaStationId
            )
        }
        return nil
    }

    /// The push-to-start token the server starts recurring rides with, or nil until iOS issues one. Waits a few seconds
    /// for the first one, which arrives shortly after `monitorLiveActivities`.
    public func pushToStartToken(waitingAtMost wait: TimeInterval = 5) async -> String? {
        guard system.areActivitiesEnabled else { return nil }
        for _ in 0..<max(1, Int(wait / 0.25)) {
            if let token = defaults.string(forKey: Self.pushToStartTokenKey) { return token }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }

    public var authorization: LiveActivityAuthorization {
        LiveActivityAuthorization(
            areActivitiesEnabled: system.areActivitiesEnabled, frequentPushesEnabled: system.frequentPushesEnabled
        )
    }

    /// Redraws the ride's activity after its arrival alarm was set, moved or turned off, so it shows the saved alarm
    /// right away rather than on the next push. A stale activity is redrawn too: the rider may change the alarm while
    /// pushes don't arrive.
    /// - Parameter rideId: The alarm's ride. When the registry doesn't know its activity, as after a relaunch, the
    ///   only ongoing activity is the ride's.
    public func redrawForArrivalAlarm(rideId: String?) async {
        let ongoing = system.activities.filter { $0.state == .active || $0.state == .stale }
        let rideActivityId: String? = if let rideId { await registry.activityId(rideId: rideId) } else { nil }
        guard let activity = ongoing.first(where: { $0.id == rideActivityId }) ?? (ongoing.count == 1 ? ongoing.first : nil)
        else { return }
        await activity.redraw()
    }
}

extension LiveActivityStartError {
    init(_ result: RideRegistrationResult) {
        switch result {
        case .failed(.noResponse(let code)): self = .noResponse(urlErrorCode: code?.rawValue)
        case .failed(.rejected(let status, let reason)): self = .serverRejected(status: status, reason: reason)
        case .timedOut(hadToken: true): self = .serverTimedOut
        case .timedOut(hadToken: false): self = .pushTokenTimeout
        case .ended, .registered: self = .ended
        }
    }
}
