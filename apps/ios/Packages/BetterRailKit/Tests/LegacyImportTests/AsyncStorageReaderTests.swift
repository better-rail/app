import BetterRailKit
import Foundation
import Testing

@testable import LegacyImport

struct AsyncStorageReaderTests {
    @Test func readsInlineValuesAndValuesInMD5NamedFiles() throws {
        #expect(AsyncStorageReader.fileName(forKey: "root") == "63a9f0ea7bb98050796b649e85481845")
        #expect(AsyncStorageReader.fileName(forKey: ".posthog-rn.json") == "41860ab2366cdf6149835585b400cc6d")

        let container = try Container("current")
        let values = try #require(container.reader.read().value)
        // Values stay JSON text
        #expect(values.values["appLanguage"] == "\"he\"")
        #expect(values.values["root"]?.hasPrefix("{\"routePlan\"") == true)
        #expect(values.values[".posthog-rn.json"]?.hasPrefix("{\"version\":\"v1\"") == true)
        #expect(values.unreadableKeys.isEmpty)
    }

    // AsyncStorage copies Documents into Application Support and leaves the old copy behind
    @Test func applicationSupportWinsOverTheStaleDocumentsCopy() throws {
        let snapshot = try Container("current").snapshot()
        #expect(snapshot.language == .present(.hebrew))
        #expect(snapshot.favorites.value?.map(\.id) == ["37004600", "46003700"])
    }

    @Test func fallsBackToThePreV2DocumentsFolder() throws {
        let snapshot = try Container("pre-v2").snapshot()
        #expect(snapshot.language == .present(.arabic))
        #expect(snapshot.favorites.value?.map(\.id) == ["6806300"])
        #expect(snapshot.settings.value?.hideSlowTrains == true)
        #expect(snapshot.ride == .absent)
    }

    @Test func noStorageIsAbsent() throws {
        let empty = FileManager.default.temporaryDirectory.appending(path: "legacy-import-\(UUID().uuidString)")
        let reader = AsyncStorageReader(applicationSupportDirectory: empty, documentsDirectory: empty)
        #expect(reader.read() == .absent)
        let snapshot = LegacySnapshot.read(storage: reader, defaults: LegacyDefaults(), now: now)
        #expect(LegacyStore.allCases.allSatisfy { snapshot.status(of: $0) == .absent })
    }

    // A background launch before first unlock can't read data-protected files: that must never look empty
    @Test func aDataProtectedFileIsLockedNotEmpty() throws {
        let container = try Container("current")
        let root = container.storage.appending(path: AsyncStorageReader.fileName(forKey: "root"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path(percentEncoded: false))
        #expect(container.reader.read() == .locked)
        let snapshot = container.snapshot()
        #expect(LegacyStore.allCases.allSatisfy { snapshot.status(of: $0) == .locked })

        let manifest = container.storage.appending(path: "manifest.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: manifest.path(percentEncoded: false))
        #expect(container.reader.read() == .locked)
    }

    // Taking an unreadable folder for a missing one would read the stale Documents copy, or nothing
    @Test func aFolderThatCantBeInspectedIsLockedNotMissing() throws {
        let container = try Container("current")
        setPermissions(0, container.storage.deletingLastPathComponent())
        #expect(container.reader.storageDirectory() == .locked)
        #expect(container.reader.read() == .locked)
    }

    // The manifest says the value is in its own file: without that file the store is damaged, not empty
    @Test func aMissingValueFileIsUnreadable() throws {
        let container = try Container("current")
        try FileManager.default.removeItem(at: container.storage.appending(path: AsyncStorageReader.fileName(forKey: "root")))
        let snapshot = container.snapshot()
        #expect(snapshot.recurringRides.status == .unreadable)
        #expect(snapshot.favorites.status == .unreadable)
        #expect(snapshot.language == .present(.hebrew))
    }

    @Test func aCorruptManifestIsUnreadable() throws {
        let container = try Container("current")
        try Data("{\"root\":nu".utf8).write(to: container.storage.appending(path: "manifest.json"))
        let snapshot = container.snapshot()
        #expect(LegacyStore.allCases.allSatisfy { snapshot.status(of: $0) == .unreadable })
    }

    @Test func aCorruptRootLeavesItsStoresUnreadableAndTheLooseKeysRead() throws {
        let snapshot = try Container("corrupt-root").snapshot()
        let rootStores: [LegacyStore] = [
            .routePlan, .recentSearches, .favorites, .settings, .ride, .user, .vouchers, .recurringRides,
        ]
        #expect(rootStores.allSatisfy { snapshot.status(of: $0) == .unreadable })
        #expect(snapshot.language == .present(.russian))
        #expect(snapshot.posthog.value?.distinctId == "01939a6e-5c1b-7c2e-8f3a-0d4b5e6f7a8b")
    }
}
