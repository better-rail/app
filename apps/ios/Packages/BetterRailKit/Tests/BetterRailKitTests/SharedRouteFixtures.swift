import Foundation
import Testing

@testable import BetterRailKit

/// A route in the shared fixtures (`apps/mobile/test/route-fixtures.ts`): Israel wall-clock times, one train per number.
struct RouteSpec: Decodable, Sendable {
    let departureTime: String
    let arrivalTime: String
    let trains: [Int]
    let delays: [Int]?

    func route() throws -> RouteItem {
        let departure = try fixtureTime(departureTime)
        let arrival = try fixtureTime(arrivalTime)
        let delays = delays ?? []
        let trains = self.trains.enumerated().map { index, number in
            Train(
                trainNumber: number, originStationId: 3700, destinationStationId: 2300, departureTime: departure,
                departureTimeString: departureTime, arrivalTime: arrival, arrivalTimeString: arrivalTime,
                originPlatform: 1, destinationPlatform: 1, delay: delays.indices.contains(index) ? delays[index] : 0
            )
        }
        return RouteItem(
            departureTime: departure, departureTimeString: departureTime, arrivalTime: arrival,
            arrivalTimeString: arrivalTime, trains: trains, delay: delays.first ?? 0
        )
    }
}

func fixtureTime(_ text: String) throws -> Date {
    try #require(IsraelTime.date(fromAPI: text), "fixture time \(text)")
}

func fixtureDay(_ text: String) throws -> Date {
    try #require(IsraelTime.day(fromAPI: text), "fixture date \(text)")
}

/// The checked-in copies of `apps/mobile/test/fixtures/*.json` must match the RN tests' files: rerun the generator.
struct SharedFixturesTests {
    static let directory = URL(filePath: #filePath).deletingLastPathComponent()
    static let source = directory.appending(path: "../../../../../mobile/test/fixtures").standardizedFileURL
    static let copies = directory.appending(path: "Fixtures/shared")

    private static func jsonFiles(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
            .filter { $0.hasSuffix(".json") }.sorted()
    }

    // Skipped where the repo isn't on disk (a device, or a test bundle built elsewhere)
    @Test(.enabled(if: FileManager.default.fileExists(atPath: source.path(percentEncoded: false))))
    func copiesMatchTheRNFixtures() throws {
        let names = try Self.jsonFiles(in: Self.source)
        #expect(try Self.jsonFiles(in: Self.copies) == names, "run `bun apps/ios/scripts/generate.ts`")
        for name in names {
            let copy = try? Data(contentsOf: Self.copies.appending(path: name))
            #expect(copy == (try Data(contentsOf: Self.source.appending(path: name))), "\(name) is stale")
        }
    }
}
