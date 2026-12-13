import Foundation
import Testing

@testable import BetterRailKit

/// The station alerts and Delay Notifications lists (`settings.test.ts`) and their server sync
/// (`push-subscription-sync.ts`).
@MainActor
struct PushSubscriptionsTests {
    @Test func stationAlertsAddNarrowToLinesAndDaysAndRemove() {
        var alerts: [StationAlert] = []
        alerts.setStationAlert("3700")
        alerts.setStationAlert("3500", lineIds: ["1", "2"])
        #expect(alerts == [StationAlert(stationId: "3700"), StationAlert(stationId: "3500", lineIds: ["1", "2"])])

        // Changing one choice keeps the other and the station's place; an empty set means every one
        alerts.setStationAlert("3700", dayTypes: [.night, .night])
        alerts.setStationAlert("3700", lineIds: ["7"])
        alerts.setStationAlert("3500", lineIds: [])
        #expect(
            alerts == [
                StationAlert(stationId: "3700", lineIds: ["7"], dayTypes: [.night]), StationAlert(stationId: "3500"),
            ])
        alerts.setStationAlert("3700", lineIds: .some(nil))
        #expect(alerts.alert(for: "3700") == StationAlert(stationId: "3700", dayTypes: [.night]))

        alerts.removeStationAlert("3700")
        #expect(alerts == [StationAlert(stationId: "3500")])
    }

    @Test func storedStationAlertsDropAnythingMalformed() {
        let json = """
            [{"stationId":"3700","lineIds":[],"dayTypes":["night","sometime"]},{"lineIds":null},"junk",
             {"stationId":"3700","lineIds":["1"]},{"stationId":"3500","lineIds":["1","1"]}]
            """
        #expect(
            PushSubscriptionLists.stationAlerts(fromJSON: Data(json.utf8)) == [
                StationAlert(stationId: "3700", dayTypes: [.night]), StationAlert(stationId: "3500", lineIds: ["1"]),
            ])
        #expect(PushSubscriptionLists.stationAlerts(fromJSON: nil).isEmpty)
    }

    @Test func aStationAlertSendsNullForEveryLine() throws {
        let data = try APIClient.makeEncoder().encode(StationAlert(stationId: "3700"))
        #expect(String(decoding: data, as: UTF8.self) == #"{"dayTypes":null,"lineIds":null,"stationId":"3700"}"#)
    }

    let guard230 = DelayGuard(
        trainNumber: 230, originStationId: "3500", destinationStationId: "5900", departureTime: "08:30",
        thresholdMinutes: 3)

    @Test func delayGuardsAddChangeRemoveAndPersist() {
        var guards: [DelayGuard] = []
        var later = guard230
        later.trainNumber = 232
        later.departureTime = "09:00"
        var stricter = guard230
        stricter.thresholdMinutes = 5
        guards.setDelayGuard(guard230)
        guards.setDelayGuard(later)
        guards.setDelayGuard(stricter)
        #expect(guards == [stricter, later])
        #expect(PushSubscriptionLists.delayGuards(fromJSON: PushSubscriptionLists.json(guards)) == guards)
        #expect(guards.delayGuard(trainNumber: 232, originStationId: "3500") == later)

        guards.removeDelayGuard(key: "230@3500")
        #expect(guards == [later])

        let json = """
            [{"trainNumber":230,"originStationId":"3500","destinationStationId":"5900","departureTime":"08:30",
              "thresholdMinutes":99},{"trainNumber":"x"},
             {"trainNumber":230,"originStationId":"3500","destinationStationId":"5900","departureTime":"08:30",
              "thresholdMinutes":3}]
            """
        #expect(PushSubscriptionLists.delayGuards(fromJSON: Data(json.utf8)) == [guard230])
    }

    @Test func theListsSurviveTheSettingsStoreAndAResetKeepsTheTokens() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "push-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "push-tests-\(UUID().uuidString)"
        let standardSuite = "push-tests-standard-\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            UserDefaults(suiteName: standardSuite)?.removePersistentDomain(forName: standardSuite)
        }
        func store() -> SettingsStore {
            SettingsStore(
                defaults: UserDefaults(suiteName: suite)!, standardDefaults: UserDefaults(suiteName: standardSuite)!,
                directory: directory)
        }

        let first = store()
        await first.load()
        try first.update {
            $0.stationAlerts.setStationAlert("3700", lineIds: ["1"], dayTypes: [.weekday])
            $0.stationAlertsToken = "device-token-1234567890"
            $0.delayGuards.setDelayGuard(guard230)
        }
        #expect(first.editedKeys().isEmpty)

        let second = store()
        await second.load()
        #expect(second.settings.stationAlerts == [StationAlert(stationId: "3700", lineIds: ["1"], dayTypes: [.weekday])])
        #expect(second.settings.stationAlertsToken == "device-token-1234567890")
        #expect(second.settings.delayGuards == [guard230])

        try await second.reset()
        #expect(second.settings.stationAlerts.isEmpty)
        #expect(second.settings.delayGuards.isEmpty)
        #expect(second.settings.stationAlertsToken == "device-token-1234567890")
    }

    @Test func tappedAlertsReadTheirPayloads() {
        #expect(
            StationAlertPayload(userInfo: ["type": "station-alert", "stationId": "3700", "aps": [:]])
                == StationAlertPayload(stationId: "3700"))
        #expect(StationAlertPayload(userInfo: ["type": "delay-guard", "stationId": "3700"]) == nil)
        #expect(
            DelayGuardPayload(userInfo: [
                "type": "delay-guard", "trainNumber": "230", "originStationId": "3500", "destinationStationId": "5900",
            ]) == DelayGuardPayload(trainNumber: "230", originStationId: "3500", destinationStationId: "5900"))
        #expect(DelayGuardPayload(userInfo: ["type": "delay-guard", "originStationId": "3500"]) == nil)
    }
}

/// The sync engine against a fake server
@MainActor
struct PushSubscriptionSyncTests {
    @MainActor final class Fake {
        var items = ["3700"]
        var registered: String?
        var permission = PushPermission.granted
        var token = "token-b"
        var tokenError: (any Error)?
        var subscribeError: (any Error)?
        var calls: [String] = []
        var reports: [String] = []
    }

    func makeSync(_ fake: Fake) -> PushSubscriptionSync {
        PushSubscriptionSync(
            spec: .init(
                name: "station_alerts", hasItems: { !fake.items.isEmpty }, registeredToken: { fake.registered },
                setRegisteredToken: { fake.registered = $0 },
                subscribe: { device in
                    if let error = fake.subscribeError { throw error }
                    fake.calls.append("PUT \(device.token) \(device.locale.rawValue) \(fake.items)")
                },
                unsubscribe: { fake.calls.append("DELETE \($0)") }),
            device: .init(
                permission: { fake.permission },
                token: {
                    if let error = fake.tokenError { throw error }
                    return fake.token
                },
                locale: { .hebrew }, report: { _, name, step in fake.reports.append("\(name):\(step)") },
                // Retries never fire in the tests
                sleep: { _ in try await Task.sleep(for: .seconds(3600)) }))
    }

    @Test func aListGoesUpUnderTheTokenAndAnOldTokenIsDropped() async {
        let fake = Fake()
        fake.registered = "token-a"
        let sync = makeSync(fake)
        #expect(await sync.sync())
        #expect(fake.calls == ["PUT token-b he [\"3700\"]", "DELETE token-a"])
        #expect(fake.registered == "token-b")
        #expect(sync.status == .ok)
    }

    @Test func anEmptiedListOrARevokedPermissionDropsTheSubscription() async {
        let fake = Fake()
        fake.registered = "token-a"
        fake.items = []
        let sync = makeSync(fake)
        #expect(await sync.sync())
        #expect(fake.calls == ["DELETE token-a"])
        #expect(fake.registered == nil)

        fake.items = ["3700"]
        fake.registered = "token-b"
        fake.permission = .denied
        #expect(await sync.sync())
        #expect(fake.calls == ["DELETE token-a", "DELETE token-b"])
        #expect(sync.status == .noPermission)
    }

    @Test func nothingHeldAndNothingWantedSendsNothing() async {
        let fake = Fake()
        fake.items = []
        let sync = makeSync(fake)
        #expect(!sync.isWanted)
        #expect(await sync.sync())
        #expect(fake.calls.isEmpty)
    }

    @Test func offlineServerTroubleAndRefusalsAreToldApart() async {
        let fake = Fake()
        let sync = makeSync(fake)

        fake.subscribeError = APIError.transport(URLError(.notConnectedToInternet))
        #expect(await !sync.sync())
        #expect(sync.status == .offline)
        #expect(sync.needsRetry)
        #expect(fake.reports.isEmpty)

        fake.subscribeError = APIError.httpStatus(503, body: Data())
        #expect(await !sync.sync())
        #expect(sync.status == .failed)
        #expect(fake.reports.isEmpty)

        fake.subscribeError = APIError.httpStatus(400, body: Data())
        #expect(await !sync.sync())
        #expect(fake.reports == ["station_alerts:sync"])

        fake.subscribeError = nil
        fake.tokenError = URLError(.timedOut)
        #expect(await !sync.sync())
        #expect(fake.reports == ["station_alerts:sync", "station_alerts:push_token"])

        fake.tokenError = nil
        #expect(await sync.sync())
        #expect(sync.status == .ok)
        #expect(!sync.needsRetry)
        #expect(sync.retryDelay == PushSubscriptionSync.retryFirst)
    }
}
