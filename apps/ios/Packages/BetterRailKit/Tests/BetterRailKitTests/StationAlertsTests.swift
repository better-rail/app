import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// A station alerts server that records what it is told, and can be made to fail
private final class AlertsBackend: StationAlertsBackend {
    enum Call: Equatable {
        case subscribe(StationAlertSubscription)
        case unsubscribe(String)
    }

    enum Failure { case offline, refused }

    let calls = Mutex<[Call]>([])
    let failure = Mutex<Failure?>(nil)

    private func fail() throws(APIError) {
        switch failure.withLock({ $0 }) {
        case .offline: throw .transport(URLError(.notConnectedToInternet))
        case .refused: throw .httpStatus(400, body: Data())
        case nil: return
        }
    }

    func subscribe(_ subscription: StationAlertSubscription) async throws(APIError) {
        try fail()
        calls.withLock { $0.append(.subscribe(subscription)) }
    }

    func unsubscribe(token: String) async throws(APIError) {
        try fail()
        calls.withLock { $0.append(.unsubscribe(token)) }
    }

    func taken() -> [Call] {
        calls.withLock {
            defer { $0 = [] }
            return $0
        }
    }
}

private final class RecordingTransport: HTTPTransport {
    let requests = Mutex<[URLRequest]>([])
    let status: Int
    let body: Data

    init(status: Int = 200, body: String = #"{"success":true}"#) {
        self.status = status
        self.body = Data(body.utf8)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.withLock { $0.append(request) }
        let url = try #require(request.url)
        return (body, try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
}

private struct NoToken: Error {}

/// The stored model (`models/settings/settings.test.ts`), the lines to choose from (`station-alerts-lines.test.ts`),
/// the endpoints (`station-alerts-api.ts`) and the sync (`push-subscription-sync.ts`)
struct StationAlertsTests {
    private static let token = "a1b2c3d4e5f60718293a4b5c6d7e8f90"

    // MARK: The list

    @Test func addingNarrowingToLinesAndDaysRemoving() {
        var alerts: [StationAlert] = []
        alerts.follow("3700")
        alerts.setLines(["1", "2"], for: "3500")
        #expect(alerts == [StationAlert(stationId: "3700"), StationAlert(stationId: "3500", lineIds: ["1", "2"])])

        // Changing one choice keeps the other and the station's place; an empty set means every one
        alerts.setDays([.night, .night], for: "3700")
        alerts.setLines(["7"], for: "3700")
        alerts.setLines([], for: "3500")
        #expect(
            alerts == [StationAlert(stationId: "3700", lineIds: ["7"], dayTypes: [.night]), StationAlert(stationId: "3500")])
        #expect(alerts.alert(for: "3700")?.dayTypes == [.night])
        #expect(alerts.isFollowing("3500") && !alerts.isFollowing("4600"))

        // Following a station already there keeps its choice
        alerts.follow("3700")
        #expect(alerts.alert(for: "3700")?.lineIds == ["7"])

        alerts.unfollow("3700")
        #expect(alerts == [StationAlert(stationId: "3500")])

        // A station can start out on some of its lines
        alerts.follow("3600", lineIds: ["2"])
        #expect(alerts.alert(for: "3600") == StationAlert(stationId: "3600", lineIds: ["2"]))
    }

    @Test func everyLineCallingAtTheStationOnAnyTimetableInCatalogueOrder() {
        let ids = RailLines.callingOnAnyDay(at: "3700").map(\.id)
        #expect(ids.contains("1"))
        #expect(ids.contains("2"))
        #expect(ids == RailLines.ids.filter(ids.contains))
        #expect(RailLines.callingOnAnyDay(at: "1234").isEmpty)
    }

    @Test func tappingALineNarrowsFromEveryLineGrowsAndFallsBackToEveryLine() {
        let all = ["1", "2", "7"]
        #expect(StationAlert.toggle("2", in: nil, of: all) == ["2"])
        #expect(StationAlert.toggle("7", in: ["2"], of: all) == ["2", "7"])
        #expect(StationAlert.toggle("1", in: ["2", "7"], of: all) == nil)
        #expect(StationAlert.toggle("2", in: ["2"], of: all) == nil)
        #expect(StationAlert.toggle("2", in: ["7", "2"], of: all) == ["7"])
    }

    @Test func theWeekdaysCarryTheNightTrains() {
        // A night-only choice saved before shows as the weekdays
        #expect(StationAlert.isChosen(.weekday, in: [.night]))
        #expect(!StationAlert.isChosen(.weekend, in: [.night]))
        #expect(!StationAlert.isChosen(.weekday, in: nil))
    }

    @Test func dayScheduleMapsAlwaysWeekdaysWithNightAndWeekend() {
        #expect(StationAlertDaySchedule(dayTypes: nil) == .always)
        #expect(StationAlertDaySchedule(dayTypes: []) == .always)
        #expect(StationAlertDaySchedule(dayTypes: [.weekday, .night]) == .weekday)
        #expect(StationAlertDaySchedule(dayTypes: [.weekday]) == .weekday)
        #expect(StationAlertDaySchedule(dayTypes: [.night]) == .weekday)
        #expect(StationAlertDaySchedule(dayTypes: [.weekend]) == .weekend)
        #expect(StationAlertDaySchedule(dayTypes: [.weekday, .weekend]) == .always)
        #expect(StationAlertDaySchedule.always.dayTypes == nil)
        #expect(StationAlertDaySchedule.weekday.dayTypes == [.weekday, .night])
        #expect(StationAlertDaySchedule.weekend.dayTypes == [.weekend])
    }

    @Test func unfollowAllClearsEveryStation() {
        var alerts = [StationAlert(stationId: "3700"), StationAlert(stationId: "3500", lineIds: ["1"])]
        alerts.unfollowAll()
        #expect(alerts.isEmpty)
    }

    @Test func restoringAlertsPreservesFiltersAndOrder() {
        let removed = StationAlert(stationId: "3700", lineIds: ["7"], dayTypes: [.weekday, .night])
        var alerts = [StationAlert(stationId: "3500")]
        alerts.restore(removed, at: 0)
        #expect(alerts == [removed, StationAlert(stationId: "3500")])

        let snapshot = alerts
        alerts.unfollowAll()
        alerts.restoreAll(snapshot)
        #expect(alerts == snapshot)
    }

    @Test func restoringKeepsAStationFollowedAgain() {
        let removed = StationAlert(stationId: "3700", lineIds: ["7"], dayTypes: [.weekday])
        var alerts = [StationAlert(stationId: "3700")]
        alerts.restore(removed, at: 0)
        #expect(alerts == [StationAlert(stationId: "3700")])
    }

    @Test func suggestedStationsPrioritizePlannedRouteThenFavoritesWithoutDuplicatesOrFollowed() {
        let stations = Stations([
            Station(id: "3700", hebrew: "תל אביב סבידור", english: "Tel Aviv Savidor", russian: "", arabic: "", lat: 0, lon: 0),
            Station(id: "2100", hebrew: "חיפה מרכז", english: "Haifa Center", russian: "", arabic: "", lat: 0, lon: 0),
            Station(id: "680", hebrew: "ירושלים נבון", english: "Jerusalem Navon", russian: "", arabic: "", lat: 0, lon: 0),
            Station(id: "2800", hebrew: "בנימינה", english: "Binyamina", russian: "", arabic: "", lat: 0, lon: 0),
        ])
        let favorites = [
            FavoriteRoute(id: "1", originId: "2100", destinationId: "680"),
            FavoriteRoute(id: "2", originId: "2800", destinationId: "9999"),
        ]
        let suggested = StationAlertSuggestions.stationIds(
            followed: [StationAlert(stationId: "3700")],
            plannedOriginId: "3700",
            plannedDestinationId: "2100",
            favorites: favorites,
            knownStations: stations
        )
        // Planned destination first, then remaining favorite stations; followed (3700) and unknown (9999) omitted
        #expect(suggested == ["2100", "680", "2800"])

        let capped = StationAlertSuggestions.stationIds(
            followed: [],
            plannedOriginId: "3700",
            plannedDestinationId: "2100",
            favorites: favorites,
            knownStations: stations,
            limit: 2
        )
        #expect(capped == ["3700", "2100"])
    }

    // MARK: The endpoints

    @Test func subscribingPutsTheWholeListWithEveryChoiceSpelledOut() async throws {
        let transport = RecordingTransport()
        let api = StationAlertsAPI(client: APIClient(configuration: .local, transport: transport))
        try await api.subscribe(
            StationAlertSubscription(
                token: Self.token, language: .hebrew,
                stations: [StationAlert(stationId: "3700"), StationAlert(stationId: "3500", lineIds: ["1"], dayTypes: [.night])]
            ))

        let request = try #require(transport.requests.withLock { $0.first })
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/api/v1/station-alerts")
        #expect(request.timeoutInterval == 20)
        // The server wants `lineIds` there even for every line: null, not left out
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(
            body
                == #"{"locale":"he","provider":"ios","stations":[{"dayTypes":null,"lineIds":null,"stationId":"3700"},"#
                + #"{"dayTypes":["night"],"lineIds":["1"],"stationId":"3500"}],"token":"\#(Self.token)"}"#)
    }

    @Test func unsubscribingDeletesByToken() async throws {
        let transport = RecordingTransport()
        try await StationAlertsAPI(client: APIClient(configuration: .local, transport: transport))
            .unsubscribe(token: Self.token)
        let request = try #require(transport.requests.withLock { $0.first })
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v1/station-alerts")
        #expect(String(decoding: try #require(request.httpBody), as: UTF8.self) == #"{"token":"\#(Self.token)"}"#)
    }

    @Test func anAnswerThatIsNotASuccessThrows() async {
        let refused = StationAlertsAPI(
            client: APIClient(configuration: .local, transport: RecordingTransport(body: #"{"success":false}"#)))
        await #expect(throws: APIError.self) { try await refused.unsubscribe(token: Self.token) }
        let down = StationAlertsAPI(
            client: APIClient(configuration: .local, transport: RecordingTransport(status: 503, body: "down")))
        await #expect(throws: APIError.self) {
            try await down.subscribe(StationAlertSubscription(token: Self.token, language: .english, stations: []))
        }
    }

    @Test func aStoredAlertDecodesWithOrWithoutItsChoices() throws {
        let alerts = try JSONDecoder().decode(
            [StationAlert].self,
            from: Data(#"[{"stationId":"3700"},{"stationId":"3500","lineIds":["1","1"],"dayTypes":[]}]"#.utf8))
        #expect(alerts == [StationAlert(stationId: "3700"), StationAlert(stationId: "3500", lineIds: ["1"])])
    }

    // MARK: One pass of the sync

    private func pass(
        _ backend: AlertsBackend, alerts: [StationAlert], held: String?, allowed: Bool = true,
        token: String? = StationAlertsTests.token
    ) async -> StationAlertsSync.Result {
        await StationAlertsSync(backend: backend).sync(
            alerts: alerts, registeredToken: held, notificationsAllowed: allowed, language: .english
        ) {
            guard let token else { throw NoToken() }
            return token
        }
    }

    @Test func theListIsPutUnderTheDevicesTokenWhichIsKept() async {
        let backend = AlertsBackend()
        let alerts = [StationAlert(stationId: "3700", lineIds: ["1"])]
        let result = await pass(backend, alerts: alerts, held: nil)
        #expect(result == StationAlertsSync.Result(status: .ok, registeredToken: Self.token))
        #expect(
            backend.taken() == [
                .subscribe(StationAlertSubscription(token: Self.token, language: .english, stations: alerts))
            ])
    }

    @Test func aSubscriptionLeftUnderAnOlderTokenIsDropped() async {
        let backend = AlertsBackend()
        let alerts = [StationAlert(stationId: "3700")]
        let result = await pass(backend, alerts: alerts, held: "an-older-device-token")
        #expect(result.registeredToken == Self.token)
        #expect(backend.taken().last == .unsubscribe("an-older-device-token"))
        // The same token, or one an older build didn't keep, has nothing to drop
        _ = await pass(backend, alerts: alerts, held: Self.token)
        _ = await pass(backend, alerts: alerts, held: "")
        #expect(backend.taken().count == 2)
    }

    @Test func anEmptiedListIsDeletedUnderTheTokenTheServerHolds() async {
        let backend = AlertsBackend()
        #expect(await pass(backend, alerts: [], held: nil) == StationAlertsSync.Result(status: .ok, registeredToken: nil))
        #expect(backend.taken().isEmpty)

        let result = await pass(backend, alerts: [], held: "an-older-device-token")
        #expect(result == StationAlertsSync.Result(status: .ok, registeredToken: nil))
        #expect(backend.taken() == [.unsubscribe("an-older-device-token")])

        // An older build kept no token: it is the device's current one
        #expect(await pass(backend, alerts: [], held: "").registeredToken == nil)
        #expect(backend.taken() == [.unsubscribe(Self.token)])
    }

    @Test func withoutThePermissionTheServerStopsPushing() async {
        let backend = AlertsBackend()
        let alerts = [StationAlert(stationId: "3700")]
        let result = await pass(backend, alerts: alerts, held: Self.token, allowed: false)
        #expect(result == StationAlertsSync.Result(status: .noPermission, registeredToken: nil))
        #expect(backend.taken() == [.unsubscribe(Self.token)])
        // Nothing held: nothing to tell
        #expect(await pass(backend, alerts: alerts, held: nil, allowed: false).status == .noPermission)
        #expect(backend.taken().isEmpty)
    }

    @Test func aFailedPassKeepsTheTokenAndSaysWhy() async {
        let backend = AlertsBackend()
        let alerts = [StationAlert(stationId: "3700")]
        // No push token (a simulator, APNs unreachable)
        let noToken = await pass(backend, alerts: alerts, held: "held", token: nil)
        #expect(noToken == StationAlertsSync.Result(status: .failed, registeredToken: "held"))
        #expect(backend.taken().isEmpty)

        backend.failure.withLock { $0 = .offline }
        #expect(await pass(backend, alerts: alerts, held: "held") == StationAlertsSync.Result(status: .offline, registeredToken: "held"))
        #expect(await pass(backend, alerts: [], held: "held") == StationAlertsSync.Result(status: .offline, registeredToken: "held"))

        backend.failure.withLock { $0 = .refused }
        #expect(await pass(backend, alerts: alerts, held: nil) == StationAlertsSync.Result(status: .failed, registeredToken: nil))
        #expect(PushSyncStatus.ok.isSettled && PushSyncStatus.noPermission.isSettled)
        #expect(!PushSyncStatus.offline.isSettled && !PushSyncStatus.failed.isSettled)
    }
}

// MARK: - The syncer

/// A fresh directory and defaults suites, removed after the test
private struct TempSettings {
    let directory = FileManager.default.temporaryDirectory.appending(path: "alerts-\(UUID().uuidString)")
    let suiteName = "alerts-tests-\(UUID().uuidString)"
    let standardSuiteName = "alerts-tests-standard-\(UUID().uuidString)"

    @MainActor func store() -> SettingsStore {
        SettingsStore(
            defaults: UserDefaults(suiteName: suiteName)!, standardDefaults: UserDefaults(suiteName: standardSuiteName)!,
            directory: directory)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        UserDefaults(suiteName: standardSuiteName)?.removePersistentDomain(forName: standardSuiteName)
    }
}

/// The waits the syncer asked for; none of them is sat through
private final class Waits: Sendable {
    let asked = Mutex<[Duration]>([])

    /// Lets the retry the syncer just scheduled ask for its wait
    @MainActor func settle(count: Int) async {
        for _ in 0..<200 where asked.withLock({ $0.count }) < count { await Task.yield() }
    }
}

@MainActor private final class Device {
    var allowed = true
    var token: String? = "a1b2c3d4e5f60718293a4b5c6d7e8f90"
}

@MainActor
struct StationAlertsSyncerTests {
    private let temp = TempSettings()
    private let backend = AlertsBackend()
    private let device = Device()
    private let waits = Waits()

    private func makeSyncer(_ settings: SettingsStore) -> StationAlertsSyncer {
        StationAlertsSyncer(
            settings: settings, backend: backend, notificationsAllowed: { [device] in device.allowed },
            pushToken: { [device] in
                guard let token = device.token else { throw NoToken() }
                return token
            },
            sleep: { [waits] duration in
                waits.asked.withLock { $0.append(duration) }
                throw CancellationError()
            })
    }

    @Test func theRidersListReachesTheServerAndTheTokenIsKeptAsBookkeeping() async throws {
        defer { temp.remove() }
        let settings = temp.store()
        let syncer = makeSyncer(settings)
        #expect(!syncer.isWanted)
        // Nothing to tell the server at launch
        syncer.syncIfWanted()
        #expect(syncer.status == nil)

        await settings.load()
        try settings.update { $0.stationAlerts.follow("3700") }
        #expect(syncer.isWanted)
        #expect(await syncer.syncNow().value)
        #expect(syncer.status == .ok)
        #expect(settings.settings.stationAlertsToken == device.token)
        #expect(backend.taken().count == 1)
        // The rider changed the list, not the token: an import still brings RN's own
        #expect(settings.editedKeys() == [SettingsStore.Key.stationAlerts])

        // Emptied: the server is told under the token it holds, and nothing is wanted any more
        try settings.update { $0.stationAlerts.unfollow("3700") }
        #expect(await syncer.syncNow().value)
        #expect(backend.taken() == [.unsubscribe(try #require(device.token))])
        #expect(settings.settings.stationAlertsToken == nil)
        #expect(!syncer.isWanted)
    }

    @Test func theListAndItsTokenSurviveARelaunch() async throws {
        defer { temp.remove() }
        let settings = temp.store()
        await settings.load()
        try settings.update {
            $0.stationAlerts.follow("3700")
            $0.stationAlerts.setLines(["1"], for: "3500")
            $0.stationAlerts.setDays([.weekday, .night], for: "3500")
        }
        try settings.setStationAlertsToken("device-token-1234567890")

        let relaunched = temp.store()
        await relaunched.load()
        #expect(
            relaunched.settings.stationAlerts == [
                StationAlert(stationId: "3700"),
                StationAlert(stationId: "3500", lineIds: ["1"], dayTypes: [.weekday, .night]),
            ])
        #expect(relaunched.settings.stationAlertsToken == "device-token-1234567890")
    }

    @Test func aFailedSyncIsRetriedWithABackoffAndWhenTheNetworkIsBack() async throws {
        defer { temp.remove() }
        let settings = temp.store()
        await settings.load()
        try settings.update { $0.stationAlerts.follow("3700") }
        let syncer = makeSyncer(settings)

        backend.failure.withLock { $0 = .offline }
        #expect(await !syncer.syncNow().value)
        #expect(syncer.status == .offline)
        #expect(await !syncer.syncNow().value)
        await waits.settle(count: 2)
        #expect(waits.asked.withLock { $0 } == [.seconds(30), .seconds(60)])

        // Back online: it goes through, and there is nothing left to retry
        backend.failure.withLock { $0 = nil }
        syncer.networkBecameReachable()
        await syncer.waitUntilIdle()
        #expect(syncer.status == .ok)
        #expect(backend.taken().count == 1)
        syncer.networkBecameReachable()
        await syncer.waitUntilIdle()
        #expect(backend.taken().isEmpty)

        // The backoff starts over after a sync that went through
        backend.failure.withLock { $0 = .refused }
        #expect(await !syncer.syncNow().value)
        await waits.settle(count: 3)
        #expect(syncer.status == .failed)
        #expect(waits.asked.withLock { $0.last } == .seconds(30))
    }

    @Test func aPermissionTakenAwayInTheDeviceSettingsIsNoticedOnReturn() async throws {
        defer { temp.remove() }
        let settings = temp.store()
        await settings.load()
        try settings.update { $0.stationAlerts.follow("3700") }
        let syncer = makeSyncer(settings)
        #expect(await syncer.syncNow().value)
        _ = backend.taken()

        // Nothing changed: the return to the foreground tells the server nothing
        await syncer.appDidBecomeActive()
        await syncer.waitUntilIdle()
        #expect(backend.taken().isEmpty)

        device.allowed = false
        syncer.appDidResignActive()
        await syncer.appDidBecomeActive()
        await syncer.waitUntilIdle()
        #expect(syncer.status == .noPermission)
        #expect(backend.taken() == [.unsubscribe(try #require(device.token))])
        #expect(settings.settings.stationAlertsToken == nil)
        // The list stays, so it is still wanted, and goes back once the permission does
        #expect(syncer.isWanted)
        device.allowed = true
        await syncer.appDidBecomeActive()
        await syncer.waitUntilIdle()
        #expect(syncer.status == .ok)
        #expect(settings.settings.stationAlertsToken == device.token)
    }

    @Test func deleteAllDataCanDropTheServersSubscriptionFirst() async throws {
        defer { temp.remove() }
        let settings = temp.store()
        await settings.load()
        try settings.update { $0.stationAlerts.follow("3700") }
        let syncer = makeSyncer(settings)
        #expect(await syncer.syncNow().value)
        _ = backend.taken()

        #expect(await syncer.removeFromServer())
        #expect(backend.taken() == [.unsubscribe(try #require(device.token))])
        #expect(settings.settings.stationAlertsToken == nil)
        // The list is the reset's to erase
        #expect(settings.settings.stationAlerts.count == 1)

        try await settings.reset()
        #expect(settings.settings.stationAlerts.isEmpty)
        #expect(!syncer.isWanted)
    }

    @Test func anImportBringsRNsAlertsUnlessTheRiderChangedThemHere() async throws {
        defer { temp.remove() }
        var rn = AppSettings()
        rn.stationAlerts = [StationAlert(stationId: "3700", lineIds: ["1"])]
        rn.stationAlertsToken = "rn-device-token-123456"

        let settings = temp.store()
        await settings.load()
        #expect(try await settings.importLegacy(settings: rn) == .imported)
        #expect(settings.settings.stationAlerts == rn.stationAlerts)
        #expect(settings.settings.stationAlertsToken == "rn-device-token-123456")

        // A native list wins on a retried import, and so does a token this app registered
        try settings.update { $0.stationAlerts.follow("3500") }
        try settings.setStationAlertsToken("native-device-token-123456")
        rn.stationAlerts = []
        #expect(try await settings.importLegacy(settings: rn) == .merged)
        #expect(settings.settings.stationAlerts.map(\.stationId) == ["3700", "3500"])
        #expect(settings.settings.stationAlertsToken == "native-device-token-123456")
    }
}
