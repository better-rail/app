import Foundation

// The ride's arrival alarm on the device (`ArrivalAlarmScheduler` in `targets/notification-service/ArrivalAlarm.swift`),
// used by both the app and the notification service extension. AlarmKit sits behind `ArrivalAlarmSystem`
// (`BetterRailAlarm` implements it), so this protocol is testable on the Mac.
//
// The app and the extension can change the alarm at the same time: an arrival-alarm push reaches both, and the rider
// can turn the alarm off meanwhile. The store is read and saved under a lock both processes share, but scheduling an
// AlarmKit alarm is async and can't hold it. So a change first claims the ids of the alarms it will schedule
// (`pending`), schedules them, and saves only if its claim still stands:
// - The rider's latest schedule or cancel wins (`intent`), so an older schedule that finishes later loses.
// - A move saves only onto the alarm it read (`revision`), and tries again on top of whatever won.
// - A claim lapses after a while, so the alarms of a change that died (a killed extension) don't live on.
// Once a change is saved, every AlarmKit alarm the store doesn't point to or claim is cancelled, including whatever a
// change that lost left behind.

public enum ArrivalAlarmAuthorization: String, Sendable {
    /// Before iOS 26, or an iPhone app running on a Mac
    case unsupported
    case notDetermined
    case denied
    case authorized
}

/// An AlarmKit alarm's state, as far as the scheduler tells them apart
public enum SystemAlarmState: Sendable {
    case alerting
    /// Scheduled, counting down or paused
    case waiting
}

/// One stop's AlarmKit alarm to schedule
public struct SystemAlarmRequest: Sendable, Equatable {
    public let id: UUID
    public let rideId: String
    public let fireDate: Date
    public let title: String
    public let stopText: String
    /// An `ArrivalAlarmSound` id; `ArrivalAlarmSound.fileName(for:)` gives its file
    public let sound: String?
}

/// AlarmKit, for the alarms of this app (`AlarmManager.shared` in `BetterRailAlarm`).
public protocol ArrivalAlarmSystem: Sendable {
    var authorization: ArrivalAlarmAuthorization { get }
    func requestAuthorization() async throws -> ArrivalAlarmAuthorization
    /// The app's alarms, or nil when the system couldn't list them
    func alarms() -> [UUID: SystemAlarmState]?
    /// Schedules (or replaces) the alarm with `alarm.id`
    func schedule(_ alarm: SystemAlarmRequest) async throws
    /// Never fails: an id with no alarm is ignored
    func cancel(id: UUID)
}

/// The stored alarm with what became of each stop's alarm, by train
public struct ArrivalAlarmCurrent: Sendable, Equatable {
    public let state: ArrivalAlarmState
    public let statuses: [Int: ArrivalAlarmStopStatus]
}

public struct ArrivalAlarmScheduler: Sendable {
    public enum ScheduleError: Error, Sendable {
        /// The rider set or turned off the alarm again before this one was saved.
        case superseded
    }

    public var store: ArrivalAlarmStore
    public var system: any ArrivalAlarmSystem
    public var now: @Sendable () -> Date

    public init(store: ArrivalAlarmStore, system: any ArrivalAlarmSystem, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.system = system
        self.now = now
    }

    public func load() -> ArrivalAlarmState? {
        store.load()
    }

    /// Schedules every stop's alarm, replacing the current alarm. A date in the past rings right away, since the rider is
    /// already late.
    @discardableResult
    public func schedule(_ state: ArrivalAlarmState) async throws -> ArrivalAlarmState {
        var state = state
        for index in state.stops.indices {
            state.stops[index].systemAlarmId = UUID()
        }
        let ids = state.stops.compactMap(\.systemAlarmId)

        // A new intent, so this wins over any schedule before it, and loses to any schedule or cancel after.
        try change { record in
            record.intent += 1
            let claimedAt = self.now()
            record.pending += ids.map { PendingSystemAlarm(id: $0, intent: record.intent, claimedAt: claimedAt) }
        }

        do {
            state = try await scheduleStops(of: state, trains: Set(state.stops.map(\.train)))
        } catch {
            release(ids)
            throw error
        }

        guard save(state, claiming: ids) else {
            ids.forEach(system.cancel)
            throw ScheduleError.superseded
        }
        return state
    }

    public func cancel() {
        // Replaces an unreadable record too, so a corrupt file can't keep the rider from setting the alarm again.
        let cancelled: Void? = try? change(replacingUnreadable: true) { record in
            record.intent += 1
            record.state = nil
            record.revision += 1
        }
        // Without the store, every alarm goes: the app sets no others.
        if cancelled == nil {
            system.alarms()?.keys.forEach(system.cancel)
        }
    }

    /// The alarm with what became of each stop's alarm, or nil when there's none. Also cancels the alarms nothing points
    /// to. Throws `unavailable` when the store can't be read right now (ask again later), which isn't "no alarm".
    public func current() throws(ArrivalAlarmStore.StoreError) -> ArrivalAlarmCurrent? {
        for attempt in 1...3 {
            let read: ArrivalAlarmRecord
            do {
                read = try store.update { $0 }
            } catch ArrivalAlarmStore.StoreError.unreadable {
                // Nothing can say which alarms are the rider's, so all go, matching the app showing none.
                cancel()
                return nil
            } catch {
                throw .unavailable
            }
            let snapshot = takeSnapshot()

            let result: (consistent: Bool, state: ArrivalAlarmState?)? = try? change(seeing: snapshot) { record in
                (record.revision == read.revision, record.state)
            }
            // The cleanup couldn't be saved, but the alarm is still there and its alarms still ring.
            guard let result else {
                return read.state.map { ArrivalAlarmCurrent(state: $0, statuses: statuses(of: $0, in: nil)) }
            }
            guard let state = result.state else { return nil }
            if result.consistent {
                return ArrivalAlarmCurrent(state: state, statuses: statuses(of: state, in: snapshot))
            }
            if attempt == 3 {
                return ArrivalAlarmCurrent(state: state, statuses: statuses(of: state, in: nil))
            }
        }
        throw .unavailable
    }

    /// Moves the stops that didn't ring yet to the dates a push asked for. Returns false when it couldn't.
    public func move(_ push: ArrivalAlarmPush) async -> Bool {
        await update(rideId: push.rideId, alarmId: push.alarmId, fireDates: push.fireDates)
    }

    /// Applies changes to the current native schedule, including dates received while this update was in flight.
    public func update(rideId: String, alarmId: UUID, fireDates: [Int: Date] = [:], sound: String? = nil) async -> Bool {
        // The app and the extension both get the push, so a move that lost tries again on top of the one that won.
        for _ in 0..<3 {
            guard let read = try? store.update({ $0 }) else { return false }
            let snapshot = takeSnapshot()

            let step: MoveStep
            do {
                step = try change(seeing: snapshot) { record in
                    record.revision == read.revision
                        ? plan(rideId: rideId, alarmId: alarmId, fireDates: fireDates, sound: sound, in: &record, snapshot: snapshot)
                        : .retry
                }
            } catch {
                return false
            }

            switch step {
            case .done: return true
            case .failed: return false
            case .retry: continue
            case let .move(moved, trains, ids):
                let scheduled: ArrivalAlarmState
                do {
                    scheduled = try await scheduleStops(of: moved, trains: trains)
                } catch {
                    release(ids)
                    return false
                }

                if save(scheduled, claiming: ids) { return true }
                ids.forEach(system.cancel)
            }
        }
        return false
    }

    /// AlarmKit's alarms, listed outside the store's lock.
    /// A stop's alarm is only cancelled after a save replaced it, so the listing is current for a state whose revision
    /// didn't change since.
    private struct Snapshot {
        let isAuthorized: Bool
        /// Nil when AlarmKit couldn't list them
        let alarms: [UUID: SystemAlarmState]?
    }

    private func takeSnapshot() -> Snapshot {
        Snapshot(isAuthorized: system.authorization == .authorized, alarms: system.alarms())
    }

    private enum MoveStep {
        case done
        case failed
        /// The store changed since it was read
        case retry
        /// Schedule `trains` of the moved alarm with the ids claimed for them, then save it if the claim still stands.
        case move(ArrivalAlarmState, trains: Set<Int>, ids: [UUID])
    }

    private func plan(
        rideId: String, alarmId: UUID, fireDates: [Int: Date], sound: String?, in record: inout ArrivalAlarmRecord,
        snapshot: Snapshot
    ) -> MoveStep {
        // The rider turned the alarm off or changed it, so the push is stale.
        guard let state = record.state, state.rideId == rideId, state.alarmId == alarmId else {
            return sound == nil ? .done : .failed
        }
        guard snapshot.isAuthorized else { return .failed }

        let statuses = statuses(of: state, in: snapshot)
        guard !statuses.values.contains(.unknown) else { return .failed }

        let changeSound = sound.map { $0 != (state.sound ?? "default") } ?? false
        var moved = state
        if let sound { moved.sound = sound }
        var trains = Set<Int>()
        for index in moved.stops.indices {
            let stop = moved.stops[index]
            // A stop that already rang stays put, since moving it would ring it again.
            let fireDate = fireDates[stop.train] ?? stop.fireDate
            guard statuses[stop.train] == .scheduled, changeSound || fireDate != stop.fireDate else { continue }
            moved.stops[index].fireDate = fireDate
            moved.stops[index].systemAlarmId = UUID()
            trains.insert(stop.train)
        }
        guard !trains.isEmpty else { return .done }

        let ids = moved.stops.filter { trains.contains($0.train) }.compactMap(\.systemAlarmId)
        let claimedAt = self.now()
        record.pending += ids.map { PendingSystemAlarm(id: $0, revision: record.revision, claimedAt: claimedAt) }
        return .move(moved, trains: trains, ids: ids)
    }

    /// `snapshot` nil for when the listing can't be trusted
    private func statuses(of state: ArrivalAlarmState, in snapshot: Snapshot?) -> [Int: ArrivalAlarmStopStatus] {
        let now = self.now()
        func status(of stop: ArrivalAlarmStop) -> ArrivalAlarmStopStatus {
            guard let snapshot else { return .unknown }
            // Turning alarms off in Settings removes them without ringing.
            guard snapshot.isAuthorized else { return .missed }
            guard let alarms = snapshot.alarms else { return .unknown }

            if let id = stop.systemAlarmId, let alarm = alarms[id] {
                return alarm == .alerting ? .rang : .scheduled
            }
            // A one-shot alarm is removed once it rang and was stopped.
            return stop.systemAlarmId != nil && stop.fireDate <= now ? .rang : .missed
        }

        return Dictionary(state.stops.map { ($0.train, status(of: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// Saves the state if the alarms it schedules are still claimed. False when another change won.
    private func save(_ state: ArrivalAlarmState, claiming ids: [UUID]) -> Bool {
        (try? change { record -> Bool in
            guard record.claims(ids, at: self.now()) else { return false }
            record.pending.removeAll { ids.contains($0.id) }
            record.state = state
            record.revision += 1
            return true
        }) ?? false
    }

    /// Gives up the alarms a schedule or a move claimed but couldn't set.
    private func release(_ ids: [UUID]) {
        _ = try? change { record in
            record.pending.removeAll { ids.contains($0.id) }
        }
    }

    /// Changes the store, then, once it's saved, cancels every alarm it neither points to nor claims: the ones the change
    /// replaced, and any other in `snapshot`, like those of a change that lost. Nothing is cancelled if the save fails.
    /// The snapshot can be older than the change: an id is claimed before its alarm is scheduled, and an id that's
    /// neither stored nor claimed never will be again.
    @discardableResult
    private func change<T>(
        seeing snapshot: Snapshot? = nil, replacingUnreadable: Bool = false, _ body: (inout ArrivalAlarmRecord) throws -> T
    ) throws -> T {
        let snapshot = snapshot ?? takeSnapshot()
        var unreferenced = Set<UUID>()
        let result = try store.update(replacingUnreadable: replacingUnreadable) { record in
            let known = record.systemAlarmIds + record.pending.map(\.id)
            let result = try body(&record)

            let now = self.now()
            let changed = record
            record.pending.removeAll { !$0.stands(in: changed, at: now) }
            let listed = snapshot.alarms.map { Array($0.keys) } ?? []
            unreferenced = Set(known + listed).subtracting(record.systemAlarmIds + record.pending.map(\.id))
            return result
        }

        unreferenced.forEach(system.cancel)
        return result
    }

    /// Schedules a new AlarmKit alarm for each stop in `trains`, with the id it already has. All or none, so a failure
    /// leaves the rider with the current ones.
    private func scheduleStops(of state: ArrivalAlarmState, trains: Set<Int>) async throws -> ArrivalAlarmState {
        var state = state
        var scheduledIds: [UUID] = []

        do {
            for index in state.stops.indices where trains.contains(state.stops[index].train) {
                var stop = state.stops[index]
                guard let systemAlarmId = stop.systemAlarmId else { continue }
                stop.fireDate = max(stop.fireDate, now().addingTimeInterval(5))

                try await system.schedule(
                    SystemAlarmRequest(
                        id: systemAlarmId, rideId: state.rideId, fireDate: stop.fireDate, title: stop.title,
                        stopText: state.stopText, sound: state.sound
                    )
                )
                scheduledIds.append(systemAlarmId)
                state.stops[index] = stop
            }
        } catch {
            scheduledIds.forEach(system.cancel)
            throw error
        }

        return state
    }
}
