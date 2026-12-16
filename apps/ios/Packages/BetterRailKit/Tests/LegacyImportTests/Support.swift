import BetterRailKit
import Foundation
import Testing

@testable import LegacyImport

let israel = IsraelTime.timeZone
/// The fixtures' "now": 2026-12-03 12:00 in Israel
let now = IsraelTime.date(fromAPI: "2026-12-03T12:00:00")!

/// A copy of a fixture app container (`Fixtures/<name>`), so a test can change it.
final class Container {
    let url: URL

    init(_ fixture: String) throws {
        let source = try #require(Bundle.module.url(forResource: fixture, withExtension: nil, subdirectory: "Fixtures"))
        url = FileManager.default.temporaryDirectory.appending(path: "legacy-import-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: source, to: url)
    }

    deinit {
        // Undo any lock a test applied, outermost first, so the copy can be removed
        for folder in [storage.deletingLastPathComponent(), storage] { setPermissions(0o755, folder) }
        for file in (try? FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil)) ?? [] {
            setPermissions(0o644, file)
        }
        try? FileManager.default.removeItem(at: url)
    }

    var reader: AsyncStorageReader {
        AsyncStorageReader(
            applicationSupportDirectory: url.appending(path: "Library/Application Support"),
            documentsDirectory: url.appending(path: "Documents")
        )
    }

    var storage: URL {
        url.appending(path: "Library/Application Support/il.co.better-rail/RCTAsyncLocalStorage_V1")
    }

    func snapshot(_ defaults: LegacyDefaults = LegacyDefaults()) -> LegacySnapshot {
        LegacySnapshot.read(storage: reader, defaults: defaults, now: now, deviceTimeZone: israel)
    }
}

func setPermissions(_ permissions: Int, _ url: URL) {
    _ = try? FileManager.default.setAttributes(
        [.posixPermissions: permissions], ofItemAtPath: url.path(percentEncoded: false))
}

/// Parses a `root` blob and loose keys as they'd come out of AsyncStorage
func parse(
    root: String? = nil, _ plain: [String: String] = [:], defaults: LegacyDefaults = LegacyDefaults(),
    unreadable: [String: String] = [:], deviceTimeZone: TimeZone = israel
) -> LegacySnapshot {
    var values = plain
    values["root"] = root
    return LegacyParser.parse(
        AsyncStorageValues(values: values, unreadableKeys: unreadable), defaults: defaults, now: now,
        deviceTimeZone: deviceTimeZone
    )
}
