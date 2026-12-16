import BetterRailKit
import Foundation
import Synchronization
import Testing

@testable import LegacyImport

/// A Keychain item in memory
private final class MemoryItem: SecureItemStore {
    let value = Mutex<Data?>(nil)
    func read() throws(KeychainError) -> Data? { value.withLock { $0 } }
    func write(_ data: Data) throws(KeychainError) { value.withLock { $0 = data } }
    func delete() throws(KeychainError) { value.withLock { $0 = nil } }
}

final class Backend: DeviceSyncBackend {
    let calls = Mutex<[String]>([])
    func syncDevice(body: Data) async throws { calls.withLock { $0.append("put") } }
    func deleteDevice() async throws { calls.withLock { $0.append("delete") } }
}

/// An RN fixture, an App Group container and defaults that outlive each simulated launch
@MainActor
private final class Harness {
    let legacy: Container
    let directory = FileManager.default.temporaryDirectory.appending(path: "legacy-import-group-\(UUID().uuidString)")
    let suiteName = "legacy-import-\(UUID().uuidString)"
    let standardSuiteName = "legacy-import-standard-\(UUID().uuidString)"
    let item = MemoryItem()
    var protectedDataAvailable = true

    init(_ fixture: String) throws {
        legacy = try Container(fixture)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // A stored identity: the device is registered on the server
        item.value.withLock { $0 = Data(#"{"deviceId":"6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b","secret":"\#(String(repeating: "a", count: 64))"}"#.utf8) }
    }

    deinit {
        setPermissions(0o755, directory)
        try? FileManager.default.removeItem(at: directory)
        for suite in [suiteName, standardSuiteName] { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    }

    var defaults: UserDefaults { UserDefaults(suiteName: suiteName)! }

    /// Fresh stores and a fresh coordinator over the same files, as a new launch has. `snapshot` replaces the fixture.
    func launch(snapshot: LegacySnapshot? = nil) -> (LegacyImportCoordinator, LegacyImportTargets) {
        let clock: @Sendable () -> Date = { now }
        let targets = LegacyImportTargets(
            favorites: FavoritesStore(directory: directory, now: clock),
            recentSearches: RecentSearchesStore(directory: directory, now: clock),
            recurringRides: RecurringRidesStore(directory: directory, now: clock),
            vouchers: VouchersStore(directory: directory, now: clock),
            liveRide: LiveRideStore(directory: directory),
            settings: SettingsStore(
                defaults: defaults, standardDefaults: UserDefaults(suiteName: standardSuiteName)!, directory: directory),
            bookkeeping: AppBookkeeping(defaults: defaults),
            alarms: ArrivalAlarmStore(directory: directory, legacySuiteName: suiteName),
            identities: DeviceIdentityStore(item: item)
        )
        let reader = legacy.reader
        let coordinator = LegacyImportCoordinator(
            targets: targets, ledgerDirectory: directory,
            isProtectedDataAvailable: { [unowned self] in self.protectedDataAvailable },
            legacyDefaults: { LegacyDefaults(appleLanguages: ["he"], syncedAppleLanguage: "he") },
            readSnapshot: {
                snapshot ?? LegacySnapshot.read(storage: reader, defaults: $0, now: now, deviceTimeZone: israel)
            }
        )
        return (coordinator, targets)
    }

    var rootFile: URL { legacy.storage.appending(path: AsyncStorageReader.fileName(forKey: "root")) }

    func sync(_ coordinator: LegacyImportCoordinator, _ targets: LegacyImportTargets, _ backend: Backend) -> DeviceSync {
        let rides = targets.recurringRides
        return DeviceSync(
            backend: backend, identities: targets.identities, lastSync: targets.bookkeeping,
            authority: coordinator.deviceSyncAuthority,
            rides: { try await rides.loadedRides() },
            inputs: { DeviceSyncInputs(locale: .hebrew, appVersion: "3.0.0", apnsToken: "apns", pushToStartToken: nil) })
    }
}

private let nativeRide = RecurringRide(
    id: "native", originId: 3700, destinationId: 4600, departureTime: "08:00", days: [1], leadMinutes: 5, mode: .notify)

@MainActor
struct LegacyImportCoordinatorTests {
    @Test func aLockedReadRetriesWithoutCountingAnAttempt() async throws {
        let harness = try Harness("current")
        let (coordinator, targets) = harness.launch()

        // Before the first unlock: the RN files can't be read
        setPermissions(0, harness.rootFile)
        await coordinator.run()
        #expect(coordinator.ledger?.attempts.isEmpty == true && coordinator.ledger?.done.isEmpty == true)
        #expect(!coordinator.gates.favorites.isResolved)
        // The (empty) native ride is loaded but isn't the rider's yet: an active-ride link must keep waiting
        #expect(targets.liveRide.status == .ready && !coordinator.gates.ride.isResolved)

        // Readable, but protected data is still off: standard defaults aren't trusted, so only the language waits
        setPermissions(0o644, harness.rootFile)
        harness.protectedDataAvailable = false
        await coordinator.run()
        #expect(targets.favorites.routes.map(\.id) == ["37004600", "46003700"])
        #expect(coordinator.gates.ride.resolution == .complete && targets.liveRide.ride.rideCount > 0)
        #expect(coordinator.ledger?.done.contains(LegacyStore.language.rawValue) == false)
        #expect(coordinator.ledger?.attempts.isEmpty == true)
        #expect(!coordinator.isFinished)

        harness.protectedDataAvailable = true
        await coordinator.run()
        #expect(targets.settings.language == .hebrew)
        #expect(coordinator.isFinished)
    }

    // Given-up data is never authoritative: no DELETE, telemetry off, tips from an empty baseline
    @Test func anUnreadableStoreIsGivenUpAfterFiveLaunchesWithoutBeingTrusted() async throws {
        let harness = try Harness("corrupt-root")
        for launch in 1...LegacyImportCoordinator.maxAttempts {
            let (coordinator, targets) = harness.launch()
            await coordinator.run()
            // A retry in the same process doesn't count
            await coordinator.run()
            #expect(coordinator.ledger?.attempts[LegacyStore.recurringRides.rawValue] == launch)
            let givenUp = launch == LegacyImportCoordinator.maxAttempts
            #expect(coordinator.ledger?.isResolved(.recurringRides) == givenUp)
            #expect(coordinator.currentDeviceSyncAuthority() == (givenUp ? .withoutDelete : .held))
            #expect(coordinator.gates.deviceSync.resolution == (givenUp ? .givenUp : nil))
            #expect(coordinator.gates.telemetry.decision == (givenUp ? TelemetryDecision(enabled: false, distinctId: "01939a6e-5c1b-7c2e-8f3a-0d4b5e6f7a8b") : nil))
            #expect(coordinator.gates.tips.resolution == (givenUp ? .givenUp : nil))
            #expect(targets.settings.settings.tips == TipLedger())
            guard givenUp else { continue }

            // The server may still hold the RN rides: an empty list holds, the rider's own rides sync
            let backend = Backend()
            let sync = harness.sync(coordinator, targets, backend)
            #expect(try await sync.syncNow() == .held)
            try targets.recurringRides.save(nativeRide)
            #expect(try await sync.syncNow() == .synced)
            #expect(backend.calls.withLock { $0 } == ["put"])
        }
    }

    @Test func aStoreIsDoneOnlyOnceItsWriteSucceeded() async throws {
        let harness = try Harness("current")
        // The favorites file can't be opened
        let blocked = harness.directory.appending(path: FavoritesStore.fileName)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)

        let (coordinator, targets) = harness.launch()
        await coordinator.run()
        #expect(coordinator.ledger?.done.contains(LegacyStore.favorites.rawValue) == false)
        #expect(coordinator.ledger?.attempts[LegacyStore.favorites.rawValue] == nil)
        #expect(!coordinator.gates.favorites.isResolved)
        #expect(coordinator.gates.tips.isResolved)

        try FileManager.default.removeItem(at: blocked)
        await coordinator.run()
        #expect(targets.favorites.routes.map(\.id) == ["37004600", "46003700"])
        #expect(coordinator.gates.favorites.resolution == .complete)
    }

    // After a finished import, a relaunch still waits for the native stores to load before syncing or publishing
    @Test func aRelaunchWaitsForTheNativeStoresToLoad() async throws {
        let harness = try Harness("current")
        let (first, _) = harness.launch()
        await first.run()
        #expect(first.isFinished)

        let files = [RecurringRidesStore.fileName, FavoritesStore.fileName].map { harness.directory.appending(path: $0) }
        for file in files { setPermissions(0, file) }
        let (coordinator, targets) = harness.launch()
        await coordinator.run()
        #expect(coordinator.currentDeviceSyncAuthority() == .held)
        #expect(!coordinator.gates.deviceSync.isResolved && !coordinator.gates.favorites.isResolved)
        let backend = Backend()
        #expect(try await harness.sync(coordinator, targets, backend).syncNow() == .held)
        #expect(backend.calls.withLock { $0 }.isEmpty)

        for file in files { setPermissions(0o644, file) }
        await coordinator.run()
        #expect(coordinator.gates.deviceSync.resolution == .complete && coordinator.gates.favorites.isResolved)
        #expect(targets.recurringRides.rides.map(\.id) == ["weekly", "later"])
    }

    @Test func aNativeRideAddedWhileRNStorageWasLockedKeepsTheRNRides() async throws {
        let harness = try Harness("current")
        let (coordinator, targets) = harness.launch()
        setPermissions(0, harness.rootFile)
        await coordinator.run()
        try targets.recurringRides.save(nativeRide)

        setPermissions(0o644, harness.rootFile)
        await coordinator.run()
        #expect(targets.recurringRides.rides.map(\.id) == ["native", "weekly", "later"])
    }

    @Test func aResetHoldsTheGatesUntilTheEraseAndCancelsTheImportForGood() async throws {
        let harness = try Harness("current")
        let (coordinator, targets) = harness.launch()
        // The RN files stay, so only the coordinator's marker keeps them out
        let elsewhere = harness.directory.appending(path: "no-rn-data")
        let reset = DataReset(
            stores: [targets.favorites, targets.recentSearches, targets.recurringRides, targets.vouchers, targets.liveRide],
            settings: targets.settings, bookkeeping: targets.bookkeeping, directory: harness.directory,
            legacy: LegacyStorageLocation(applicationSupport: elsewhere, documents: elsewhere),
            cancelPendingImport: { await coordinator.cancel() },
            didFinish: { try await coordinator.resetDidFinish() },
            cleanUp: {
                // The import was cancelled, but nothing may act on the old data before the erase
                await coordinator.run()
                #expect(!coordinator.gates.favorites.isResolved && !coordinator.gates.telemetry.gate.isResolved)
                #expect(coordinator.currentDeviceSyncAuthority() == .held)
            })

        let importing = Task { await coordinator.run() }
        try await reset.run()
        await importing.value
        await coordinator.run()
        #expect(targets.favorites.routes.isEmpty && targets.recurringRides.rides.isEmpty)
        #expect(coordinator.gates.favorites.resolution == .complete && coordinator.gates.tips.isResolved)
        #expect(coordinator.currentDeviceSyncAuthority() == .full)
        // Never known before the reset: off until the rider chooses
        #expect(coordinator.gates.telemetry.decision == TelemetryDecision(enabled: false, distinctId: nil))

        let (later, laterTargets) = harness.launch()
        await later.run()
        #expect(later.ledger?.cancelled == true && later.isFinished)
        #expect(laterTargets.favorites.routes.isEmpty)
        #expect(laterTargets.settings.settings == AppSettings())
    }

    @Test func deviceSyncSendsNothingWhileTheRecurringRidesAreUnresolved() async throws {
        let harness = try Harness("corrupt-root")
        let (coordinator, targets) = harness.launch()
        await coordinator.run()

        let backend = Backend()
        // The native list is empty and an identity is stored: an open gate would DELETE the device
        #expect(targets.recurringRides.rides.isEmpty)
        #expect(try await harness.sync(coordinator, targets, backend).syncNow() == .held)
        #expect(backend.calls.withLock { $0 }.isEmpty)
    }

    @Test func theAlarmTakesTheDevicesFireDatesAndTheRidesChoices() async throws {
        let harness = try Harness("current")
        let moved = IsraelTime.date(fromAPI: "2026-12-03T12:24:00")!
        let systemAlarmId = UUID()
        try ArrivalAlarmStore(directory: harness.directory, legacySuiteName: harness.suiteName).update { record in
            record.state = ArrivalAlarmState(
                rideId: "9c1f6b2e-4d7a-4f3e-9b8a-2e5d1c7f0a13", alarmId: UUID(uuidString: "C0FFEE00-1111-4222-8333-444455556666")!,
                stopText: "", stops: [ArrivalAlarmStop(train: 0, title: "", fireDate: moved, systemAlarmId: systemAlarmId)],
                sound: "wedding")
        }

        let (coordinator, targets) = harness.launch()
        await coordinator.run()
        let ride = targets.liveRide.ride
        let alarm = try #require(ride.arrivalAlarm)
        #expect(alarm.stops == [ArrivalAlarm.Stop(train: 0, fireDate: moved)])
        #expect(alarm.sound == "wedding")
        #expect(alarm.leadMinutes == 10)
        #expect(ride.arrivalAlarmStops == [0])
        #expect(ride.pendingArrivalAlarmRemoval == "4b1d0e2f-0000-4000-8000-000000000001")
        #expect(ride.rideCount == 12)
        // The system alarm ids stay in arrival-alarm.json
        let stored = try ArrivalAlarmStore(directory: harness.directory, legacySuiteName: harness.suiteName).update { $0 }
        #expect(stored.systemAlarmIds == [systemAlarmId])

        // Another alarm on the device: the RN fire dates stand
        let legacy = try #require(harness.legacy.snapshot().ride.value)
        let other = ArrivalAlarmState(
            rideId: "9c1f6b2e-4d7a-4f3e-9b8a-2e5d1c7f0a13", alarmId: UUID(), stopText: "",
            stops: [ArrivalAlarmStop(train: 0, title: "", fireDate: moved)])
        #expect(legacy.liveRide(device: other).arrivalAlarm == legacy.state.arrivalAlarm)
    }

    @Test func telemetryStaysOffWhileTheOptOutIsUnreadable() async throws {
        let harness = try Harness("corrupt-root")
        let (coordinator, _) = harness.launch()
        await coordinator.run()
        #expect(coordinator.ledger?.isResolved(.user) == false)
        #expect(!coordinator.gates.telemetry.gate.isResolved)
        #expect(coordinator.gates.telemetry.decision == nil && !coordinator.gates.telemetry.isEnabled)

        // Once read, the RN choice and PostHog id decide
        let current = try Harness("current")
        let (readable, _) = current.launch()
        await readable.run()
        #expect(
            try await readable.gates.telemetry.resolved()
                == TelemetryDecision(enabled: true, distinctId: "01939a6e-5c1b-7c2e-8f3a-0d4b5e6f7a8b"))
    }

    // `root.user` wins over `telemetry_disabled`, as in RN, even when the fallback was read launches earlier
    @Test func aLaterReadUserOptOutWinsOverTheFallback() async throws {
        let harness = try Harness("current")
        let (first, _) = harness.launch(snapshot: parse(root: #"{"user": "oops"}"#, ["telemetry_disabled": "false"]))
        await first.run()
        #expect(!first.gates.telemetry.gate.isResolved)

        let (later, targets) = harness.launch(
            snapshot: parse(root: #"{"user": {"disableTelemetry": true}}"#, ["telemetry_disabled": "false"]))
        await later.run()
        #expect(later.gates.telemetry.decision?.enabled == false)
        #expect(targets.settings.flags.disableTelemetry == true)
    }

    // RN's opt-out drops captures but still loads flags as the imported person; a Debug build sends nothing
    @Test func anOptedOutRiderStillLoadsFlagsButCapturesNothing() async throws {
        let harness = try Harness("current")
        let identity = #"{"version":"v1","content":{"anonymous_id":"anon-1","distinct_id":"rider-1","opted_out":true}}"#
        let (coordinator, _) = harness.launch(
            snapshot: parse(root: #"{"user": {"disableTelemetry": true}}"#, [".posthog-rn.json": identity]))
        await coordinator.run()
        let decision = try await coordinator.gates.telemetry.resolved()
        #expect(decision == TelemetryDecision(enabled: false, distinctId: "rider-1"))

        let optedOut = TelemetryMode(enabled: decision.enabled, allowedInBuild: true)
        #expect(!optedOut.capture && optedOut.featureFlags)
        let optedIn = TelemetryMode(enabled: true, allowedInBuild: true)
        #expect(optedIn.capture && optedIn.featureFlags)
        let debug = TelemetryMode(enabled: true, allowedInBuild: false)
        #expect(!debug.capture && !debug.featureFlags)
    }

    @Test func aCancelledWaiterStopsWaiting() async throws {
        let gate = ImportGate()
        let waiter = Task { try await gate.wait() }
        await Task.yield()
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        gate.resolve(.complete)
        #expect(try await gate.wait() == .complete)
    }
}
