import Foundation
import Testing

/// JSON fixtures in `Tests/BetterRailKitTests/Fixtures` (copied into the test bundle).
enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    /// A fixture shared with the RN tests: `apps/mobile/test/fixtures`, copied into `Fixtures/shared` by the generator.
    static func shared<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/shared")
        )
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}
