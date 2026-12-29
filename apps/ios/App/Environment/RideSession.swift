import BetterRailActivity
import BetterRailKit
import Foundation
import Observation

/// The live ride's lifecycle (`useRideStore` in `ride.ts`, `startLiveActivity` in `ios-helpers.tsx`): starting and
/// stopping a ride, fresher data for its route, and ending it once it arrived. The ride itself lives in `LiveRideStore`;
/// this keeps what RN held in memory only.
@MainActor
@Observable
final class RideSession {
    /// Searches the ride's trains again, with its change station; nil when the day no longer has them
    typealias Refetch = @MainActor (RouteItem) async throws -> RouteItem?

    /// RN's `loading`: a start or a stop in flight
    var isLoading: Bool { isStopping || starter.isStarting }
    private var isStopping = false
    /// RN's `activityAuthorizationInfo`; nil until read
    private(set) var authorization: LiveActivityAuthorization?
    /// Goes up each time a start fails, for the screen's error toast
    private(set) var startFailures = 0

    /// `canRunLiveActivities`: always on iOS 26, but not for the iPhone app on a Mac
    let canRunLiveActivities = !ProcessInfo.processInfo.isiOSAppOnMac

    @ObservationIgnored private let store: LiveRideStore
    @ObservationIgnored private let history: RideHistoryStore
    @ObservationIgnored private let activities: LiveActivitiesController
    @ObservationIgnored private let alarms: ArrivalAlarms
    @ObservationIgnored private let telemetry: Telemetry
    @ObservationIgnored private let refetch: Refetch
    @ObservationIgnored private let starter: RideStarter
    @ObservationIgnored private var arrivalCheck: Task<Void, Never>?
    @ObservationIgnored private var armed: ArmedRide?

    private struct ArmedRide: Equatable {
        var id: String
        var route: RouteItem
    }

    static let arrivalRecheck: TimeInterval = 60
    /// Without fresh data the ride still ends this long after arrival, like the server's overdue backstop
    static let arrivalOverdue: TimeInterval = 30 * 60

    init(
        store: LiveRideStore, history: RideHistoryStore, activities: LiveActivitiesController, alarms: ArrivalAlarms,
        telemetry: Telemetry, refetch: @escaping Refetch
    ) {
        self.store = store
        self.history = history
        self.activities = activities
        self.alarms = alarms
        self.telemetry = telemetry
        self.refetch = refetch
        starter = RideStarter(store: store)
    }

    var id: String? { store.ride.id }
    var route: RouteItem? { store.ride.route }

    func refreshAuthorization() {
        guard canRunLiveActivities else { return }
        authorization = activities.authorization
    }

    // MARK: Start and stop

    /// Starts the route's Live Activity; the server's ride id arrives once it tracks the ride. One start at a time.
    func start(_ route: RouteItem) {
        guard let start = begin(route) else { return }
        Task { _ = await finish(start) }
    }

    /// `start`, waiting for the Live Activity; throws why it didn't start
    func startAndWait(_ route: RouteItem) async throws(LiveActivityStartError) {
        guard let start = begin(route) else { throw .activityRequest("Another ride is starting") }
        try await finish(start).get()
    }

    private func begin(_ route: RouteItem) -> RideStarter.Start? {
        guard canRunLiveActivities else { return nil }
        do {
            return try starter.begin(route)
        } catch {
            startFailures += 1
            return nil
        }
    }

    private func finish(_ start: RideStarter.Start) async -> Result<Void, LiveActivityStartError> {
        do throws(LiveActivityStartError) {
            let rideId = try await activities.startRide(route: ActivityRoute(start.route))
            // A reset or an adopted ride replaced it meanwhile: don't leave its activity running
            let outcome = starter.finish(start, rideId: rideId)
            if outcome == .superseded, store.ride.id != rideId {
                await activities.endRide(rideId: rideId)
                return .failure(.ended)
            }
            let now = Date()
            history.record(RideRecord(id: rideId, route: start.route, delaysAt: now, source: .manual, startedAt: now))
            return .success(())
        } catch {
            report(error, route: start.route)
            if starter.fail(start) { startFailures += 1 }
            return .failure(error)
        }
    }

    /// Ends the ride and its alarm. Several signals can end the same ride; only the first one does.
    /// - Parameters:
    ///   - end: how it ended, for the ride history; nil when that isn't known
    ///   - finalRoute: the route as just read again, with the delays the ride ended with
    func stop(rideId: String, end: RideRecord.End? = .stopped, finalRoute: RouteItem? = nil) async {
        guard canRunLiveActivities, store.ride.id == rideId else { return }
        recordEnd(rideId: rideId, end: end, finalRoute: finalRoute)
        let hadAlarm = store.ride.arrivalAlarm != nil
        isStopping = true
        try? store.update {
            $0.id = nil
            $0.route = nil
            $0.routeUpdatedAt = nil
            $0.arrivalAlarm = nil
            $0.arrivalAlarmStops = nil
            $0.arrivalAlarmRangStops = []
            $0.pendingArrivalAlarmRemoval = nil
        }
        // The server removes the alarm with the ride
        if hadAlarm { await alarms.rideEnded() }
        await activities.endRide(rideId: rideId)
        isStopping = false
    }

    private func recordEnd(rideId: String, end: RideRecord.End?, finalRoute: RouteItem?) {
        let now = Date()
        if let route = store.ride.route {
            history.record(
                RideRecord(
                    id: rideId, route: route, delaysAt: store.ride.routeUpdatedAt, end: end,
                    stoppedAt: end == .stopped ? now : nil))
        }
        // On top of the stored route's delays: the day's trains may no longer list any
        if let finalRoute { history.record(RideRecord(id: rideId, route: finalRoute, delaysAt: now)) }
    }

    /// A stored ride whose Live Activity is gone is over (`isRideActive`), e.g. dismissed while the app was closed. A
    /// route whose start the app was killed in never got its id, so it's dropped.
    func stopIfActivityEnded() async {
        guard canRunLiveActivities else { return }
        starter.discardUnfinished()
        guard let rideId = store.ride.id else { return }
        if await !activities.isRideActive(rideId: rideId) { await stop(rideId: rideId, end: nil) }
    }

    /// Fresher data for the ride's route, unless the ride or its change station changed meanwhile (`useRideRoute`)
    func updateRoute(_ fresh: RouteItem) {
        guard let current = store.ride.route, RouteItem.isSameRoute(current, fresh),
            current.viaStationId == fresh.viaStationId, current.trainNumbers == fresh.trainNumbers, current != fresh
        else { return }
        replaceRoute(with: fresh)
    }

    private func replaceRoute(with fresh: RouteItem) {
        let now = Date()
        if let rideId = store.ride.id, let current = store.ride.route {
            let seen = RideRecord(id: rideId, route: current, delaysAt: store.ride.routeUpdatedAt)
            if !seen.isCovered(by: RideRecord(id: rideId, route: fresh, delaysAt: now)) { history.record(seen) }
        }
        try? store.update {
            $0.route = fresh
            $0.routeUpdatedAt = now
        }
    }

    // MARK: Arrival

    /// Ends the ride once it arrived, while the app runs; each route refresh re-arms the check with the new delay
    func monitorArrival() async {
        for await ride in Observations({ self.store.ride }) {
            arm(ride)
        }
    }

    private func arm(_ ride: LiveRide) {
        let next = ride.id.flatMap { id in ride.route.map { ArmedRide(id: id, route: $0) } }
        guard next != armed else { return }
        armed = next
        arrivalCheck?.cancel()
        guard let next else { return }
        let wait = max(Self.arrival(of: next.route).timeIntervalSinceNow, 0)
        arrivalCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.confirmArrival(next)
        }
    }

    /// The stored route goes stale away from route details, so the ride ends only once fresh delays agree it arrived
    private func confirmArrival(_ ride: ArmedRide) async {
        while !Task.isCancelled {
            let fresh = (try? await refetch(ride.route)) ?? nil
            guard store.ride.id == ride.id, store.ride.route == ride.route else { return }
            if let fresh, Self.arrival(of: fresh) > Date() {
                // Re-arms with the new delay
                replaceRoute(with: fresh)
                return
            }
            if fresh != nil || Date() > Self.arrival(of: ride.route).addingTimeInterval(Self.arrivalOverdue) {
                // A cancelled train's times pass too, without the rider arriving
                let arrived = fresh.map { !$0.isCancelled } ?? false
                // Its own task: stopping re-arms, which cancels this one
                Task { await stop(rideId: ride.id, end: arrived ? .arrived : nil, finalRoute: fresh) }
                return
            }
            try? await Task.sleep(for: .seconds(Self.arrivalRecheck))
        }
    }

    /// RN's `arrivalOf`: the arrival with the last train's delay
    static func arrival(of route: RouteItem) -> Date {
        route.arrivalTime.addingTimeInterval(TimeInterval(route.trains.last?.delay ?? 0) * 60)
    }

    // MARK: Errors

    /// `reportRideStartFailure`: Sentry, grouped by stage and reason, and the failure event
    private func report(_ error: LiveActivityStartError, route: RouteItem) {
        let rideError = RideStartError(LiveActivityStartFailure(error))
        var tags = RideStartError.tags(for: rideError)
        telemetry.track("start_live_ride_failed", tags.mapValues { $0 as any Sendable })
        tags["feature"] = "live_ride"
        tags["level"] = RideStartError.level(for: rideError).rawValue
        telemetry.capture(rideError, tags: tags)
    }
}

extension LiveActivityStartFailure {
    /// The native start's failure by the code `RNBetterRail.startActivity` rejected with (`toLiveActivityError`)
    init(_ error: LiveActivityStartError) {
        switch error {
        case .noResponse(let urlErrorCode): self = .noResponse(urlErrorCode: urlErrorCode)
        case .serverTimedOut: self = .noResponse(urlErrorCode: nil)
        case .serverRejected(let status, let reason): self = .serverRejected(status: status, reason: reason)
        case .pushTokenTimeout: self = .pushTokenTimeout
        case .activitiesDisabled: self = .activitiesDisabled
        case .invalidRoute, .activityRequest, .ended: self = .other(code: error.code)
        }
    }
}
