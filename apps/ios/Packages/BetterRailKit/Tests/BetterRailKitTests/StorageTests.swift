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

    func setPermissions(_ permissions: Int, of url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    func remove() {
        try? setPermissions(0o755, of: directory)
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
        #expect(try await rides.importLegacy([legacy]) == .keptNative)
        #expect(rides.rides == [native])

        let ride = LiveRideStore(directory: temp.directory)
        await ride.load()
        try ride.update { $0.rideCount = 1 }
        #expect(try await ride.importLegacy(LiveRide(id: "rn-ride", rideCount: 5)) == .merged)
        #expect(ride.ride == LiveRide(rideCount: 5))
    }

    @Test func theSettingsImportKeepsNativeChangesAndCombinesTips() throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        var rn = AppSettings()
        rn.accentTheme = .haifa
        rn.hideSlowTrains = true
        rn.tips = TipLedger(totalTip: 10, recordedTipTransactionIds: ["a"])

        let fresh = SettingsStore(defaults: temp.defaults, standardDefaults: temp.standardDefaults)
        #expect(try fresh.importLegacy(settings: rn) == .imported)
        #expect(SettingsStore(defaults: temp.defaults, standardDefaults: temp.standardDefaults).settings == rn)

        let other = try TempStorage()
        defer { other.remove() }
        let store = SettingsStore(defaults: other.defaults, standardDefaults: other.standardDefaults)
        store.update { $0.accentTheme = .telAviv }
        store.recordTip("b", amount: 5)
        #expect(try store.importLegacy(settings: rn) == .merged)
        #expect(store.settings.accentTheme == .telAviv)
        #expect(!store.settings.hideSlowTrains)
        #expect(store.settings.tips == TipLedger(totalTip: 15, recordedTipTransactionIds: ["b", "a"]))

        store.setRoutePlan(RoutePlan(originId: "3700"))
        #expect(try store.importLegacy(routePlan: RoutePlan(originId: "4600", destinationId: "680")) == .keptNative)
        #expect(store.routePlan == RoutePlan(originId: "3700"))
    }

    @Test func theRoutePlanKeepsWritingDefaultRouteForTheIntent() throws {
        let temp = try TempStorage()
        defer { temp.remove() }
        let store = SettingsStore(defaults: temp.defaults, standardDefaults: temp.standardDefaults)

        store.setRoutePlan(RoutePlan(originId: "4600"))
        #expect(temp.defaults.object(forKey: "defaultRoute") == nil)
        store.setRoutePlan(RoutePlan(originId: "4600", destinationId: "680"))
        store.switchDirection()
        // The format IntentHandler reads: `array(forKey:) as? [String]`, origin first
        #expect(temp.defaults.array(forKey: "defaultRoute") as? [String] == ["680", "4600"])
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

        let settings = SettingsStore(defaults: temp.defaults, standardDefaults: temp.standardDefaults)
        settings.update { $0.accentTheme = .jerusalem }
        settings.setRoutePlan(RoutePlan(originId: "4600", destinationId: "680"))
        settings.setDisableTelemetry(true)
        settings.recordAppInstallIfNeeded()
        settings.setLanguage(.hebrew)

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
            stores: [favorites, vouchers, ride], settings: settings, defaults: temp.defaults, legacy: legacy,
            cancelPendingImport: { cancelled.value = true })
        try await reset.run()

        #expect(cancelled.value)
        #expect(!reset.isPending)
        for name in [FavoritesStore.fileName, VouchersStore.fileName, LiveRideStore.fileName] {
            #expect(!FileManager.default.fileExists(atPath: temp.file(name).path))
        }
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
        #expect(throws: StoreError.importClosed) { try settings.importLegacy(settings: AppSettings()) }
    }
}
