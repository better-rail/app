import Foundation
import Testing

@testable import BetterRailKit

/// A fresh directory and defaults suites, removed after the test
private struct TempStorage {
    let directory: URL
    let suiteName = "storage-tests-\(UUID().uuidString)"
    let standardSuiteName = "storage-tests-standard-\(UUID().uuidString)"

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "storage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var defaults: UserDefaults { UserDefaults(suiteName: suiteName)! }
    var standardDefaults: UserDefaults { UserDefaults(suiteName: standardSuiteName)! }

    func file(_ name: String) -> URL { directory.appending(path: name) }

    @MainActor func settings() -> SettingsStore {
        SettingsStore(defaults: defaults, standardDefaults: standardDefaults, directory: directory)
    }

    func setPermissions(_ permissions: Int, of url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    func remove() {
        try? setPermissions(0o755, of: directory)
        try? setPermissions(0o755, of: directory.appending(path: "Documents"))
        try? FileManager.default.removeItem(at: directory)
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        UserDefaults(suiteName: standardSuiteName)?.removePersistentDomain(forName: standardSuiteName)
    }
}

private func favorite(_ origin: String, _ destination: String, label: String? = nil) -> FavoriteRoute {
    FavoriteRoute(originId: origin, destinationId: destination, label: label)
}

@MainActor private final class Flag {
    var value = false
}

@MainActor
struct StorageTests {
    @Test func aFileThatCantBeDecodedIsUnreadableNotEmpty() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }

        let missing = FavoritesStore(directory: temp.directory)
        await missing.load()
        #expect(missing.status == .ready)
        #expect(missing.routes.isEmpty)

        let garbage = Data("{\"schemaVersion\":1,\"payload\":{\"rec".utf8)
        try garbage.write(to: temp.file(FavoritesStore.fileName))
        let store = FavoritesStore(directory: temp.directory)
        await store.load()

        #expect(store.status == .unreadable)
        #expect(throws: StoreError.unreadable) { try store.add(favorite("4600", "680")) }
        await #expect(throws: StoreError.unreadable) { try await store.importLegacy([favorite("4600", "680")]) }
        #expect(try Data(contentsOf: temp.file(FavoritesStore.fileName)) == garbage)

        // A newer build's file is left for it too
        let newer = Data("{\"schemaVersion\":2,\"nativeEdited\":true,\"payload\":{}}".utf8)
        try newer.write(to: temp.file(RecentSearchesStore.fileName))
        let searches = RecentSearchesStore(directory: temp.directory)
        await searches.load()
        #expect(searches.status == .unreadable)
        #expect(throws: StoreError.unreadable) { try searches.save(stationId: "4600") }
        #expect(try Data(contentsOf: temp.file(RecentSearchesStore.fileName)) == newer)
    }

    @Test func aFileThatCantBeOpenedYetIsUnavailableUntilItCan() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let writer = FavoritesStore(directory: temp.directory)
        await writer.load()
        try writer.add(favorite("4600", "680"))
        try await writer.save()

        // As before the first unlock: the file exists but can't be read
        let file = temp.file(FavoritesStore.fileName)
        try temp.setPermissions(0o000, of: file)
        let store = FavoritesStore(directory: temp.directory)
        await store.load()
        #expect(store.status == .unavailable)
        #expect(throws: StoreError.unavailable) { try store.add(favorite("3700", "680")) }

        try temp.setPermissions(0o600, of: file)
        await store.load()
        #expect(store.status == .ready)
        #expect(store.routes == [favorite("4600", "680")])
    }

    @Test func writesLandInOrderAndAFailedOneKeepsTheOldFile() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let store = FavoritesStore(directory: temp.directory)
        await store.load()
        let routes = (0..<20).map { favorite("\($0)", "680") }
        for route in routes { try store.add(route) }
        try await store.save()

        let reloaded = FavoritesStore(directory: temp.directory)
        await reloaded.load()
        #expect(reloaded.routes == routes)

        // The atomic write can't create its temporary file, so the old file stays whole
        try temp.setPermissions(0o555, of: temp.directory)
        try store.remove(id: routes[0].id)
        await #expect(throws: (any Error).self) { try await store.save() }
        #expect(store.storage.writeError != nil)

        let afterFailure = FavoritesStore(directory: temp.directory)
        await afterFailure.load()
        #expect(afterFailure.routes == routes)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: temp.directory.path)
        #expect(leftovers == [FavoritesStore.fileName])

        // `save()` retries the failed write
        try temp.setPermissions(0o755, of: temp.directory)
        try await store.save()
        let retried = FavoritesStore(directory: temp.directory)
        await retried.load()
        #expect(retried.routes == Array(routes.dropFirst()))
    }

    @Test func theImportReplacesAStoreOnlyUntilTheRiderChangesIt() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let rn = [favorite("4600", "680"), favorite("3700", "2300", label: "Work"), favorite("680", "4600")]

        let store = FavoritesStore(directory: temp.directory)
        #expect(try await store.importLegacy(rn) == .imported)
        #expect(store.routes == rn)
        #expect(!store.hasNativeEdits)

        // A retried import still replaces an untouched store
        #expect(try await store.importLegacy(Array(rn.prefix(1))) == .imported)
        #expect(store.routes == Array(rn.prefix(1)))

        try store.add(favorite("5000", "680"))
        try store.remove(id: rn[0].id)
        try await store.save()

        // The edit is on disk with the data, so a later launch's import sees it
        let relaunched = FavoritesStore(directory: temp.directory)
        await relaunched.load()
        #expect(relaunched.hasNativeEdits)
        #expect(try await relaunched.importLegacy(rn) == .merged)
        // The deleted favorite stays deleted; RN's others follow the rider's
        #expect(relaunched.routes == [favorite("5000", "680"), rn[1], rn[2]])
        #expect(try await relaunched.importLegacy(rn) == .keptNative)

        let rides = RecurringRidesStore(directory: temp.directory)
        await rides.load()
        let native = RecurringRide(
            id: "native", originId: 4600, destinationId: 680, departureTime: "08:00", days: [0], leadMinutes: 10,
            mode: .notify)
        try rides.save(native)
        let legacy = RecurringRide(
            id: "rn", originId: 3700, destinationId: 680, departureTime: "09:00", days: [1], leadMinutes: 10,
            mode: .auto)
        // RN rides the rider never had here follow theirs, up to the server's limit
        #expect(try await rides.importLegacy([legacy]) == .merged)
        #expect(rides.rides == [native, legacy])
        let many = (0..<RecurringRidesState.maxRides).map { index in
            RecurringRide(
                id: "rn-\(index)", originId: 3700, destinationId: 680, departureTime: "09:00", days: [1],
                leadMinutes: 10, mode: .auto)
        }
        try await rides.importLegacy(many)
        #expect(rides.rides.count == RecurringRidesState.maxRides && rides.rides.prefix(2) == [native, legacy])

        let ride = LiveRideStore(directory: temp.directory)
        await ride.load()
        try ride.update { $0.rideCount = 1 }
        #expect(try await ride.importLegacy(LiveRide(id: "rn-ride", rideCount: 5)) == .merged)
        #expect(ride.ride == LiveRide(rideCount: 5))
    }

    @Test func aRetriedImportKeepsAPhoneTheRiderCleared() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let rn = VouchersState(phone: "0501234567")
        let store = VouchersStore(directory: temp.directory)
        try await store.importLegacy(rn)
        #expect(store.phone == "0501234567")

        try store.setPhone("")
        try await store.importLegacy(rn)
        #expect(store.phone == "")
    }

    @Test func theSettingsImportKeepsOnlyThePreferencesTheRiderChanged() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        var rn = AppSettings()
        rn.accentTheme = .haifa
        rn.hideSlowTrains = true
        rn.profileCode = 3
        rn.trainSearchCount = 1

        let store = temp.settings()
        await store.load()
        try store.recordTrainSearch()
        try store.update { $0.accentTheme = .telAviv }
        #expect(try await store.importLegacy(settings: rn) == .merged)
        #expect(store.settings.accentTheme == .telAviv)
        // A search or a theme change doesn't drop RN's other preferences
        #expect(store.settings.hideSlowTrains && store.settings.profileCode == 3)
        #expect(store.settings.trainSearchCount == 1)

        try store.setRoutePlan(RoutePlan(originId: "3700"))
        #expect(
            try await store.importLegacy(routePlan: RoutePlan(originId: "4600", destinationId: "680")) == .keptNative)
        #expect(store.routePlan == RoutePlan(originId: "3700"))
    }

    @Test func tipsAreDurableAndARetriedImportCountsRNsOnce() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        var rn = AppSettings()
        // An older RN ledger: a total without transaction ids
        rn.tips = TipLedger(totalTip: 10)

        let store = temp.settings()
        await store.load()
        store.recordTip("b", amount: 5)
        try await store.persist()
        try await store.importLegacy(settings: rn)
        try await store.importLegacy(settings: rn)
        #expect(store.settings.tips == TipLedger(totalTip: 15, recordedTipTransactionIds: ["b"]))

        // The total and the ids come back together from one file
        let relaunched = temp.settings()
        await relaunched.load()
        #expect(relaunched.settings.tips == TipLedger(totalTip: 15, recordedTipTransactionIds: ["b"]))
    }

    @Test func theBusAppsTheRiderPickedSurviveARelaunchAndAnImportAndGoWithTheData() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let store = temp.settings()
        await store.load()
        #expect(store.settings.busTransitApp == nil)
        try store.update { $0.busTransitApp = .busNearby }

        let reopened = temp.settings()
        await reopened.load()
        #expect(reopened.settings.busTransitApp == .busNearby)
        // RN has no such settings to bring
        _ = try await reopened.importLegacy(settings: AppSettings())
        #expect(reopened.settings.busTransitApp == .busNearby)

        try await reopened.reset()
        #expect(reopened.settings.busTransitApp == nil)
        #expect(temp.defaults.object(forKey: SettingsStore.Key.busTransitApp) == nil)
    }

    @Test func theSeenUpdatesSurviveARelaunchAndAnImportAndGoWithTheData() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let store = temp.settings()
        await store.load()
        try store.markServiceUpdatesSeen(["works"])
        try store.markServiceUpdatesSeen(["works", "entrance"])
        // Bookkeeping, not a preference the rider changed
        #expect(store.editedKeys().isEmpty)

        let reopened = temp.settings()
        await reopened.load()
        #expect(reopened.settings.seenServiceUpdateIds == ["works", "entrance"])
        // RN has no such settings to bring
        #expect(try await reopened.importLegacy(settings: AppSettings()) == .imported)
        #expect(reopened.settings.seenServiceUpdateIds == ["works", "entrance"])

        try await reopened.reset()
        #expect(reopened.settings.seenServiceUpdateIds == [])
    }

    @Test func settingsArentReadOrWrittenBeforeProtectedDataIsAvailable() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        temp.defaults.set("haifa", forKey: SettingsStore.Key.accentTheme)
        // As before the first unlock: no protected file can be created
        try temp.setPermissions(0o555, of: temp.directory)

        let store = temp.settings()
        await store.load()
        #expect(store.status == .unavailable)
        #expect(throws: StoreError.unavailable) { try store.update { $0.accentTheme = .telAviv } }
        await #expect(throws: StoreError.unavailable) { try await store.importLegacy(settings: AppSettings()) }
        await #expect(throws: StoreError.unavailable) { try await store.persist() }

        try temp.setPermissions(0o755, of: temp.directory)
        await store.load()
        #expect(store.status == .ready)
        #expect(store.settings.accentTheme == .haifa)
    }

    @Test func preloadShowsTheSavedStationsBeforeTheStoreIsReady() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        temp.defaults.set("4600", forKey: SettingsStore.Key.routePlanOrigin)
        temp.defaults.set("680", forKey: SettingsStore.Key.routePlanDestination)

        let store = temp.settings()
        store.preload()
        #expect(store.routePlan == RoutePlan(originId: "4600", destinationId: "680"))
        #expect(store.status == .notLoaded)

        // A swap before the tips load lands, and the load keeps it
        try store.switchDirection()
        await store.load()
        #expect(store.routePlan == RoutePlan(originId: "680", destinationId: "4600"))
    }

    @Test func theRoutePlanKeepsWritingDefaultRouteForTheIntent() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let store = temp.settings()
        await store.load()

        try store.setRoutePlan(RoutePlan(originId: "4600"))
        #expect(temp.defaults.object(forKey: "defaultRoute") == nil)
        try store.setRoutePlan(RoutePlan(originId: "4600", destinationId: "680"))
        try store.switchDirection()
        // The format the widget's default route reads: `array(forKey:) as? [String]`, origin first
        #expect(temp.defaults.array(forKey: "defaultRoute") as? [String] == ["680", "4600"])
    }

    @Test func aChangeDuringAResetCantBringTheDataBack() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let store = FavoritesStore(directory: temp.directory)
        await store.load()
        try store.add(favorite("4600", "680"))

        let reset = Task { try await store.reset() }
        await Task.yield()
        #expect(throws: StoreError.resetting) { try store.add(favorite("3700", "680")) }
        try await reset.value
        try await store.save()

        #expect(!FileManager.default.fileExists(atPath: temp.file(FavoritesStore.fileName).path))
        let relaunched = FavoritesStore(directory: temp.directory)
        await relaunched.load()
        #expect(relaunched.routes.isEmpty)
    }

    @Test func deleteAllDataErasesTheStoresAndTheRNStorage() async throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let favorites = FavoritesStore(directory: temp.directory)
        let vouchers = VouchersStore(directory: temp.directory)
        let ride = LiveRideStore(directory: temp.directory)
        await favorites.load()
        try favorites.add(favorite("4600", "680"))
        try await favorites.save()
        try await ride.importLegacy(LiveRide(id: "ride", rideCount: 2))
        try Data("not json".utf8).write(to: temp.file(VouchersStore.fileName))
        await vouchers.load()
        #expect(vouchers.status == .unreadable)

        let settings = temp.settings()
        await settings.load()
        try settings.update { $0.accentTheme = .jerusalem }
        try settings.setRoutePlan(RoutePlan(originId: "4600", destinationId: "680"))
        try settings.setDisableTelemetry(true)
        try settings.recordAppInstallIfNeeded()
        try settings.setLanguage(.hebrew)
        settings.recordTip("a", amount: 5)
        try await settings.persist()

        let library = temp.directory.appending(path: "Library")
        let documents = temp.directory.appending(path: "Documents")
        let legacy = LegacyStorageLocation(applicationSupport: library, documents: documents)
        let rnDirectories = [legacy.asyncStorageDirectory, documents.appending(path: "RCTAsyncLocalStorage_V1")]
        for directory in rnDirectories {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: directory.appending(path: "manifest.json"))
        }
        let unrelated = documents.appending(path: "photo.jpg")
        try Data().write(to: unrelated)

        let cancelled = Flag()
        let reset = DataReset(
            stores: [favorites, vouchers, ride], settings: settings, directory: temp.directory, legacy: legacy,
            cancelPendingImport: { cancelled.value = true })

        // Documents can't be listed, so RN's folders there may survive: the reset fails and stays pending
        try temp.setPermissions(0o000, of: documents)
        await #expect(throws: DataResetError.self) { try await reset.run() }
        #expect(try reset.isPending())
        try temp.setPermissions(0o755, of: documents)
        try await reset.resumeIfInterrupted()

        #expect(cancelled.value)
        #expect(try !reset.isPending())
        let erased = [FavoritesStore.fileName, VouchersStore.fileName, LiveRideStore.fileName, SettingsStore.tipsFileName]
        for name in erased { #expect(!FileManager.default.fileExists(atPath: temp.file(name).path)) }
        #expect(favorites.routes.isEmpty && vouchers.status == .ready && ride.ride == LiveRide())
        for directory in rnDirectories { #expect(!FileManager.default.fileExists(atPath: directory.path)) }
        #expect(FileManager.default.fileExists(atPath: unrelated.path))

        #expect(settings.settings == AppSettings())
        #expect(settings.routePlan == RoutePlan())
        #expect(temp.defaults.object(forKey: "defaultRoute") == nil)
        #expect(settings.flags == AppFlags(disableTelemetry: true))
        #expect(settings.language == .hebrew)

        // An import still in flight can't bring anything back
        await #expect(throws: StoreError.importClosed) { try await favorites.importLegacy([favorite("4600", "680")]) }
        await #expect(throws: StoreError.importClosed) { try await settings.importLegacy(settings: AppSettings()) }
    }
}
