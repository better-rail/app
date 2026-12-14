import Foundation
import Testing

@testable import BetterRailKit

/// `route-duration-flags.ts`: a change against a direct train needs only 15 minutes to count.
struct RouteDurationFlagsTests {
    private func route(_ departure: String, _ arrival: String, legs: Int) throws -> RouteItem {
        let dep = try #require(IsraelTime.date(fromAPI: "2026-12-13T\(departure)"))
        let arr = try #require(IsraelTime.date(fromAPI: "2026-12-13T\(arrival)"))
        let trains = (0..<legs).map { leg in
            Train(
                trainNumber: leg, originStationId: 3700, destinationStationId: 2300, departureTime: dep,
                departureTimeString: departure, arrivalTime: arr, arrivalTimeString: arrival, originPlatform: 1,
                destinationPlatform: 1
            )
        }
        return RouteItem(
            departureTime: dep, departureTimeString: departure, arrivalTime: arr, arrivalTimeString: arrival, trains: trains
        )
    }

    @Test func exchangeTwentyMinutesLongerIsMuchLonger() throws {
        let routes = RouteDurationFlags.apply(to: [
            try route("08:00:00", "09:00:00", legs: 1),
            try route("08:20:00", "09:40:00", legs: 2),
            // Two hours later: out of range
            try route("10:00:00", "11:00:00", legs: 1),
        ])
        #expect(routes.map(\.isMuchShorter) == [true, false, false])
        #expect(routes.map(\.isMuchLonger) == [false, true, false])
    }

    @Test func directTrainsNeedThirtyMinutes() throws {
        let routes = RouteDurationFlags.apply(to: [
            try route("08:00:00", "09:00:00", legs: 1),
            try route("08:20:00", "09:49:00", legs: 1),
            try route("08:40:00", "10:10:00", legs: 1),
        ])
        #expect(routes.map(\.isMuchLonger) == [false, false, true])
        #expect(routes.map(\.isMuchShorter) == [true, false, false])
    }

    /// Be'er Sheva → Bat Yam: the 12:12 changes at Rishon LeTsiyon - Moshe Dayan for 13:48, or at Ashdod for 14:03.
    @Test func dropsTheSlowerChoiceOfChangeForOneDeparture() throws {
        let kept = RouteNormalization.withoutSlowerAlternatives([
            try route("12:12:00", "13:48:00", legs: 2),
            try route("12:12:00", "14:03:00", legs: 2),
            try route("12:40:00", "14:27:00", legs: 2),
        ])
        #expect(kept.map(\.arrivalTimeString) == ["13:48:00", "14:27:00"])
        // Nothing to wait for once it's gone: the 12:12 doesn't overtake itself
        #expect(RouteDurationFlags.apply(to: kept).allSatisfy { $0.overtakenBy == nil })
    }

    @Test func keepsAlternativesThatAreNotSlower() throws {
        // Fewer changes at the same arrival wins
        let sameArrival = RouteNormalization.withoutSlowerAlternatives([
            try route("12:12:00", "13:52:00", legs: 1), try route("12:12:00", "13:52:00", legs: 2),
        ])
        #expect(sameArrival.map(\.trains.count) == [1])
        // More changes to arrive sooner is a real choice, and so are twins
        let choices = RouteNormalization.withoutSlowerAlternatives([
            try route("12:12:00", "13:52:00", legs: 1), try route("12:12:00", "13:42:00", legs: 2),
            try route("12:40:00", "14:00:00", legs: 2), try route("12:40:00", "14:00:00", legs: 2),
        ])
        #expect(choices.count == 4)
    }

    @Test func aCancelledAlternativeHidesNothing() throws {
        var fast = try route("12:12:00", "13:48:00", legs: 2)
        fast.isCancelled = true
        let kept = RouteNormalization.withoutSlowerAlternatives([fast, try route("12:12:00", "14:03:00", legs: 2)])
        #expect(kept.count == 2)
    }
}
