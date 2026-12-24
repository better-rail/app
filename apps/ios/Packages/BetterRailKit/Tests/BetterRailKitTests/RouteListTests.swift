import Foundation
import Testing

@testable import BetterRailKit

/// `route-list-query.test.ts` and `filterRouteData` in `settings.test.ts`; organize and filter vectors come from the
/// shared `route-list.json` and `route-filters.json`.
struct RouteListTests {
    // MARK: organize

    struct OrganizeFixture: Decodable {
        let organize: [OrganizeCase]
    }

    struct OrganizeCase: Decodable, Sendable, CustomTestStringConvertible {
        struct Result: Decodable, Sendable {
            let requestedTime: String
            let routes: [RouteSpec]
        }

        struct OvertakenBy: Decodable, Sendable {
            let departureTime: String
            let arrivalTime: String
            let trainNumbers: [Int]
        }

        /// A yyyy-MM-dd date header, or a route's train numbers and list-relative flags
        enum Row: Decodable, Sendable {
            case date(String)
            case route(trains: [Int], delay: Int?, isMuchLonger: Bool, isMuchShorter: Bool, overtakenBy: OvertakenBy?)

            private enum Keys: String, CodingKey { case trains, delay, isMuchLonger, isMuchShorter, overtakenBy }

            init(from decoder: any Decoder) throws {
                if let date = try? decoder.singleValueContainer().decode(String.self) {
                    self = .date(date)
                    return
                }
                let row = try decoder.container(keyedBy: Keys.self)
                self = .route(
                    trains: try row.decode([Int].self, forKey: .trains),
                    delay: try row.decodeIfPresent(Int.self, forKey: .delay),
                    isMuchLonger: try row.decode(Bool.self, forKey: .isMuchLonger),
                    isMuchShorter: try row.decode(Bool.self, forKey: .isMuchShorter),
                    overtakenBy: try row.decodeIfPresent(OvertakenBy.self, forKey: .overtakenBy)
                )
            }
        }

        let name: String
        let results: [Result]
        let expected: [Row]

        var testDescription: String { name }
    }

    /// What a row looks like to the fixture
    private enum Shape: Equatable {
        case date(Date)
        case route(trains: [Int], delay: Int, isMuchLonger: Bool, isMuchShorter: Bool, overtakenBy: OvertakingRoute?)
        /// Never expected: organize leaves grouping to `groupAlternatives`
        case alternativeHeader
    }

    @Test(arguments: try Fixture.shared("route-list", as: OrganizeFixture.self).organize)
    func organize(_ testCase: OrganizeCase) throws {
        let results = try testCase.results.map {
            let time = try fixtureTime($0.requestedTime)
            return RouteSearchResult(
                routes: try $0.routes.map { try $0.route() }, requestedTime: time, resolvedTime: time, resultType: .normal
            )
        }

        let rows: [Shape] = RouteList.organize(results).map {
            switch $0 {
            case .dateHeader(let day): .date(day)
            case .alternativeHeader: .alternativeHeader
            case .route(let route):
                .route(
                    trains: route.trainNumbers, delay: route.delay, isMuchLonger: route.isMuchLonger,
                    isMuchShorter: route.isMuchShorter, overtakenBy: route.overtakenBy
                )
            }
        }
        let expected: [Shape] = try testCase.expected.map {
            switch $0 {
            case .date(let date): .date(try fixtureDay(date))
            case .route(let trains, let delay, let isMuchLonger, let isMuchShorter, let overtakenBy):
                .route(
                    trains: trains, delay: delay ?? 0, isMuchLonger: isMuchLonger, isMuchShorter: isMuchShorter,
                    overtakenBy: try overtakenBy.map {
                        OvertakingRoute(
                            departureTime: try fixtureTime($0.departureTime), arrivalTime: try fixtureTime($0.arrivalTime),
                            trainNumbers: $0.trainNumbers
                        )
                    }
                )
            }
        }
        #expect(rows == expected)
    }

    // MARK: filter

    struct FilterFixture: Decodable {
        let groups: [FilterGroup]
    }

    struct FilterGroup: Decodable, Sendable, CustomTestStringConvertible {
        struct Spec: Decodable, Sendable {
            let legs: Int
            let isMuchLonger: Bool?
            let overtaken: Bool?
        }

        struct Case: Decodable, Sendable {
            let hideSlowTrains: Bool
            let maxChanges: Int?
            let expected: [String]
        }

        let name: String
        let routes: [String: Spec]
        let rows: [String]
        let cases: [Case]

        var testDescription: String { name }
    }

    @Test(arguments: try Fixture.shared("route-filters", as: FilterFixture.self).groups)
    func filter(_ group: FilterGroup) throws {
        let day = try fixtureTime("2026-01-05T08:00")
        let routes = group.routes.mapValues { spec in
            let trains = (0..<spec.legs).map {
                Train(
                    trainNumber: $0 + 1, originStationId: 3700, destinationStationId: 2300, departureTime: day,
                    departureTimeString: "", arrivalTime: day, arrivalTimeString: "", originPlatform: 1,
                    destinationPlatform: 1
                )
            }
            return RouteItem(
                departureTime: day, departureTimeString: "", arrivalTime: day, arrivalTimeString: "", trains: trains,
                isMuchLonger: spec.isMuchLonger ?? false,
                overtakenBy: spec.overtaken == true ? OvertakingRoute(departureTime: day, arrivalTime: day, trainNumbers: [5]) : nil
            )
        }
        func row(_ name: String) throws -> RouteListItem {
            if let date = IsraelTime.day(fromAPI: name) { return .dateHeader(date) }
            return .route(try #require(routes[name], "route \(name)"))
        }
        let data = try group.rows.map(row)

        for filters in group.cases {
            let filtered = RouteList.filter(data, hideSlowTrains: filters.hideSlowTrains, maxChanges: filters.maxChanges)
            #expect(filtered == (try filters.expected.map(row)), "\(filters)")
        }
    }

    // MARK: inline vectors

    private func route(_ departure: String, trains: [Int], delay: Int = 0) throws -> RouteItem {
        let time = try fixtureTime(departure)
        let legs = trains.map {
            Train(
                trainNumber: $0, originStationId: 3700, destinationStationId: 2300, departureTime: time,
                departureTimeString: departure, arrivalTime: time.addingTimeInterval(1200), arrivalTimeString: "",
                originPlatform: 1, destinationPlatform: 1, delay: delay
            )
        }
        return RouteItem(
            departureTime: time, departureTimeString: departure, arrivalTime: time.addingTimeInterval(1200),
            arrivalTimeString: "", trains: legs, delay: delay, isMuchShorter: true
        )
    }

    @Test func theListHidesTheSlowerChoiceButTheTimetableKeepsIt() throws {
        let fast = try route("2026-12-14T12:12", trains: [646, 320])
        var slow = try route("2026-12-14T12:12", trains: [646, 648])
        slow.arrivalTime = slow.arrivalTime.addingTimeInterval(15 * 60)
        let day = [fast, slow]
        let search = RouteSearchResult(routes: day, requestedTime: fast.departureTime, resolvedTime: fast.departureTime, resultType: .normal)
        #expect(RouteList.organize([search]).compactMap(\.route).map(\.trainNumbers) == [[646, 320]])
        // A live patch that cancels the faster change brings the other back
        var cancelled = fast
        cancelled.isCancelled = true
        var patched = search
        patched.routes = RouteList.patch(day, with: [cancelled])
        #expect(RouteList.organize([patched]).compactMap(\.route).map(\.trainNumbers) == [[646, 320], [646, 648]])
    }

    @Test func oneCrowdedCardDropsTheDashedLinesOfTheWholeList() throws {
        func rows(_ routes: [RouteItem]) -> [RouteListItem] { routes.map { .route($0) } }
        var direct = try route("2026-10-07T10:00", trains: [1])
        direct.isMuchShorter = false
        var change = try route("2026-10-07T10:30", trains: [2, 3])
        change.isMuchShorter = false
        #expect(RouteList.showsDashedLines(rows([direct, change]), hideSlowTrains: false))
        // A change and a delay crowd a card, and so do a change and a better-to-wait badge
        var delayed = change
        delayed.delay = 4
        #expect(!RouteList.showsDashedLines(rows([direct, delayed]), hideSlowTrains: false))
        var overtaken = change
        overtaken.overtakenBy = OvertakingRoute(departureTime: change.departureTime, arrivalTime: change.arrivalTime, trainNumbers: [1])
        #expect(!RouteList.showsDashedLines(rows([direct, overtaken]), hideSlowTrains: false))
        // The short-route badge only shows with the slow-trains filter off; a cancelled card shows only that it is
        var short = change
        short.isMuchShorter = true
        #expect(!RouteList.showsDashedLines(rows([short]), hideSlowTrains: false))
        #expect(RouteList.showsDashedLines(rows([short]), hideSlowTrains: true))
        delayed.isCancelled = true
        #expect(RouteList.showsDashedLines(rows([delayed]), hideSlowTrains: false))
    }

    @Test func patchUpdatesMatchingRoutesKeepingListRelativeFlags() throws {
        let tuesday = try route("2026-10-07T10:00", trains: [160], delay: 4)
        let wednesday = try route("2026-10-08T10:00", trains: [110], delay: 4)
        let untouched = try route("2026-10-08T11:00", trains: [112], delay: 4)
        var freshTuesday = try route("2026-10-07T10:00", trains: [160], delay: 2)
        freshTuesday.isMuchShorter = false

        let patched = RouteList.patch(
            [tuesday, wednesday, untouched], with: [freshTuesday, try route("2026-10-08T10:00", trains: [110], delay: 6)]
        )

        #expect(patched.map(\.delay) == [2, 6, 4])
        #expect(patched[0].trains[0].delay == 2)
        #expect(patched[0].isMuchShorter)
    }

    @Test func patchLeavesRoutesWithDifferentTrainsOrDepartureAlone() throws {
        let routes = [try route("2026-10-07T10:00", trains: [160, 520], delay: 4), try route("2026-10-07T10:00", trains: [161], delay: 4)]
        let patched = RouteList.patch(
            routes,
            with: [try route("2026-10-07T10:00", trains: [160, 530], delay: 2), try route("2026-10-07T11:00", trains: [161], delay: 2)]
        )
        #expect(patched.map(\.delay) == [4, 4])
    }

    @Test func scrollTargetLeavesRoomForALaterDaysPinnedHeader() throws {
        let today = try fixtureTime("2026-10-16T10:00")
        let tomorrow = try fixtureTime("2026-10-17T10:00")
        let list: [RouteListItem] = [
            .dateHeader(try fixtureDay("2026-10-16")), .route(try route("2026-10-16T10:00", trains: [1])),
            .dateHeader(try fixtureDay("2026-10-17")), .route(try route("2026-10-17T10:00", trains: [2])),
        ]
        #expect(RouteList.scrollTarget(list, index: 3, headerHeight: 40, today: today) == .init(index: 3, viewOffset: 40))
        // Today's header isn't pinned, and a header needs no room
        #expect(RouteList.scrollTarget(list, index: 1, headerHeight: 40, today: today) == .init(index: 1, viewOffset: 0))
        #expect(RouteList.scrollTarget(list, index: 2, headerHeight: 40, today: today) == .init(index: 2))
        #expect(RouteList.scrollTarget(list, index: 3, headerHeight: 40, today: tomorrow) == .init(index: 3, viewOffset: 0))
    }

    @Test func opensOnTheClosestTrainOrItsDateHeader() throws {
        let data: [RouteListItem] = [
            .dateHeader(try fixtureDay("2026-10-16")),
            .route(try route("2026-10-16T08:00", trains: [1])),
            .route(try route("2026-10-16T10:00", trains: [2])),
            .dateHeader(try fixtureDay("2026-10-17")),
            .route(try route("2026-10-17T06:00", trains: [3])),
        ]
        #expect(RouteList.initialScrollIndex(data, time: try fixtureTime("2026-10-16T09:50"), dateType: .departure) == 2)
        // The first train of a later day keeps its date header in view
        #expect(RouteList.initialScrollIndex(data, time: try fixtureTime("2026-10-16T23:00"), dateType: .departure) == 3)
        // By arrival, 10:20 is closest to 10:15 even though 10:00 departs earlier
        #expect(RouteList.initialScrollIndex(data, time: try fixtureTime("2026-10-16T10:15"), dateType: .arrival) == 2)
        #expect(RouteList.initialScrollIndex([], time: try fixtureTime("2026-10-16T10:15"), dateType: .departure) == nil)
    }

    @Test func opensAfterMidnightOnTheEveningBeforesTrains() throws {
        let data: [RouteListItem] = [
            .dateHeader(try fixtureDay("2026-12-09")),
            .route(try route("2026-12-09T23:41", trains: [780])),
            .dateHeader(try fixtureDay("2026-12-10")),
            .route(try route("2026-12-10T00:28", trains: [2])),
        ]
        let time = try fixtureTime("2026-12-10T00:30")
        #expect(RouteList.initialScrollIndex(data, time: time, dateType: .departure) == 0)
        #expect(RouteList.initialScrollIndex(data, time: time, dateType: .arrival) == 2)
    }

    @Test func theTopHourIsTheFirstRoutesFromTheTopRowDown() throws {
        let data: [RouteListItem] = [
            .dateHeader(try fixtureDay("2026-12-09")),
            .route(try route("2026-12-09T23:41", trains: [780])),
            .dateHeader(try fixtureDay("2026-12-10")),
            .route(try route("2026-12-10T05:28", trains: [2])),
            .route(try route("2026-12-10T06:10", trains: [4])),
        ]
        let searchedDay = try fixtureDay("2026-12-10")
        #expect(RouteList.topHour(data, topIndex: 2, from: searchedDay) == 5)
        #expect(RouteList.topHour(data, topIndex: 4, from: searchedDay) == 6)
        // The evening before isn't on the index
        #expect(RouteList.topHour(data, topIndex: 1, from: searchedDay) == nil)
    }

    /// Hiding slow trains shortens the list before the top row is measured again, which crashed 3.0.0 (101)
    @Test func theTopHourIsUnknownPastTheEndOfAListThatGotShorter() throws {
        let data: [RouteListItem] = [
            .dateHeader(try fixtureDay("2026-12-10")),
            .route(try route("2026-12-10T05:28", trains: [2])),
        ]
        let searchedDay = try fixtureDay("2026-12-10")
        #expect(RouteList.topHour(data, topIndex: 2, from: searchedDay) == nil)
        #expect(RouteList.topHour(data, topIndex: 40, from: searchedDay) == nil)
        #expect(RouteList.topHour([], topIndex: 1, from: searchedDay) == nil)
    }
}
