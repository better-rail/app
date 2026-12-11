import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

final class AlarmTestClock: Sendable {
    private let date: Mutex<Date>

    init(_ date: Date) {
        self.date = Mutex(date)
    }

    var now: Date { date.withLock { $0 } }

    func advance(by interval: TimeInterval) {
        date.withLock { $0 += interval }
    }
}

/// Holds whoever waits on it until it's released
actor AlarmGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

/// AlarmKit for one app: both the app and the extension see the same alarms.
final class FakeAlarmSystem: ArrivalAlarmSystem {
    struct State {
        var alarms: [UUID: SystemAlarmState] = [:]
        var authorization = ArrivalAlarmAuthorization.authorized
        var scheduled: [SystemAlarmRequest] = []
    }

    let state = Mutex(State())
    /// Runs inside `schedule`, before the alarm is set: between a change's claim and its save
    private let hook = Mutex<(@Sendable (SystemAlarmRequest) async -> Void)?>(nil)

    var ids: Set<UUID> { state.withLock { Set($0.alarms.keys) } }

    /// `hook` runs on the next schedule only
    func onNextSchedule(_ hook: @escaping @Sendable (SystemAlarmRequest) async -> Void) {
        self.hook.withLock { $0 = hook }
    }

    var authorization: ArrivalAlarmAuthorization { state.withLock { $0.authorization } }

    func requestAuthorization() async throws -> ArrivalAlarmAuthorization { authorization }

    func alarms() -> [UUID: SystemAlarmState]? { state.withLock { $0.alarms } }

    func schedule(_ alarm: SystemAlarmRequest) async throws {
        let hook = self.hook.withLock { hook in
            defer { hook = nil }
            return hook
        }
        await hook?(alarm)
        state.withLock {
            $0.alarms[alarm.id] = .waiting
            $0.scheduled.append(alarm)
        }
    }

    func cancel(id: UUID) {
        _ = state.withLock { $0.alarms.removeValue(forKey: id) }
    }
}

struct ArrivalAlarmSchedulerTests {
    let temp: TempAlarmStore
    let clock = AlarmTestClock(Date(timeIntervalSince1970: 1_797_140_000))
    let system = FakeAlarmSystem()
    let rideAlarmId = UUID()

    init() throws {
        temp = try TempAlarmStore()
    }

    /// The app's or the extension's scheduler: its own store on the shared container, the shared AlarmKit
    func scheduler() -> ArrivalAlarmScheduler {
        let clock = clock
        return ArrivalAlarmScheduler(store: temp.store(), system: system, now: { clock.now })
    }

    func alarm(minutes: [Double] = [10, 30]) -> ArrivalAlarmState {
        ArrivalAlarmState(
            rideId: "ride-1", alarmId: rideAlarmId, stopText: "Stop",
            stops: minutes.enumerated().map { train, minutes in
                ArrivalAlarmStop(train: train, title: "Stop \(train)", fireDate: clock.now.addingTimeInterval(minutes * 60))
            },
            sound: "default"
        )
    }

    func record() throws -> ArrivalAlarmRecord {
        try temp.store().update { $0 }
    }

    @Test func scheduleSavesTheAlarmsItSet() async throws {
        defer { temp.remove() }
        var state = alarm(minutes: [-5, 30])

        let scheduled = try await scheduler().schedule(state)

        let saved = try record()
        #expect(saved.state == scheduled)
        #expect(saved.pending.isEmpty)
        #expect(Set(saved.systemAlarmIds) == system.ids)
        #expect(saved.systemAlarmIds.count == 2)
        // A date in the past rings right away
        state.stops[0].fireDate = clock.now.addingTimeInterval(5)
        #expect(scheduled.stops.map(\.fireDate) == state.stops.map(\.fireDate))
    }

    @Test func cancellingWhileTheAlarmIsBeingScheduledWins() async throws {
        defer { temp.remove() }
        let app = scheduler()
        let ext = scheduler()
        system.onNextSchedule { _ in ext.cancel() }

        await #expect(throws: ArrivalAlarmScheduler.ScheduleError.superseded) { try await app.schedule(alarm()) }

        #expect(system.ids.isEmpty)
        #expect(try record().state == nil)
        #expect(try record().pending.isEmpty)
    }

    @Test func theLatestScheduleWinsOverAnOlderOneThatFinishesLater() async throws {
        defer { temp.remove() }
        let app = scheduler()
        let newer = alarm(minutes: [20])
        let winner = Mutex<ArrivalAlarmState?>(nil)
        system.onNextSchedule { _ in
            let saved = try? await app.schedule(newer)
            winner.withLock { $0 = saved }
        }

        await #expect(throws: ArrivalAlarmScheduler.ScheduleError.superseded) { try await app.schedule(alarm()) }

        let saved = try #require(winner.withLock { $0 })
        #expect(try record().state == saved)
        #expect(system.ids == Set(saved.stops.compactMap(\.systemAlarmId)))
    }

    @Test func theAppAndTheExtensionMovingForTheSamePushLeaveOneSetOfAlarms() async throws {
        defer { temp.remove() }
        let app = scheduler()
        let ext = scheduler()
        try await app.schedule(alarm())
        let push = ArrivalAlarmPush(
            rideId: "ride-1", alarmId: rideAlarmId,
            fireDates: [0: clock.now.addingTimeInterval(14 * 60), 1: clock.now.addingTimeInterval(34 * 60)]
        )
        // The extension moves the alarm while the app's move is scheduling
        let extensionMoved = Mutex(false)
        system.onNextSchedule { _ in
            let moved = await ext.move(push)
            extensionMoved.withLock { $0 = moved }
        }

        #expect(await app.move(push))

        #expect(extensionMoved.withLock { $0 })
        let saved = try record()
        #expect(saved.pending.isEmpty)
        #expect(saved.revision == 2)
        #expect(saved.state?.stops.map { push.fireDates[$0.train] == $0.fireDate } == [true, true])
        #expect(system.ids == Set(saved.systemAlarmIds))
        #expect(system.ids.count == 2)
    }

    @Test func theAlarmsOfAChangeThatDiedAreCancelledOnceItsClaimLapses() async throws {
        defer { temp.remove() }
        let app = scheduler()
        let scheduled = try await app.schedule(alarm())

        // An extension claimed and scheduled an alarm, then was killed before saving it
        let orphan = UUID()
        try temp.store().update { record in
            record.pending.append(PendingSystemAlarm(id: orphan, revision: record.revision, claimedAt: clock.now))
        }
        system.state.withLock { $0.alarms[orphan] = .waiting }

        #expect(try app.current()?.state == scheduled)
        #expect(system.ids.contains(orphan))

        clock.advance(by: PendingSystemAlarm.lifetime)
        let current = try #require(try app.current())

        #expect(!system.ids.contains(orphan))
        #expect(system.ids == Set(scheduled.stops.compactMap(\.systemAlarmId)))
        #expect(current.statuses == [0: .scheduled, 1: .scheduled])
        #expect(try record().pending.isEmpty)
    }

    @Test func aStopThatRangStaysPutWhenAPushMovesTheAlarm() async throws {
        defer { temp.remove() }
        let app = scheduler()
        let scheduled = try await app.schedule(alarm())
        // The transfer's alarm rang and was stopped, so AlarmKit dropped it
        clock.advance(by: 11 * 60)
        system.cancel(id: try #require(scheduled.stops[0].systemAlarmId))
        #expect(try app.current()?.statuses == [0: .rang, 1: .scheduled])

        let push = ArrivalAlarmPush(
            rideId: "ride-1", alarmId: rideAlarmId,
            fireDates: [0: clock.now.addingTimeInterval(5 * 60), 1: clock.now.addingTimeInterval(25 * 60)]
        )
        #expect(await app.move(push))

        let moved = try #require(app.load())
        #expect(moved.stops[0] == scheduled.stops[0])
        #expect(moved.stops[1].fireDate == push.fireDates[1])
        #expect(moved.stops[1].systemAlarmId != scheduled.stops[1].systemAlarmId)
    }

    @Test func aSoundChangeReschedulesTheSameTimes() async throws {
        defer { temp.remove() }
        let app = scheduler()
        let scheduled = try await app.schedule(alarm())

        #expect(await app.update(rideId: "ride-1", alarmId: rideAlarmId, sound: "morning"))

        let updated = try #require(app.load())
        #expect(updated.sound == "morning")
        #expect(updated.stops.map(\.fireDate) == scheduled.stops.map(\.fireDate))
        #expect(system.ids == Set(updated.stops.compactMap(\.systemAlarmId)))
        #expect(system.state.withLock { $0.scheduled.suffix(2).map(\.sound) } == ["morning", "morning"])
        // A push for an alarm the rider replaced is done with, but a sound change for it failed
        #expect(await app.move(ArrivalAlarmPush(rideId: "ride-1", alarmId: UUID(), fireDates: [:])))
        #expect(!(await app.update(rideId: "ride-1", alarmId: UUID(), sound: "road")))
    }

    @Test func stopsAreMissedOnceAlarmsAreTurnedOff() async throws {
        defer { temp.remove() }
        let app = scheduler()
        try await app.schedule(alarm())

        system.state.withLock { $0.authorization = .denied }
        #expect(try app.current()?.statuses == [0: .missed, 1: .missed])
        // Nothing can move without the permission
        let push = ArrivalAlarmPush(rideId: "ride-1", alarmId: rideAlarmId, fireDates: [1: clock.now.addingTimeInterval(40 * 60)])
        #expect(!(await app.move(push)))
    }

    @Test func anUnreadableRecordCancelsEveryAlarm() async throws {
        defer { temp.remove() }
        let app = scheduler()
        try await app.schedule(alarm())
        try Data("not json".utf8).write(to: temp.file)

        #expect(try app.current() == nil)

        #expect(system.ids.isEmpty)
        #expect(try record().state == nil)
    }

    @Test func aStoreThatCantBeOpenedIsUnavailableNotEmpty() async throws {
        defer { temp.remove() }
        let missing = ArrivalAlarmScheduler(
            store: ArrivalAlarmStore(directory: temp.directory.appending(path: "missing")), system: system
        )

        #expect(throws: ArrivalAlarmStore.StoreError.unavailable) { try missing.current() }
        let device = SchedulerArrivalAlarmDevice(scheduler: missing)
        await #expect(throws: ArrivalAlarmDeviceError.unavailable) { try await device.current() }
    }

    @Test(.timeLimit(.minutes(1))) func schedulingDoesntWaitForTheLiveActivityRedraw() async throws {
        defer { temp.remove() }
        let redraw = AlarmGate()
        let device = SchedulerArrivalAlarmDevice(scheduler: scheduler(), alarmChanged: { _ in await redraw.wait() })

        let stops = try await device.schedule(
            ArrivalAlarmScheduleRequest(
                rideId: "ride-1", alarmId: rideAlarmId.uuidString.lowercased(), stopText: "Stop", sound: "default",
                stops: [.init(train: 0, title: "Stop 0", fireDate: clock.now.addingTimeInterval(600))]
            )
        )

        #expect(stops.map(\.train) == [0])
        await redraw.release()
    }

    @Test func decodesTheAlarmPushTheServerSends() throws {
        let payload = try #require(JSONSerialization.jsonObject(with: Fixture.data("arrival-alarm-push")) as? [AnyHashable: Any])

        let push = try #require(ArrivalAlarmPush(userInfo: payload))

        #expect(push.rideId == "ride-1")
        #expect(push.alarmId == UUID(uuidString: "6F9619FF-8B86-4D11-B42D-00C04FC964FF"))
        #expect(push.fireDates == [0: Date(timeIntervalSince1970: 1_797_141_180), 1: Date(timeIntervalSince1970: 1_797_143_280)])
        #expect(push.failedBody == "Your arrival time changed. Open Better Rail to update the arrival alarm.")
        // Any other push isn't one
        #expect(ArrivalAlarmPush(userInfo: ["aps": payload["aps"] as Any]) == nil)
    }
}
