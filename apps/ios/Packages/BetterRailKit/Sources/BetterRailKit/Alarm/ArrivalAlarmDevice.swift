import Foundation

/// The alarm on the device, as `arrival-alarm-native.ts` hands it to the arrival alarm model. Ids are strings, as the
/// ride keeps them; the device reports its alarm id lowercased.
public protocol ArrivalAlarmDevice: Sendable {
    func authorization() async -> ArrivalAlarmAuthorization
    func requestAuthorization() async throws -> ArrivalAlarmAuthorization
    /// Schedules an alarm for each stop, replacing the current alarm. Returns when each will ring.
    func schedule(_ alarm: ArrivalAlarmScheduleRequest) async throws -> [ArrivalAlarm.Stop]
    func updateSound(rideId: String, alarmId: String, sound: String) async -> Bool
    /// Applies a push's fire dates to the stops that didn't ring yet. False when it couldn't move them.
    func move(rideId: String, alarmId: String, fireDates: [Int: Date]) async -> Bool
    func cancel() async
    /// The alarm as the device has it, which a push may have moved while the app wasn't running, or nil when there's
    /// none. Also cancels any system alarm the stored alarm doesn't point to. Throws `unavailable` when the device can't
    /// say right now.
    func current() async throws(ArrivalAlarmDeviceError) -> DeviceArrivalAlarm?
}

public struct ArrivalAlarmScheduleRequest: Sendable, Equatable {
    public struct Stop: Sendable, Equatable {
        public let train: Int
        public let title: String
        public let fireDate: Date

        public init(train: Int, title: String, fireDate: Date) {
            self.train = train
            self.title = title
            self.fireDate = fireDate
        }
    }

    public let rideId: String
    public let alarmId: String
    public let stopText: String
    /// An `ArrivalAlarmSound` id, `default` included
    public let sound: String
    public let stops: [Stop]

    public init(rideId: String, alarmId: String, stopText: String, sound: String, stops: [Stop]) {
        self.rideId = rideId
        self.alarmId = alarmId
        self.stopText = stopText
        self.sound = sound
        self.stops = stops
    }
}

public struct DeviceArrivalAlarm: Sendable, Equatable {
    public struct Stop: Sendable, Equatable {
        public let train: Int
        public let fireDate: Date
        public let status: ArrivalAlarmStopStatus

        public init(train: Int, fireDate: Date, status: ArrivalAlarmStopStatus) {
            self.train = train
            self.fireDate = fireDate
            self.status = status
        }
    }

    public let rideId: String
    public let alarmId: String
    public let sound: String?
    public let stops: [Stop]

    public init(rideId: String, alarmId: String, sound: String?, stops: [Stop]) {
        self.rideId = rideId
        self.alarmId = alarmId
        self.sound = sound
        self.stops = stops
    }
}

public enum ArrivalAlarmDeviceError: Error, Sendable {
    case invalid
    /// The stored alarm can't be read right now, which doesn't mean there's none
    case unavailable
}

/// The device's alarm through `ArrivalAlarmScheduler`: the arrival alarm methods of `RNBetterRail.swift`.
public struct SchedulerArrivalAlarmDevice: ArrivalAlarmDevice {
    public var scheduler: ArrivalAlarmScheduler
    /// Redraws the ride's Live Activity once its alarm changed (`redrawForArrivalAlarm`). Not awaited, as in RN.
    public var alarmChanged: @Sendable (_ rideId: String?) async -> Void

    public init(scheduler: ArrivalAlarmScheduler, alarmChanged: @escaping @Sendable (_ rideId: String?) async -> Void = { _ in }) {
        self.scheduler = scheduler
        self.alarmChanged = alarmChanged
    }

    public func authorization() async -> ArrivalAlarmAuthorization {
        scheduler.system.authorization
    }

    public func requestAuthorization() async throws -> ArrivalAlarmAuthorization {
        try await scheduler.system.requestAuthorization()
    }

    public func schedule(_ alarm: ArrivalAlarmScheduleRequest) async throws -> [ArrivalAlarm.Stop] {
        guard let alarmId = UUID(uuidString: alarm.alarmId), !alarm.stops.isEmpty else {
            throw ArrivalAlarmDeviceError.invalid
        }
        let state = ArrivalAlarmState(
            rideId: alarm.rideId, alarmId: alarmId, stopText: alarm.stopText,
            stops: alarm.stops.map { ArrivalAlarmStop(train: $0.train, title: $0.title, fireDate: $0.fireDate) },
            sound: alarm.sound
        )
        let scheduled = try await scheduler.schedule(state)
        redraw(scheduled.rideId)
        return scheduled.stops.map { ArrivalAlarm.Stop(train: $0.train, fireDate: $0.fireDate) }
    }

    public func updateSound(rideId: String, alarmId: String, sound: String) async -> Bool {
        guard let id = UUID(uuidString: alarmId) else { return false }
        return await scheduler.update(rideId: rideId, alarmId: id, sound: sound)
    }

    public func move(rideId: String, alarmId: String, fireDates: [Int: Date]) async -> Bool {
        guard let id = UUID(uuidString: alarmId) else { return false }
        let moved = await scheduler.move(ArrivalAlarmPush(rideId: rideId, alarmId: id, fireDates: fireDates))
        if moved { redraw(rideId) }
        return moved
    }

    public func cancel() async {
        let rideId = scheduler.load()?.rideId
        scheduler.cancel()
        redraw(rideId)
    }

    public func current() async throws(ArrivalAlarmDeviceError) -> DeviceArrivalAlarm? {
        let current: ArrivalAlarmCurrent?
        do {
            current = try scheduler.current()
        } catch {
            throw .unavailable
        }
        guard let alarm = current else { return nil }
        return DeviceArrivalAlarm(
            rideId: alarm.state.rideId,
            alarmId: alarm.state.alarmId.uuidString.lowercased(),
            sound: alarm.state.sound ?? ArrivalAlarmSound.default.rawValue,
            stops: alarm.state.stops.map {
                DeviceArrivalAlarm.Stop(train: $0.train, fireDate: $0.fireDate, status: alarm.statuses[$0.train] ?? .unknown)
            }
        )
    }

    private func redraw(_ rideId: String?) {
        let alarmChanged = alarmChanged
        Task { await alarmChanged(rideId) }
    }
}
