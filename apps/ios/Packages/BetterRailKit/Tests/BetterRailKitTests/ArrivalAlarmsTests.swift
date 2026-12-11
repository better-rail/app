import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

@MainActor
final class AlarmTestRideStore: ArrivalAlarmRideStore {
    var arrivalAlarmRide: ArrivalAlarmRideState

    init(_ state: ArrivalAlarmRideState) {
        arrivalAlarmRide = state
    }
}

/// The native module as `arrival-alarm.test.ts` mocks it
final class StubAlarmDevice: ArrivalAlarmDevice {
    let alarm: DeviceArrivalAlarm
    let soundUpdates = Mutex<[[String]]>([])
    let schedules = Mutex(0)

    init(alarm: DeviceArrivalAlarm) {
        self.alarm = alarm
    }

    func authorization() async -> ArrivalAlarmAuthorization { .authorized }
    func requestAuthorization() async throws -> ArrivalAlarmAuthorization { .authorized }

    func schedule(_ alarm: ArrivalAlarmScheduleRequest) async throws -> [ArrivalAlarm.Stop] {
        // A sound change must preserve the native schedule
        schedules.withLock { $0 += 1 }
        throw ArrivalAlarmDeviceError.invalid
    }

    func updateSound(rideId: String, alarmId: String, sound: String) async -> Bool {
        soundUpdates.withLock { $0.append([rideId, alarmId, sound]) }
        return true
    }

    func move(rideId: String, alarmId: String, fireDates: [Int: Date]) async -> Bool { false }
    func cancel() async {}
    func current() async throws(ArrivalAlarmDeviceError) -> DeviceArrivalAlarm? { alarm }
}

private struct NoServer: RideAlarmServer {
    func setRideAlarm(_ request: SetRideAlarmRequest) async -> [ArrivalAlarm.Stop]? { nil }
    func removeRideAlarm(rideId: String) async -> Bool { true }
}

private struct Texts: ArrivalAlarmTexts {
    func stopText() -> String { "Stop" }
    func stopTitle(stationId: Int, isTransfer: Bool) -> String { "\(stationId)" }
}

/// `arrival-alarm.test.ts`
@MainActor
struct ArrivalAlarmsTests {
    let now = Date(timeIntervalSince1970: 1_797_140_000)
    let original: ArrivalAlarm
    let delayed: Date
    let device: StubAlarmDevice
    let rides: AlarmTestRideStore

    init() {
        original = ArrivalAlarm(
            rideId: "ride", alarmId: "same-alarm", leadMinutes: 7, stops: [.init(train: 1, fireDate: now - 60)]
        )
        delayed = now + 600
        device = StubAlarmDevice(
            alarm: DeviceArrivalAlarm(
                rideId: original.rideId, alarmId: original.alarmId, sound: "default",
                stops: [.init(train: 1, fireDate: delayed, status: .scheduled)]
            )
        )
        rides = AlarmTestRideStore(ArrivalAlarmRideState(id: original.rideId, arrivalAlarm: original))
    }

    private func alarms(sound: String) -> ArrivalAlarms {
        let now = now
        return ArrivalAlarms(
            rides: rides, device: device, server: NoServer(), texts: Texts(), selectedSound: { sound }, locale: { "en" },
            requestNotificationPermission: { true }, devicePushToken: { throw ArrivalAlarmDeviceError.invalid },
            now: { now }
        )
    }

    @Test func changingTheSoundTargetsTheExistingNativeAlarmEvenWhenTheCachedFireDateHasPassed() async {
        #expect(await alarms(sound: "morning").applySound() == .enabled)
        #expect(device.soundUpdates.withLock { $0 } == [[original.rideId, original.alarmId, "morning"]])
        #expect(device.schedules.withLock { $0 } == 0)
    }

    @Test func launchReconcilesTheNativeSoundWithThePersistedChoiceAndRetainsADelayReceivedWhileClosed() async {
        // The process may have exited after saving the preference but before native scheduling finished.
        var saved = original
        saved.sound = "morning"
        rides.arrivalAlarmRide.arrivalAlarm = saved
        let model = alarms(sound: "morning")

        await model.refresh()
        await model.settle()

        #expect(device.soundUpdates.withLock { $0 } == [[original.rideId, original.alarmId, "morning"]])
        var expected = original
        expected.sound = "morning"
        expected.stops = [.init(train: 1, fireDate: delayed)]
        #expect(rides.arrivalAlarmRide.arrivalAlarm == expected)
        #expect(device.schedules.withLock { $0 } == 0)
    }
}

/// A device that can hold one schedule, as a slow AlarmKit call, and whose store can be unreadable
final class ScriptedAlarmDevice: ArrivalAlarmDevice {
    let alarm = Mutex<DeviceArrivalAlarm?>(nil)
    let unavailable = Mutex(false)
    private let scheduled = Mutex(0)
    private let gate: AlarmGate?
    private let held: Int

    /// Holds the `held`th schedule (from 0) until `gate` opens
    init(holding held: Int = 0, on gate: AlarmGate? = nil) {
        self.held = held
        self.gate = gate
    }

    func authorization() async -> ArrivalAlarmAuthorization { .authorized }
    func requestAuthorization() async throws -> ArrivalAlarmAuthorization { .authorized }

    func schedule(_ request: ArrivalAlarmScheduleRequest) async throws -> [ArrivalAlarm.Stop] {
        let index = scheduled.withLock { count in
            defer { count += 1 }
            return count
        }
        if index == held { await gate?.wait() }
        let stops = request.stops.map { DeviceArrivalAlarm.Stop(train: $0.train, fireDate: $0.fireDate, status: .scheduled) }
        alarm.withLock {
            $0 = DeviceArrivalAlarm(rideId: request.rideId, alarmId: request.alarmId, sound: request.sound, stops: stops)
        }
        return request.stops.map { ArrivalAlarm.Stop(train: $0.train, fireDate: $0.fireDate) }
    }

    func updateSound(rideId: String, alarmId: String, sound: String) async -> Bool { true }
    func move(rideId: String, alarmId: String, fireDates: [Int: Date]) async -> Bool { false }
    func cancel() async { alarm.withLock { $0 = nil } }

    func current() async throws(ArrivalAlarmDeviceError) -> DeviceArrivalAlarm? {
        if unavailable.withLock({ $0 }) { throw .unavailable }
        return alarm.withLock { $0 }
    }
}

/// Records requests as they reach the server; a DELETE waits for `deletes`, then fails
final class ScriptedAlarmServer: RideAlarmServer {
    let received = Mutex<[String]>([])
    let deletes = AlarmGate()

    func setRideAlarm(_ request: SetRideAlarmRequest) async -> [ArrivalAlarm.Stop]? {
        received.withLock { $0.append("PUT \(request.alarmId)") }
        return nil
    }

    func removeRideAlarm(rideId: String) async -> Bool {
        await deletes.wait()
        received.withLock { $0.append("DELETE \(rideId)") }
        return false
    }
}

/// Overlapping changes: the latest one wins on the device, in the model and on the server
@MainActor
struct ArrivalAlarmOrderTests {
    let now = Date(timeIntervalSince1970: 1_797_140_000)
    let rides: AlarmTestRideStore

    init() {
        let departure = now.addingTimeInterval(10 * 60)
        let train = Train(
            trainNumber: 100, originStationId: 1, destinationStationId: 2, departureTime: departure, departureTimeString: "",
            arrivalTime: departure.addingTimeInterval(30 * 60), arrivalTimeString: "", originPlatform: 1, destinationPlatform: 1
        )
        let route = RouteItem(
            departureTime: train.departureTime, departureTimeString: "", arrivalTime: train.arrivalTime, arrivalTimeString: "",
            trains: [train]
        )
        rides = AlarmTestRideStore(ArrivalAlarmRideState(id: "ride", route: route))
    }

    private func alarms(_ device: ScriptedAlarmDevice, server: any RideAlarmServer = NoServer()) -> ArrivalAlarms {
        let now = now
        return ArrivalAlarms(
            rides: rides, device: device, server: server, texts: Texts(), selectedSound: { "default" }, locale: { "en" },
            requestNotificationPermission: { true }, devicePushToken: { "token" }, now: { now }
        )
    }

    private func waitForIntent(_ model: ArrivalAlarms, _ intent: Int) async {
        while model.intent < intent { await Task.yield() }
    }

    @Test func anOlderAlarmThatFinishesSchedulingLaterDoesntReplaceANewerOne() async {
        let gate = AlarmGate()
        let device = ScriptedAlarmDevice(holding: 0, on: gate)
        let model = alarms(device)

        let older = Task { await model.enable(leadMinutes: 7) }
        await waitForIntent(model, 1)
        let newer = Task { await model.enable(leadMinutes: 5) }
        await waitForIntent(model, 2)
        await gate.release()

        #expect(await older.value == .superseded)
        #expect(await newer.value == .enabled)
        let alarm = rides.arrivalAlarmRide.arrivalAlarm
        #expect(alarm?.leadMinutes == 5)
        #expect(alarm?.alarmId == device.alarm.withLock { $0?.alarmId })
    }

    @Test func turningTheAlarmOffWhileANewOneIsBeingSetLeavesNone() async {
        let gate = AlarmGate()
        let device = ScriptedAlarmDevice(holding: 1, on: gate)
        let model = alarms(device)
        #expect(await model.enable(leadMinutes: 7) == .enabled)

        let changing = Task { await model.enable(leadMinutes: 5) }
        await waitForIntent(model, 2)
        let disabling = Task { await model.disable() }
        await waitForIntent(model, 3)
        await gate.release()
        await disabling.value

        #expect(await changing.value == .superseded)
        #expect(rides.arrivalAlarmRide.arrivalAlarm == nil)
        #expect(device.alarm.withLock { $0 } == nil)
    }

    @Test func aRemovalSentBeforeANewAlarmReachesTheServerFirstAndDoesntComeBack() async {
        let server = ScriptedAlarmServer()
        let model = alarms(ScriptedAlarmDevice(), server: server)
        #expect(await model.enable(leadMinutes: 7) == .enabled)
        await model.settle()
        server.received.withLock { $0 = [] }

        let disabling = Task { await model.disable() }
        while rides.arrivalAlarmRide.arrivalAlarm != nil { await Task.yield() }
        #expect(await model.enable(leadMinutes: 5) == .enabled)
        await server.deletes.release()
        await disabling.value
        await model.settle()

        let alarm = rides.arrivalAlarmRide.arrivalAlarm
        #expect(server.received.withLock { $0 } == ["DELETE ride", "PUT \(alarm?.alarmId ?? "")"])
        // The failed DELETE isn't retried: the new alarm replaced the server's one
        #expect(rides.arrivalAlarmRide.pendingArrivalAlarmRemoval == nil)
    }

    @Test func anAlarmTheDeviceCantReadIsKept() async {
        let device = ScriptedAlarmDevice()
        let model = alarms(device)
        #expect(await model.enable(leadMinutes: 7) == .enabled)
        let alarm = rides.arrivalAlarmRide.arrivalAlarm

        device.unavailable.withLock { $0 = true }
        await model.refresh()

        #expect(alarm != nil)
        #expect(rides.arrivalAlarmRide.arrivalAlarm == alarm)
    }
}
