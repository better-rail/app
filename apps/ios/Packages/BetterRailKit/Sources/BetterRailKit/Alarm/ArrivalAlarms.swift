import Foundation

/// The ride's arrival alarm (`ArrivalAlarm` in `ride.ts`)
public struct ArrivalAlarm: Codable, Sendable, Hashable {
    public struct Stop: Codable, Sendable, Hashable {
        /// The train the rider gets off, by its index in the route
        public var train: Int
        public var fireDate: Date

        public init(train: Int, fireDate: Date) {
            self.train = train
            self.fireDate = fireDate
        }
    }

    public var rideId: String
    public var alarmId: String
    public var leadMinutes: Int
    /// One alarm for each stop the rider gets off: a transfer, the destination, or both
    public var stops: [Stop]
    /// What it rings with. Nil on alarms set before the rider could choose, which ring with the system's.
    public var sound: String?

    public init(rideId: String, alarmId: String, leadMinutes: Int, stops: [Stop], sound: String? = nil) {
        self.rideId = rideId
        self.alarmId = alarmId
        self.leadMinutes = leadMinutes
        self.stops = stops
        self.sound = sound
    }
}

/// The ride state the arrival alarm reads and writes (`useRideStore` in `ride.ts`)
public struct ArrivalAlarmRideState: Sendable, Hashable {
    public var id: String?
    public var route: RouteItem?
    public var arrivalAlarm: ArrivalAlarm?
    /// The stops the rider chose, by train; nil for the next stop
    public var arrivalAlarmStops: [Int]?
    /// The stops whose alarm already rang this ride, by train, so a changed alarm doesn't ring them again
    public var arrivalAlarmRangStops: [Int]
    /// A ride whose server-side alarm couldn't be removed yet, so it doesn't keep pushing moves
    public var pendingArrivalAlarmRemoval: String?

    public init(
        id: String? = nil, route: RouteItem? = nil, arrivalAlarm: ArrivalAlarm? = nil, arrivalAlarmStops: [Int]? = nil,
        arrivalAlarmRangStops: [Int] = [], pendingArrivalAlarmRemoval: String? = nil
    ) {
        self.id = id
        self.route = route
        self.arrivalAlarm = arrivalAlarm
        self.arrivalAlarmStops = arrivalAlarmStops
        self.arrivalAlarmRangStops = arrivalAlarmRangStops
        self.pendingArrivalAlarmRemoval = pendingArrivalAlarmRemoval
    }
}

/// Where the ride's state lives. Reads and writes happen on the main actor, between suspension points, as JS did.
@MainActor
public protocol ArrivalAlarmRideStore: AnyObject {
    var arrivalAlarmRide: ArrivalAlarmRideState { get set }
}

/// The alarm's texts (`ride.alarmStop`, `ride.alarmTitle`, `ride.alarmTitleTransfer`)
public protocol ArrivalAlarmTexts: Sendable {
    func stopText() -> String
    func stopTitle(stationId: Int, isTransfer: Bool) -> String
}

public enum EnableArrivalAlarmResult: Sendable, Hashable {
    case enabled
    /// Notifications are off, so the extension can't move the alarm when the train is late
    case enabledWithoutUpdates
    case tooLate
    case denied
    case failed
}

/// The arrival alarm (`arrival-alarm.ts`): rings before the rider's stops, follows the delays the server pushes, and
/// catches up with what the device did while the app wasn't running.
@MainActor
public final class ArrivalAlarms {
    public static let leadMinutes = [3, 5, 7, 10, 15]
    /// Smaller moves aren't worth rescheduling.
    static let minimumMove: TimeInterval = 60

    public typealias Track = @MainActor (_ event: String, _ properties: [String: any Sendable]) -> Void

    private let rides: any ArrivalAlarmRideStore
    private let device: any ArrivalAlarmDevice
    private let server: any RideAlarmServer
    private let texts: any ArrivalAlarmTexts
    /// The sound picked in Settings, an `ArrivalAlarmSound` id
    private let selectedSound: @MainActor () -> String
    private let locale: @MainActor () -> String
    /// Asks for (or reads) the notification permission; true when granted
    private let requestNotificationPermission: @MainActor () async -> Bool
    /// The app's APNs token
    private let devicePushToken: @MainActor () async throws -> String
    private let track: Track
    private let now: () -> Date

    // Serializes rapid taps and recovery after the app returns to the foreground.
    private var soundUpdates: Task<Void, Never>?
    /// Work the model doesn't wait for (RN's un-awaited promises)
    private var background: [UUID: Task<Void, Never>] = [:]

    public init(
        rides: any ArrivalAlarmRideStore, device: any ArrivalAlarmDevice, server: any RideAlarmServer,
        texts: any ArrivalAlarmTexts, selectedSound: @escaping @MainActor () -> String,
        locale: @escaping @MainActor () -> String, requestNotificationPermission: @escaping @MainActor () async -> Bool,
        devicePushToken: @escaping @MainActor () async throws -> String, track: @escaping Track = { _, _ in },
        now: @escaping () -> Date = { Date() }
    ) {
        self.rides = rides
        self.device = device
        self.server = server
        self.texts = texts
        self.selectedSound = selectedSound
        self.locale = locale
        self.requestNotificationPermission = requestNotificationPermission
        self.devicePushToken = devicePushToken
        self.track = track
        self.now = now
    }

    private var ride: ArrivalAlarmRideState {
        get { rides.arrivalAlarmRide }
        set { rides.arrivalAlarmRide = newValue }
    }

    // Not cryptographically strong, and doesn't need to be: it only tells one alarm from the next.
    private func createAlarmId() -> String {
        UUID().uuidString.lowercased()
    }

    private func stopTitle(route: RouteItem, train: Int) -> String {
        texts.stopTitle(stationId: route.trains[train].destinationStationId, isTransfer: train < route.trains.count - 1)
    }

    /// Schedules the alarm's stops and returns them with when each will ring
    private func schedule(_ alarm: ArrivalAlarm, route: RouteItem) async throws -> [ArrivalAlarm.Stop] {
        let scheduled = try await device.schedule(
            ArrivalAlarmScheduleRequest(
                rideId: alarm.rideId, alarmId: alarm.alarmId, stopText: texts.stopText(),
                sound: alarm.sound ?? ArrivalAlarmSound.default.rawValue,
                stops: alarm.stops.map { .init(train: $0.train, title: stopTitle(route: route, train: $0.train), fireDate: $0.fireDate) }
            )
        )

        return alarm.stops.map { stop in
            ArrivalAlarm.Stop(train: stop.train, fireDate: scheduled.first { $0.train == stop.train }?.fireDate ?? stop.fireDate)
        }
    }

    /// Rings `leadMinutes` before each of the `chosen` stops, or the ones the rider chose before
    public func enable(leadMinutes: Int, chosen: [Int]? = nil) async -> EnableArrivalAlarmResult {
        let start = ride
        guard let rideId = start.id, let route = start.route else { return .failed }

        // Only the device knows which stops rang: a push may have moved one past its time here.
        if let current = start.arrivalAlarm { _ = await updateFromDevice(current, movedBy: "extension") }
        let arrivalAlarmStops = ride.arrivalAlarmStops
        let rang = ride.arrivalAlarmRangStops

        let now = now()
        let stops = ArrivalAlarmHelpers.stops(route: route, chosen: chosen ?? arrivalAlarmStops, now: now)
            // A stop that already rang isn't rung again.
            .filter { !rang.contains($0) }
            .map { ArrivalAlarm.Stop(train: $0, fireDate: ArrivalAlarmHelpers.fireDate(route: route, train: $0, leadMinutes: leadMinutes)) }
            // A stop too close to ring before still leaves the later ones.
            .filter { $0.fireDate > now }
        if stops.isEmpty { return .tooLate }

        var authorization = await device.authorization()
        if authorization == .notDetermined {
            // RN let the rejection reach the screen, which showed nothing; failing shows the error alert.
            guard let requested = try? await device.requestAuthorization() else { return .failed }
            authorization = requested
        }
        guard authorization == .authorized else { return .denied }

        // A new id even when only the lead time or the stops change, so a push for the old setting can't move it.
        let sound = selectedSound()
        var alarm = ArrivalAlarm(rideId: rideId, alarmId: createAlarmId(), leadMinutes: leadMinutes, stops: stops, sound: sound)

        do {
            alarm.stops = try await schedule(alarm, route: route)
        } catch {
            return .failed
        }

        ride.arrivalAlarm = alarm
        ride.arrivalAlarmStops = chosen ?? arrivalAlarmStops
        ride.pendingArrivalAlarmRemoval = nil
        track(
            "arrival_alarm_enabled",
            [
                "lead_minutes": leadMinutes, "stop_count": stops.count, "sound": sound,
                "has_transfer_stop": stops.contains { $0.train < route.trains.count - 1 },
            ]
        )

        // The extension can only move the alarm through a notification the rider allows.
        let granted = await requestNotificationPermission()
        // Not awaited: the alarm already rings without the server, it just won't follow delays yet.
        inBackground { await $0.syncWithServer() }

        return granted ? .enabled : .enabledWithoutUpdates
    }

    /// Checks or unchecks a stop, and moves the alarm to the new stops when it's on
    public func toggleStop(train: Int) async -> EnableArrivalAlarmResult? {
        let state = ride
        guard let route = state.route else { return nil }

        let current = ArrivalAlarmHelpers.stops(route: route, chosen: state.arrivalAlarmStops, now: now())
        // The alarm keeps at least one stop that can still ring; turning it off is its own button.
        guard let chosen = ArrivalAlarmHelpers.toggle(current, train: train),
            chosen.contains(where: { !state.arrivalAlarmRangStops.contains($0) })
        else { return nil }

        // Checking a stop that's too close to ring before leaves the alarm as it is.
        let adding = !current.contains(train)
        if let alarm = state.arrivalAlarm, adding,
            ArrivalAlarmHelpers.fireDate(route: route, train: train, leadMinutes: alarm.leadMinutes) <= now()
        {
            return .tooLate
        }

        guard let alarm = state.arrivalAlarm else {
            ride.arrivalAlarmStops = chosen
            return nil
        }

        return await enable(leadMinutes: alarm.leadMinutes, chosen: chosen)
    }

    /// Gives the alarm the sound picked in Settings, keeping its schedule
    public func applySound() async -> EnableArrivalAlarmResult? {
        let previous = soundUpdates
        let update = Task { @MainActor in
            await previous?.value
            return await self.applySoundNow()
        }
        soundUpdates = Task { _ = await update.value }
        return await update.value
    }

    private func applySoundNow() async -> EnableArrivalAlarmResult? {
        guard let alarm = ride.arrivalAlarm else { return nil }
        let sound = selectedSound()
        if (alarm.sound ?? ArrivalAlarmSound.default.rawValue) == sound { return nil }
        let updated = await device.updateSound(rideId: alarm.rideId, alarmId: alarm.alarmId, sound: sound)
        guard var current = ride.arrivalAlarm, current.alarmId == alarm.alarmId else { return nil }
        guard updated else { return .failed }
        current.sound = sound
        ride.arrivalAlarm = current
        return .enabled
    }

    public func disable() async {
        let rideId = ride.id
        guard let alarm = ride.arrivalAlarm else { return }

        ride.arrivalAlarm = nil
        track("arrival_alarm_disabled", ["lead_minutes": alarm.leadMinutes])
        await device.cancel()

        // Retried on the next foreground, since the server would otherwise keep pushing moves for a gone alarm.
        if let rideId, !rideId.isEmpty, !(await server.removeRideAlarm(rideId: rideId)) {
            ride.pendingArrivalAlarmRemoval = rideId
        }
    }

    private func retryRemoval(_ pendingRideId: String, rideId: String?) async {
        // An ended ride took its server-side alarm with it.
        if pendingRideId == rideId, !(await server.removeRideAlarm(rideId: pendingRideId)) { return }

        if ride.pendingArrivalAlarmRemoval == pendingRideId {
            ride.pendingArrivalAlarmRemoval = nil
        }
    }

    /// Hands the alarm to the server, which pushes new times whenever the delay changes, and applies the times it
    /// answers with.
    public func syncWithServer() async {
        let state = ride
        let rang = state.arrivalAlarmRangStops
        let pending = state.arrivalAlarm?.stops.filter { !rang.contains($0.train) && $0.fireDate > now() } ?? []
        guard let rideId = state.id, state.route != nil, let alarm = state.arrivalAlarm, alarm.rideId == rideId,
            !pending.isEmpty
        else { return }

        guard let token = try? await devicePushToken() else { return }

        let request = SetRideAlarmRequest(
            rideId: rideId, token: token, alarmId: alarm.alarmId, leadMinutes: alarm.leadMinutes,
            stops: pending.map(\.train), locale: locale()
        )
        guard let stops = await server.setRideAlarm(request) else { return }

        // The rider changed or turned off the alarm while the request was in flight.
        guard let current = ride.arrivalAlarm, current.alarmId == alarm.alarmId else { return }

        let moved = stops.contains { stop in
            guard let own = current.stops.first(where: { $0.train == stop.train }) else { return false }
            return !rang.contains(stop.train) && abs(stop.fireDate.timeIntervalSince(own.fireDate)) >= Self.minimumMove
        }
        guard moved else { return }

        // Moved like a push, which leaves the stops that rang while the request was in flight.
        let fireDates = Dictionary(stops.map { ($0.train, $0.fireDate) }, uniquingKeysWith: { _, last in last })
        if await device.move(rideId: rideId, alarmId: current.alarmId, fireDates: fireDates) {
            _ = await updateFromDevice(current, movedBy: "app")
        }
    }

    /// Updates the alarm with what the device has: the stops a push moved, the ones that rang, and the ones that won't
    /// ring. False when the device doesn't have the alarm.
    private func updateFromDevice(_ alarm: ArrivalAlarm, movedBy: String) async -> Bool {
        guard let native = await device.current(), native.alarmId == alarm.alarmId else { return false }

        var rang = ride.arrivalAlarmRangStops
        var moved = false
        var missed = false
        var newlyRang = false
        let stops = alarm.stops.flatMap { stop -> [ArrivalAlarm.Stop] in
            guard !rang.contains(stop.train), let own = native.stops.first(where: { $0.train == stop.train }) else {
                return [stop]
            }

            switch own.status {
            case .rang:
                track("arrival_alarm_rang", ["lead_minutes": alarm.leadMinutes])
                rang.append(stop.train)
                newlyRang = true
                return [ArrivalAlarm.Stop(train: stop.train, fireDate: own.fireDate)]
            case .missed:
                // It didn't ring, so it isn't counted as rang, but the alarm no longer has it.
                track("arrival_alarm_missed", ["lead_minutes": alarm.leadMinutes])
                missed = true
                return []
            case .unknown:
                return [stop]
            case .scheduled:
                if own.fireDate == stop.fireDate { return [stop] }
                moved = true
                return [ArrivalAlarm.Stop(train: stop.train, fireDate: own.fireDate)]
            }
        }

        if moved { track("arrival_alarm_rescheduled", ["source": movedBy]) }

        // The rider changed the alarm in the meantime, but what rang still did.
        if ride.arrivalAlarm?.alarmId != alarm.alarmId {
            ride.arrivalAlarmRangStops = rang
            return true
        }

        // Off once no stop is left to ring.
        let done = stops.allSatisfy { rang.contains($0.train) }
        var updated = alarm
        updated.stops = stops
        updated.sound = native.sound ?? alarm.sound
        ride.arrivalAlarm = done ? nil : updated
        ride.arrivalAlarmRangStops = rang
        // A stop gone without ringing, like after alarms were turned off in Settings, stays in the device's saved alarm,
        // which the Live Activity reads to show the alarm is set. Clear it, unless a stop just rang: "rang" includes
        // ringing right now, and clearing the saved alarm stops it.
        if done && missed && !newlyRang { await device.cancel() }
        return true
    }

    /// Catches up with what happened to the alarm while the app wasn't running. Call at launch and whenever the app
    /// comes to the foreground.
    public func refresh() async {
        let state = ride
        if let pending = state.pendingArrivalAlarmRemoval {
            inBackground { await $0.retryRemoval(pending, rideId: state.id) }
        }
        guard let alarm = state.arrivalAlarm else {
            // Reading the alarm also cancels any AlarmKit alarm left behind by a change that lost, like an extension
            // killed while moving it as the rider turned it off.
            inBackground { _ = await $0.device.current() }
            return
        }

        // The ride ended without the app noticing.
        if alarm.rideId != state.id {
            ride.arrivalAlarm = nil
            await device.cancel()
            return
        }

        if !(await updateFromDevice(alarm, movedBy: "extension")) {
            ride.arrivalAlarm = nil
            return
        }

        _ = await applySound()

        // Covers any push the extension missed.
        inBackground { await $0.syncWithServer() }
    }

    /// Dev builds only: rings a sample transfer alarm, then a destination one, without a ride. Replaces any ride alarm.
    public func scheduleTestAlarm(seconds: Int) async {
        var authorization = await device.authorization()
        if authorization == .notDetermined {
            authorization = (try? await device.requestAuthorization()) ?? .notDetermined
        }
        guard authorization == .authorized else { return }

        let now = now()
        _ = try? await device.schedule(
            ArrivalAlarmScheduleRequest(
                rideId: "dev-test", alarmId: createAlarmId(), stopText: texts.stopText(), sound: selectedSound(),
                stops: [
                    .init(
                        train: 0, title: texts.stopTitle(stationId: 3700, isTransfer: true),
                        fireDate: now.addingTimeInterval(TimeInterval(seconds))
                    ),
                    .init(
                        train: 1, title: texts.stopTitle(stationId: 4600, isTransfer: false),
                        fireDate: now.addingTimeInterval(TimeInterval(seconds * 4))
                    ),
                ]
            )
        )
    }

    private func inBackground(_ work: @escaping @MainActor (ArrivalAlarms) async -> Void) {
        let id = UUID()
        background[id] = Task { [weak self] in
            guard let self else { return }
            await work(self)
            self.background[id] = nil
        }
    }

    /// Waits for the work the model started without waiting, for tests
    func settle() async {
        while let task = background.values.first {
            await task.value
        }
    }
}
