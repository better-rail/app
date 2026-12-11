import BetterRailKit
import Foundation
import Synchronization
import Testing

@testable import BetterRailActivity

// MARK: - Fakes

/// An ActivityKit activity. Like ActivityKit, a state subscription first hears the current state.
private final class FakeActivity: LiveActivityHandle {
    struct Storage {
        var state: LiveActivityState
        var pushToken: Data?
        var tokenObservers: [AsyncStream<Data>.Continuation] = []
        var stateObservers: [AsyncStream<LiveActivityState>.Continuation] = []
        var endCount = 0
    }

    let id: String
    let attributes: BetterRailActivityAttributes
    let storage: Mutex<Storage>

    init(id: String, attributes: BetterRailActivityAttributes, state: LiveActivityState = .active, pushToken: Data? = nil) {
        self.id = id
        self.attributes = attributes
        storage = Mutex(Storage(state: state, pushToken: pushToken))
    }

    var state: LiveActivityState { storage.withLock { $0.state } }
    var pushToken: Data? { storage.withLock { $0.pushToken } }
    var endCount: Int { storage.withLock { $0.endCount } }

    var pushTokenUpdates: AsyncStream<Data> {
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        storage.withLock { $0.tokenObservers.append(continuation) }
        return stream
    }

    var stateUpdates: AsyncStream<LiveActivityState> {
        let (stream, continuation) = AsyncStream.makeStream(of: LiveActivityState.self)
        storage.withLock {
            $0.stateObservers.append(continuation)
            continuation.yield($0.state)
        }
        return stream
    }

    func end() async {
        let observers = storage.withLock {
            $0.state = .ended
            $0.endCount += 1
            return $0.stateObservers
        }
        for observer in observers { observer.yield(.ended) }
    }

    func redraw() async {}
}

private final class FakeSystem: LiveActivitySystem {
    struct Storage {
        var activities: [FakeActivity] = []
        var updateObservers: [AsyncStream<any LiveActivityHandle>.Continuation] = []
        var pushToStartObservers: [AsyncStream<Data>.Continuation] = []
        var areActivitiesEnabled = true
        /// The push token a requested activity has from the start
        var tokenForRequests: Data?
        var requestCount = 0
    }

    let storage = Mutex(Storage())

    var areActivitiesEnabled: Bool { storage.withLock { $0.areActivitiesEnabled } }
    var frequentPushesEnabled: Bool { true }
    var activities: [any LiveActivityHandle] { storage.withLock { $0.activities.filter { $0.state != .ended } } }
    var fakeActivities: [FakeActivity] { storage.withLock { $0.activities } }
    var isObservingActivities: Bool { storage.withLock { !$0.updateObservers.isEmpty } }
    var isObservingPushToStart: Bool { storage.withLock { !$0.pushToStartObservers.isEmpty } }

    var activityUpdates: AsyncStream<any LiveActivityHandle> {
        let (stream, continuation) = AsyncStream.makeStream(of: (any LiveActivityHandle).self)
        storage.withLock { $0.updateObservers.append(continuation) }
        return stream
    }

    var pushToStartTokenUpdates: AsyncStream<Data> {
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        storage.withLock { $0.pushToStartObservers.append(continuation) }
        return stream
    }

    func request(
        attributes: BetterRailActivityAttributes, state: BetterRailActivityAttributes.ContentState, staleDate: Date
    ) throws -> any LiveActivityHandle {
        let (activity, observers) = storage.withLock {
            $0.requestCount += 1
            let activity = FakeActivity(id: "requested-\($0.requestCount)", attributes: attributes, pushToken: $0.tokenForRequests)
            $0.activities.append(activity)
            return (activity, $0.updateObservers)
        }
        for observer in observers { observer.yield(activity) }
        return activity
    }

    func add(_ activity: FakeActivity) {
        storage.withLock { $0.activities.append(activity) }
    }

    func sendPushToStartToken(_ token: Data) {
        for observer in storage.withLock({ $0.pushToStartObservers }) { observer.yield(token) }
    }
}

/// Records requests and answers each from `respond`
private final class FakeServer: HTTPTransport {
    let requests = Mutex<[URLRequest]>([])
    let respond: @Sendable (URLRequest) async -> (status: Int, body: String)

    init(respond: @escaping @Sendable (URLRequest) async -> (status: Int, body: String) = { _ in (200, #"{"success":true}"#) }) {
        self.respond = respond
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.withLock { $0.append(request) }
        let (status, body) = await respond(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }

    func sent(_ method: String, _ path: String) -> [[String: Any]] {
        requests.withLock { requests in
            requests.filter { $0.httpMethod == method && $0.url?.path() == "/api/v1/\(path)" }
                .compactMap { $0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        }
    }
}

/// Holds requests until opened
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

private func eventually(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !(await condition()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("condition not met in time")
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

private let route = ActivityRoute(
    departureTime: "2026-11-15T07:45:00",
    arrivalTime: "2026-11-15T09:31:00",
    trains: [
        ActivityTrain(
            trainNumber: 131, orignStation: 2300, destinationStation: 3700, arrivalTime: "2026-11-15T08:41:00",
            departureTime: "2026-11-15T07:45:00", stopStations: [],
            routeStations: [
                ActivityRouteStation(stationId: 2300, arrivalTime: "07:45", platform: 2),
                ActivityRouteStation(stationId: 3700, arrivalTime: "08:41", platform: 3),
            ],
            originPlatform: 2, destPlatform: 3, trainPosition: ActivityTrainPosition(calcDiffMinutes: 3)
        ),
        ActivityTrain(
            trainNumber: 7031, orignStation: 3700, destinationStation: 680, arrivalTime: "2026-11-15T09:31:00",
            departureTime: "2026-11-15T08:52:00", stopStations: [],
            routeStations: [ActivityRouteStation(stationId: 680, arrivalTime: "09:31", platform: 1)],
            originPlatform: 5, destPlatform: 1, trainPosition: nil
        ),
    ],
    viaStationId: "3700"
)

private func makeController(
    _ system: FakeSystem, _ server: FakeServer, _ defaults: UserDefaults, rideStartTimeout: TimeInterval = 5
) -> LiveActivitiesController {
    let client = APIClient(configuration: APIConfiguration(baseURL: URL(string: "https://example.test/api/v1")!), transport: server)
    return LiveActivitiesController(
        system: system, rideAPI: RideAPI(client: client),
        initialState: { .init(delay: $0.trains[0].delay, nextStationId: $0.trains[0].orignStation, status: .waitForTrain) },
        defaults: defaults, rideStartTimeout: rideStartTimeout, pushToStartDelay: .milliseconds(50)
    )
}

private func result(
    _ body: () async throws(LiveActivityStartError) -> String
) async -> Result<String, LiveActivityStartError> {
    do {
        return .success(try await body())
    } catch {
        return .failure(error)
    }
}

private func startResponse(_ request: URLRequest) -> (status: Int, body: String) {
    request.httpMethod == "POST" ? (200, #"{"success":true,"rideId":"ride-1"}"#) : (200, #"{"success":true}"#)
}

// MARK: - Tests

struct LiveActivitiesControllerTests {
    @Test func startRegistersTheRideWithTheActivityToken() async throws {
        try await withDefaults { defaults in
            let system = FakeSystem()
            system.storage.withLock { $0.tokenForRequests = Data([0xab, 0x0c]) }
            let server = FakeServer(respond: startResponse)
            let controller = makeController(system, server, defaults)
            controller.monitorLiveActivities()
            try await eventually { system.isObservingActivities }

            #expect(try await controller.startRide(route: route) == "ride-1")

            let body = try #require(server.sent("POST", "ride").first)
            #expect(NSDictionary(dictionary: body) == [
                "token": "ab0c", "departureDate": "2026-11-15T07:45:00", "originId": 2300, "destinationId": 680,
                "trains": [131, 7031], "locale": "en", "provider": "ios", "viaStationId": 3700, "stationForecasts": true,
            ])
            let activity = try #require(system.fakeActivities.first)
            #expect(activity.attributes.route == route.trimmedForActivity())
            #expect(activity.attributes.scheduleId == nil)
            #expect(await controller.isRideActive(rideId: "ride-1"))

            await controller.endRide(rideId: "ride-1")
            #expect(activity.endCount == 1)
            #expect(await controller.isRideActive(rideId: "ride-1") == false)
            try await eventually { !server.sent("DELETE", "ride").isEmpty }
            #expect(server.sent("DELETE", "ride").first?["rideId"] as? String == "ride-1")
        }
    }

    @Test func aRejectedStartEndsTheActivity() async throws {
        try await withDefaults { defaults in
            let system = FakeSystem()
            system.storage.withLock { $0.tokenForRequests = Data([1]) }
            let server = FakeServer { _ in (500, #"{"success":false,"reason":"ride_in_past"}"#) }
            let controller = makeController(system, server, defaults)
            controller.monitorLiveActivities()
            try await eventually { system.isObservingActivities }

            await #expect(throws: LiveActivityStartError.serverRejected(status: 500, reason: "ride_in_past")) {
                try await controller.startRide(route: route)
            }
            #expect(system.fakeActivities.first?.endCount == 1)
        }
    }

    @Test func noPushTokenTimesOut() async {
        await withDefaults { defaults in
            let system = FakeSystem()
            let server = FakeServer()
            let controller = makeController(system, server, defaults, rideStartTimeout: 0.2)
            controller.monitorLiveActivities()

            await #expect(throws: LiveActivityStartError.pushTokenTimeout) { try await controller.startRide(route: route) }
            #expect(system.fakeActivities.first?.endCount == 1)
            #expect(server.requests.withLock { $0.isEmpty })
        }
    }

    @Test func disabledActivitiesAreNotRequested() async {
        await withDefaults { defaults in
            let system = FakeSystem()
            system.storage.withLock { $0.areActivitiesEnabled = false }
            let controller = makeController(system, FakeServer(), defaults)

            await #expect(throws: LiveActivityStartError.activitiesDisabled) { try await controller.startRide(route: route) }
            #expect(system.fakeActivities.isEmpty)
        }
    }

    /// An activity that ends while its start request is in flight must not leave a ride the server keeps pushing to
    @Test func aRideIdForAnEndedActivityEndsTheServerRide() async throws {
        try await withDefaults { defaults in
            let gate = Gate()
            let system = FakeSystem()
            system.storage.withLock { $0.tokenForRequests = Data([1]) }
            let server = FakeServer { request in
                if request.httpMethod == "POST" { await gate.wait() }
                return startResponse(request)
            }
            let controller = makeController(system, server, defaults)
            controller.monitorLiveActivities()
            try await eventually { system.isObservingActivities }

            async let start = result { () async throws(LiveActivityStartError) in try await controller.startRide(route: route) }
            try await eventually { !server.sent("POST", "ride").isEmpty }
            await controller.endLiveActivity(activityId: "requested-1")
            #expect(await start == .failure(.ended))

            await gate.open()
            try await eventually { !server.sent("DELETE", "ride").isEmpty }
            #expect(server.sent("DELETE", "ride").first?["rideId"] as? String == "ride-1")
        }
    }

    @Test func aTokenRotatedDuringTheStartIsSentWithTheRideId() async throws {
        try await withDefaults { defaults in
            let gate = Gate()
            let system = FakeSystem()
            system.storage.withLock { $0.tokenForRequests = Data([1]) }
            let server = FakeServer { request in
                if request.httpMethod == "POST" { await gate.wait() }
                return startResponse(request)
            }
            let controller = makeController(system, server, defaults)
            controller.monitorLiveActivities()
            try await eventually { system.isObservingActivities }

            async let start = result { () async throws(LiveActivityStartError) in try await controller.startRide(route: route) }
            try await eventually { !server.sent("POST", "ride").isEmpty }
            // What the activity's token observer does with a rotated token
            #expect(await controller.registry.registerToken(activityId: "requested-1", token: "02") == .nothing)
            await gate.open()

            #expect(await start == .success("ride-1"))
            try await eventually { !server.sent("PATCH", "ride/updateToken").isEmpty }
            let update = try #require(server.sent("PATCH", "ride/updateToken").first)
            #expect(NSDictionary(dictionary: update) == ["rideId": "ride-1", "token": "02"])
        }
    }

    /// At launch only a push-started activity is registered: one the app started earlier already has its ride
    @Test func launchRegistersPushStartedActivities() async throws {
        try await withDefaults { defaults in
            let system = FakeSystem()
            let started = route.trimmedForActivity()
            system.add(FakeActivity(
                id: "pushed", attributes: .init(activityStartDate: .now, route: started, scheduleId: "schedule-1"),
                pushToken: Data([0xfe])
            ))
            system.add(FakeActivity(id: "earlier", attributes: .init(activityStartDate: .now, route: started), pushToken: Data([0xff])))
            let server = FakeServer(respond: startResponse)
            let controller = makeController(system, server, defaults)

            controller.monitorLiveActivities()
            controller.monitorLiveActivities()

            try await eventually { await controller.autoStartedRide() != nil }
            #expect(await controller.autoStartedRide() == AutoStartedRide(
                rideId: "ride-1", originId: 2300, destinationId: 680, departureTime: "2026-11-15T07:45:00",
                trainNumbers: [131, 7031], viaStationId: 3700
            ))
            #expect(server.sent("POST", "ride").map { $0["token"] as? String } == ["fe"])

            try await eventually { system.isObservingPushToStart }
            system.sendPushToStartToken(Data([0x12, 0x34]))
            #expect(await controller.pushToStartToken() == "1234")
            #expect(defaults.string(forKey: "liveActivityPushToStartToken") == "1234")
        }
    }

    /// Ending a ride also ends activities the registry doesn't know, but not another ride's
    @Test func endingARideEndsItsAndUnknownActivities() async {
        await withDefaults { defaults in
            defaults.set(
                ["mine": ["rideId": "ride-1", "token": "aa"], "other": ["rideId": "ride-2", "token": "bb"]],
                forKey: "liveActivityRegistrations"
            )
            let system = FakeSystem()
            let attributes = BetterRailActivityAttributes(activityStartDate: .now, route: route.trimmedForActivity())
            for id in ["mine", "other", "unknown"] { system.add(FakeActivity(id: id, attributes: attributes)) }
            let controller = makeController(system, FakeServer(), defaults)

            await controller.endLiveActivity(rideId: "ride-1")

            #expect(system.fakeActivities.map(\.endCount) == [1, 0, 1])
            #expect(await controller.isRideActive(rideId: "ride-2"))
        }
    }
}
