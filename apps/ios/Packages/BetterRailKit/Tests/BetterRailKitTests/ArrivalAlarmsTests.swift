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
    func current() async -> DeviceArrivalAlarm? { alarm }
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
