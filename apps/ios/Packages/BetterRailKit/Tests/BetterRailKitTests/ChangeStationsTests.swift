import Foundation
import Testing

@testable import BetterRailKit

/// `alternative-change-stations.test.ts`
struct ChangeStationsTests {
    private func train(
        _ origin: Int, _ destination: Int, _ run: [Int], platforms: [Int] = [], times: [String] = []
    ) -> Train {
        RideFixture.train(0, origin, destination, run: RideFixture.run(run, platforms: platforms, times: times))
    }

    @Test func listsStationsBothTrainsCallAtExcludingTheCurrentChange() {
        // Board at 1, change at 4; the second train runs 9 -> 3 -> 4 -> 5 -> 6 and the rider gets off at 6
        let first = train(1, 4, [0, 1, 2, 3, 4, 5])
        let second = train(4, 6, [9, 3, 4, 5, 6, 7])
        #expect(ChangeStations.alternativeChangeStations(first, second) == ["3", "5"])
    }

    @Test func returnsNothingWhenTheRunsShareOnlyTheChangeStation() {
        #expect(ChangeStations.alternativeChangeStations(train(1, 4, [1, 2, 4]), train(4, 6, [4, 6])).isEmpty)
    }

    @Test func skipsStationsTheSecondTrainLeavesBeforeTheFirstGetsThere() {
        // Hadera -> Rishon: train 339 starts at Herzliya (3500) and loops back to Tel Aviv before 423 reaches Herzliya
        let first = train(
            3100, 3700, [3100, 3500, 3600, 3700], platforms: [1, 4, 2, 3], times: ["18:08", "18:27", "18:35", "18:42"]
        )
        let second = train(
            3700, 9800, [3500, 3600, 3700, 9800], platforms: [1, 4, 6, 1], times: ["18:03", "18:47", "18:54", "19:19"]
        )
        #expect(ChangeStations.alternativeChangeStations(first, second) == ["3600"])
    }

    @Test func skipsStationsWhereTheWaitIsTooShortToChangeTrains() {
        let first = train(1, 4, [1, 2, 3, 4], platforms: [1, 1, 1, 1], times: ["10:00", "10:10", "10:20", "10:30"])
        let second = train(4, 6, [2, 3, 4, 6], platforms: [2, 1, 1, 1], times: ["10:13", "10:24", "10:40", "10:50"])
        // Station 2: 3 minutes across platforms. Station 3: 4 minutes on the same platform.
        #expect(ChangeStations.alternativeChangeStations(first, second) == ["3"])
    }

    @Test func givesTheShorterWaitOnlyToKnownPlatformsAndAcrossAnIslandOnlyAtSavidor() {
        // 4 minutes at each: unknown platforms at 2, University's island at 3600, Savidor's island at 3700
        let first = train(
            1, 4, [1, 2, 3600, 3700, 4], platforms: [1, 0, 1, 3, 1],
            times: ["10:00", "10:10", "10:20", "10:30", "10:40"]
        )
        let second = train(
            4, 6, [2, 3600, 3700, 4, 6], platforms: [0, 2, 4, 1, 1],
            times: ["10:14", "10:24", "10:34", "10:50", "11:00"]
        )
        #expect(ChangeStations.alternativeChangeStations(first, second) == ["3700"])
    }

    @Test func handlesAChangeThatCrossesMidnight() {
        let first = train(1, 4, [1, 2, 4], times: ["23:40", "23:55", "00:10"])
        let second = train(4, 6, [2, 4, 6], times: ["00:05", "00:20", "00:40"])
        #expect(ChangeStations.alternativeChangeStations(first, second) == ["2"])
    }

    @Test func theStartStationIsTheFirstStopOfTheRunNotCancelled() {
        #expect(ChangeStations.trainStartStation(train(4, 6, [9, 3, 4, 5, 6])) == "9")
        var skipped = train(4, 6, [9, 3, 4, 5, 6])
        skipped.routeStations[0].cancelled = true
        #expect(ChangeStations.trainStartStation(skipped) == "3")
    }

    @Test func aCancelledTrainOrOneWithoutARunHasNoStartStation() {
        var cancelled = train(4, 6, [9, 3, 4])
        cancelled.isCancelled = true
        #expect(ChangeStations.trainStartStation(cancelled) == nil)
        #expect(ChangeStations.trainStartStation(train(4, 6, [])) == nil)
    }

    @Test func marksStationsWhereBothTrainsUseTheSamePlatform() {
        let first = train(1, 4, [1, 2, 3, 4], platforms: [1, 2, 3, 1])
        let second = train(4, 6, [2, 3, 4, 6], platforms: [2, 1, 1, 1])
        #expect(ChangeStations.easyPlatformChanges(first, second, stationIds: ["2", "3"]) == ["2": .same])
    }

    @Test func marksPlatformsSharingAnIsland() {
        // Savidor (3700): platforms 3 and 4 share an island, 2 and 3 don't
        let first = train(1, 4, [1, 3700, 4], platforms: [1, 3, 1])
        let across = train(4, 6, [3700, 4, 6], platforms: [4, 1, 1])
        let apart = train(4, 6, [3700, 4, 6], platforms: [2, 1, 1])
        #expect(ChangeStations.easyPlatformChanges(first, across, stationIds: ["3700"]) == ["3700": .across])
        #expect(ChangeStations.easyPlatformChanges(first, apart, stationIds: ["3700"]).isEmpty)
    }

    @Test func ignoresUnknownPlatforms() {
        let first = train(1, 4, [1, 2, 4], platforms: [1, 0, 1])
        let second = train(4, 6, [2, 4, 6], platforms: [0, 1, 1])
        #expect(ChangeStations.easyPlatformChanges(first, second, stationIds: ["2"]).isEmpty)
    }

    // replace-change-station.ts: the replacement keeps the boarding time when it can
    @Test func theReplacementBoardsAtTheSameTimeOrElseTheNextListedLater() throws {
        let departure = try RideFixture.now()
        let route = { (minutes: Int) in
            RideFixture.route([RideFixture.train(minutes, departure: departure.addingRideMinutes(minutes))])
        }
        let routes = [route(-10), route(20), route(10), route(0)]
        #expect(ReplaceChangeStation.replacement(in: routes, departureTime: departure) == route(0))
        #expect(ReplaceChangeStation.replacement(in: Array(routes.dropLast()), departureTime: departure) == route(20))
        #expect(ReplaceChangeStation.replacement(in: [route(-10)], departureTime: departure) == nil)
    }
}
