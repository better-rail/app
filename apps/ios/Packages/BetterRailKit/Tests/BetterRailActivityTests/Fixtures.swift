import Foundation
import Testing

/// JSON fixtures in `Tests/BetterRailActivityTests/Fixtures` (copied into the test bundle). The `live-activity-*` ones
/// come from apps/api's builders: regenerate them with `bun apps/ios/scripts/live-activity-fixtures.ts`.
enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }
}

/// A throwaway defaults suite, removed when the test ends.
func withDefaults<T>(_ body: (UserDefaults) async throws -> T) async rethrows -> T {
    let name = "BetterRailActivityTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    return try await body(defaults)
}
