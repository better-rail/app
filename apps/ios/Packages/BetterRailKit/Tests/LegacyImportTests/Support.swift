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
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: storage.path(percentEncoded: false))
        for file in (try? FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil)) ?? [] {
            _ = try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path(percentEncoded: false))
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

/// Parses a `root` blob and loose keys as they'd come out of AsyncStorage
func parse(root: String? = nil, _ plain: [String: String] = [:], defaults: LegacyDefaults = LegacyDefaults())
    -> LegacySnapshot
{
    var values = plain
    values["root"] = root
    return LegacyParser.parse(AsyncStorageValues(values: values), defaults: defaults, now: now, deviceTimeZone: israel)
}
