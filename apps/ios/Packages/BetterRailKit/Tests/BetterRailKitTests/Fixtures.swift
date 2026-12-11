import Foundation
import Testing

/// JSON fixtures in `Tests/BetterRailKitTests/Fixtures` (copied into the test bundle).
enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }
}
