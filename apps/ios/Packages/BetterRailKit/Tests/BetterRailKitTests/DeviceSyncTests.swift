import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

private let identity = DeviceIdentity(
    deviceId: "6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b", secret: String(repeating: "a", count: 64))

private let ride = RecurringRide(
    id: "0b8d6c3e-1f2a-4b5c-9d8e-7f6a5b4c3d2e", originId: 3700, destinationId: 3500, viaStationId: 4600,
    departureTime: "07:45", days: [0, 1, 2, 3, 4], leadMinutes: 10, mode: .auto, skipDates: ["2026/12/24"]
)

/// An in-memory Keychain item that can be locked.
private final class MemoryItem: SecureItemStore {
    let value = Mutex<Data?>(nil)
    let writes = Mutex(0)
    let locked = Mutex(false)

    init(_ stored: DeviceIdentity? = nil) {
        value.withLock { $0 = stored?.encoded() }
    }

    func read() throws(KeychainError) -> Data? {
        if locked.withLock({ $0 }) { throw .locked }
        return value.withLock { $0 }
    }

    func write(_ data: Data) throws(KeychainError) {
        if locked.withLock({ $0 }) { throw .locked }
        writes.withLock { $0 += 1 }
        value.withLock { $0 = data }
    }

    func delete() throws(KeychainError) {
        value.withLock { $0 = nil }
    }
}

struct DeviceIdentityTests {
    @Test func createsOneIdentityAndReturnsItAfterwards() async throws {
        let item = MemoryItem()
        let store = DeviceIdentityStore(item: item)
        let created = try await store.identity()
        #expect(
            created.deviceId.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/)
                != nil)
        #expect(created.secret.wholeMatch(of: /[0-9a-f]{64}/) != nil)
        #expect(try await store.identity() == created)
        #expect(item.writes.withLock { $0 } == 1)
        // Stored as RN's JSON.stringify wrote it, so a rollback to RN reads it
        #expect(
            String(decoding: try #require(item.value.withLock { $0 }), as: UTF8.self)
                == #"{"deviceId":"\#(created.deviceId)","secret":"\#(created.secret)"}"#)
    }

    @Test func concurrentFirstCallsShareOneIdentity() async throws {
        let item = MemoryItem()
        let store = DeviceIdentityStore(item: item)
        async let a = store.identity()
        async let b = store.identity()
        #expect(try await a == b)
        #expect(item.writes.withLock { $0 } == 1)
    }

    @Test func aLockedKeychainNeverGetsANewIdentity() async throws {
        let item = MemoryItem(identity)
        item.locked.withLock { $0 = true }
        let store = DeviceIdentityStore(item: item)
        await #expect(throws: KeychainError.locked) { try await store.identity() }
        await #expect(throws: KeychainError.locked) { try await store.peek() }
        item.locked.withLock { $0 = false }
        #expect(try await store.identity() == identity)
        #expect(item.writes.withLock { $0 } == 0)
    }

    @Test func anUnreadableStoredValueIsReplaced() async throws {
        let item = MemoryItem()
        item.value.withLock { $0 = Data(#"{"deviceId":"not-a-uuid","secret":"x"}"#.utf8) }
        let store = DeviceIdentityStore(item: item)
        #expect(try await store.peek() == nil)
        #expect(try await store.identity().isValid)
    }
}

struct DeviceAPITests {
    private func api(_ transport: DeviceTransport, item: MemoryItem = MemoryItem(identity)) -> DeviceAPI {
        DeviceAPI(
            client: APIClient(configuration: .production, transport: transport),
            identities: DeviceIdentityStore(item: item))
    }

    @Test func theStateIsTheJSONRNHashes() throws {
        var once = ride
        once.id = "once"
        once.originId = 680
        once.destinationId = 9600
        once.viaStationId = nil
        once.departureTime = "07:39"
        once.days = []
        once.date = "2026-11-17"
        once.leadMinutes = 15
        once.enabled = false
        once.skipDates = []
        let state = DeviceSyncState(
            locale: .hebrew, appVersion: "3.2.0", apnsToken: "apns", pushToStartToken: "pts",
            recurringRides: [ride, once])
        let json = state.json()
        // JSON.stringify of RN's buildState, and its sha256 (computed with bun)
        #expect(
            String(decoding: json, as: UTF8.self)
                == #"{"platform":"ios","locale":"he","appVersion":"3.2.0","tokens":{"apns":"apns","pushToStart":"pts"},"supportsPushToStart":true,"stationForecasts":true,"recurringRides":[{"id":"0b8d6c3e-1f2a-4b5c-9d8e-7f6a5b4c3d2e","originId":3700,"destinationId":3500,"viaStationId":4600,"departureTime":"07:45","days":[0,1,2,3,4],"leadMinutes":10,"mode":"auto","enabled":true,"skipDates":["2026/12/24"]},{"id":"once","originId":680,"destinationId":9600,"departureTime":"07:39","days":[],"date":"2026-11-17","leadMinutes":15,"mode":"auto","enabled":false,"skipDates":[]}]}"#
        )
        #expect(DeviceSync.sha256Hex(json) == "128dbb339d719bef8f1e4e113c3f7465b285928766fca2529cd093c474e80ee1")
    }

    @Test func syncPutsTheStateWithTheIdentityInHeadersOnly() async throws {
        let transport = DeviceTransport()
        try await api(transport).syncDevice(body: Data("{}".utf8))
        let request = try #require(transport.requests.withLock { $0.first })
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://api.better-rail.co.il/api/v1/device")
        #expect(request.value(forHTTPHeaderField: "X-Device-Id") == identity.deviceId)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(identity.secret)")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json, text/plain, */*")
        #expect(request.httpBody == Data("{}".utf8))
    }

    @Test func aFailedSyncThrowsWithoutTheCredentials() async throws {
        let error = await #expect(throws: DeviceAPIError.self) {
            try await api(DeviceTransport(status: 404)).syncDevice(body: Data())
        }
        #expect(error?.status == 404)
        let text = String(describing: try #require(error))
        #expect(!text.contains(identity.deviceId) && !text.contains(identity.secret))
    }

    @Test func deleteTakesA404AsDoneAndForgetsTheIdentity() async throws {
        let item = MemoryItem(identity)
        try await api(DeviceTransport(status: 404), item: item).deleteDevice()
        #expect(item.value.withLock { $0 } == nil)

        // Never synced: nothing to delete
        let transport = DeviceTransport()
        try await api(transport, item: MemoryItem()).deleteDevice()
        #expect(transport.requests.withLock { $0.isEmpty })
    }
}

struct DeviceSyncTests {
    private final class Backend: DeviceSyncBackend {
        let identities: DeviceIdentityStore
        let syncs = Mutex<[Data]>([])
        let deletes = Mutex(0)
        let calls = Mutex<[String]>([])
        let deleteDelay = Mutex<Duration?>(nil)
        let syncDelay = Mutex<Duration?>(nil)
        let syncFails = Mutex(false)
        /// Requests that reached the backend, finished or not
        let started = Mutex(0)

        init(identities: DeviceIdentityStore) {
            self.identities = identities
        }

        // Like the real one, the first sync creates the identity and a delete forgets it
        func syncDevice(body: Data) async throws {
            started.withLock { $0 += 1 }
            if let delay = syncDelay.withLock({ $0 }) { try await Task.sleep(for: delay) }
            _ = try await identities.identity()
            syncs.withLock { $0.append(body) }
            calls.withLock { $0.append("put") }
            if syncFails.withLock({ $0 }) { throw URLError(.badServerResponse) }
        }

        func deleteDevice() async throws {
            started.withLock { $0 += 1 }
            if let delay = deleteDelay.withLock({ $0 }) { try await Task.sleep(for: delay) }
            calls.withLock { $0.append("delete") }
            try await identities.clear()
            deletes.withLock { $0 += 1 }
        }
    }

    private final class MemoryLastSync: LastSyncStore {
        let hash = Mutex<String?>(nil)
        func load() async -> String? { hash.withLock { $0 } }
        func save(_ hash: String?) async { self.hash.withLock { $0 = hash } }
    }

    private final class Locked<Value: Sendable>: Sendable {
        let mutex: Mutex<Value>
        init(_ value: Value) { mutex = Mutex(value) }
        func withLock<R>(_ body: (inout sending Value) -> R) -> R { mutex.withLock { body(&$0) } }
    }

    private final class Harness {
        let item: MemoryItem
        let backend: Backend
        let lastSync = MemoryLastSync()
        let rides: Locked<[RecurringRide]>
        let resolved = Locked(DeviceSyncAuthority.full)
        let sync: DeviceSync

        /// `perPass`: what each read of the rides returns, in order, before falling back to `rides`
        init(rides: [RecurringRide], stored: DeviceIdentity? = nil, perPass: [[RecurringRide]] = []) {
            item = MemoryItem(stored)
            let identities = DeviceIdentityStore(item: item)
            backend = Backend(identities: identities)
            let saved = Locked(rides)
            let queued = Locked(perPass)
            let resolved = resolved
            self.rides = saved
            sync = DeviceSync(
                backend: backend, identities: identities, lastSync: lastSync,
                authority: { resolved.withLock { $0 } },
                rides: {
                    if let next = queued.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { return next }
                    return saved.withLock { $0 }
                },
                inputs: {
                    DeviceSyncInputs(locale: .hebrew, appVersion: "3.2.0", apnsToken: "apns", pushToStartToken: nil)
                },
                // Retries never come due within a test
                sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
            )
        }

        func untilRequestStarted() async throws {
            while backend.started.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(1)) }
        }
    }

    @Test func aDeviceWithoutRidesNeverTalksToTheServerNorGetsAnIdentity() async throws {
        let harness = Harness(rides: [])
        #expect(try await harness.sync.syncNow() == .deleted)
        #expect(harness.backend.syncs.withLock { $0.isEmpty } && harness.backend.deletes.withLock { $0 } == 0)
        #expect(harness.item.value.withLock { $0 } == nil)
    }

    @Test func ridesSyncOnceAndAnUnchangedStateIsntSentAgain() async throws {
        let harness = Harness(rides: [ride])
        #expect(try await harness.sync.syncNow() == .synced)
        #expect(try await harness.sync.syncNow() == .unchanged)
        #expect(harness.backend.syncs.withLock { $0.count } == 1)

        harness.rides.withLock { $0[0].leadMinutes = 15 }
        #expect(try await harness.sync.syncNow() == .synced)
        #expect(harness.backend.syncs.withLock { $0.count } == 2)
    }

    @Test func removingTheLastRideDeletesTheDeviceAndForgetsTheHash() async throws {
        let harness = Harness(rides: [ride])
        _ = try await harness.sync.syncNow()
        harness.rides.withLock { $0 = [] }
        #expect(try await harness.sync.syncNow() == .deleted)
        #expect(harness.backend.deletes.withLock { $0 } == 1)
        #expect(await harness.lastSync.load() == nil)
    }

    // An unread ride list must never look empty: that would delete the device and its identity
    @Test func nothingIsSentUntilTheRidesAndIdentityAreResolved() async throws {
        let deleting = Harness(rides: [], stored: identity)
        deleting.resolved.withLock { $0 = .held }
        #expect(try await deleting.sync.syncNow() == .held)
        // Given-up RN rides may still be on the server: never delete them
        deleting.resolved.withLock { $0 = .withoutDelete }
        #expect(try await deleting.sync.syncNow() == .held)
        #expect(deleting.backend.deletes.withLock { $0 } == 0)
        #expect(deleting.item.value.withLock { $0 } != nil)

        let syncing = Harness(rides: [ride])
        syncing.resolved.withLock { $0 = .held }
        #expect(try await syncing.sync.syncNow() == .held)
        #expect(syncing.backend.syncs.withLock { $0.isEmpty })

        syncing.resolved.withLock { $0 = .withoutDelete }
        #expect(try await syncing.sync.syncNow() == .synced)
    }

    // Actors are reentrant: unqueued, the newer pass would PUT while the older one waits on its DELETE
    @Test func passesRunOneAtATimeSoAnOlderDeleteCantFollowANewerPut() async throws {
        let harness = Harness(rides: [], stored: identity, perPass: [[], [ride]])
        harness.backend.deleteDelay.withLock { $0 = .milliseconds(100) }
        let older = await harness.sync.sync()
        try await harness.untilRequestStarted()
        #expect(try await harness.sync.syncNow() == .synced)
        #expect(try await older.value.get() == .deleted)
        #expect(harness.backend.calls.withLock { $0 } == ["delete", "put"])
    }

    // A foreground, a due retry and a token change while a PUT is in flight used to queue a PUT each
    @Test func requestsMadeBeforeAQueuedPassStartsShareIt() async throws {
        let harness = Harness(rides: [ride])
        harness.backend.syncFails.withLock { $0 = true }
        harness.backend.syncDelay.withLock { $0 = .milliseconds(100) }
        let inFlight = await harness.sync.sync()
        try await harness.untilRequestStarted()
        let foreground = await harness.sync.sync(resetRetries: true)
        let retry = await harness.sync.sync()
        let token = await harness.sync.sync()
        for task in [inFlight, foreground, retry, token] { _ = await task.value }
        #expect(harness.backend.syncs.withLock { $0.count } == 2)
    }

    @Test func aLockedKeychainFailsTheSyncInsteadOfRegisteringAgain() async throws {
        let harness = Harness(rides: [ride], stored: identity)
        _ = try await harness.sync.syncNow()
        harness.item.locked.withLock { $0 = true }
        harness.rides.withLock { $0[0].leadMinutes = 15 }
        await #expect(throws: KeychainError.locked) { try await harness.sync.syncNow() }
        #expect(harness.backend.syncs.withLock { $0.count } == 1)
    }
}

/// Answers every request with a status and keeps the requests.
private final class DeviceTransport: HTTPTransport {
    let requests = Mutex<[URLRequest]>([])
    let status: Int

    init(status: Int = 200) {
        self.status = status
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.withLock { $0.append(request) }
        let url = try #require(request.url)
        return (
            Data(), try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        )
    }
}
