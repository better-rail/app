import Foundation
import Testing

@testable import BetterRailKit

struct NextDeparturesTests {
    private func route(_ departure: String, delay: Int = 0, train: Int) throws -> RouteItem {
        try RouteSpec(departureTime: departure, arrivalTime: departure, trains: [train], delays: [delay]).route()
    }

    @Test func countsDelayedTrainsThatHaveNotLeft() async throws {
        let day = [
            try route("2026-12-13T09:40:00", train: 1),
            try route("2026-12-13T09:50:00", delay: 15, train: 2),
            try route("2026-12-13T10:20:00", train: 3),
        ]
        let found = try await NextDepartures.find(after: try fixtureTime("2026-12-13T10:00:00"), limit: 3) { _, _ in day }
        #expect(found.map(\.trainNumbers) == [[2], [3]])
    }

    @Test func rollsOverWhenTheDayHasNoTrainsLeft() async throws {
        let late = try route("2026-12-13T22:00:00", train: 1)
        let morning = try route("2026-12-14T06:00:00", train: 2)
        let found = try await NextDepartures.find(after: try fixtureTime("2026-12-13T23:30:00")) { date, _ in
            date == "2026-12-14" ? [morning] : [late]
        }
        #expect(found.map(\.trainNumbers) == [[2]])
    }

    @Test func ordersByExpectedDeparture() async throws {
        let late = try route("2026-12-13T10:00:00", delay: 30, train: 1)
        let onTime = try route("2026-12-13T10:10:00", train: 2)
        let found = try await NextDepartures.find(after: try fixtureTime("2026-12-13T09:55:00")) { _, _ in [late, onTime] }
        #expect(found.map(\.trainNumbers) == [[2], [1]])
    }

    @Test func keepsLookingPastCancelledTrains() async throws {
        var cancelled = try route("2026-12-13T10:10:00", train: 1)
        cancelled.isCancelled = true
        let day = [cancelled, try route("2026-12-13T10:40:00", train: 2)]
        let found = try await NextDepartures.find(after: try fixtureTime("2026-12-13T10:00:00"), limit: 1) { _, _ in day }
        #expect(found.map(\.trainNumbers) == [[1], [2]])
    }

    @Test func noTrainsForDaysIsEmpty() async throws {
        let found = try await NextDepartures.find(after: try fixtureTime("2026-12-13T10:00:00")) { _, _ in [] }
        #expect(found.isEmpty)
    }

    @Test func rollsOverPastDaysWithOnlyCancelledTrains() async throws {
        var first = try route("2026-12-13T12:00:00", train: 1)
        first.isCancelled = true
        var second = try route("2026-12-14T12:00:00", train: 2)
        second.isCancelled = true
        let running = try route("2026-12-15T12:00:00", train: 3)
        let found = try await NextDepartures.find(after: try fixtureTime("2026-12-13T10:00:00")) { [first, second] date, _ in
            switch date {
            case "2026-12-13": [first]
            case "2026-12-14": [second]
            default: [running]
            }
        }
        #expect(found.map(\.trainNumbers) == [[3]])
    }
}
