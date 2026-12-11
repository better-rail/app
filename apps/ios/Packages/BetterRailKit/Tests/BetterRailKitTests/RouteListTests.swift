import Foundation
import Synchronization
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

    @Test func freshRoutesReachOnlySubscribersOfTheSameStationPair() throws {
        final class Calls: Sendable { let count = Mutex((same: 0, other: 0)) }
        let calls = Calls()
        let hub = FreshRoutes()
        let unsubscribe = hub.subscribe(originId: "3700", destinationId: "2300") { _ in calls.count.withLock { $0.same += 1 } }
        let unsubscribeOther = hub.subscribe(originId: "4600", destinationId: "3700") { _ in calls.count.withLock { $0.other += 1 } }
        let routes = [try route("2026-10-07T10:00", trains: [160], delay: 2)]

        hub.publish(originId: "3700", destinationId: "2300", routes: routes)
        hub.publish(originId: "3700", destinationId: "2300", routes: [])
        unsubscribe()
        unsubscribeOther()
        hub.publish(originId: "3700", destinationId: "2300", routes: routes)

        #expect(calls.count.withLock { $0.same } == 1)
        #expect(calls.count.withLock { $0.other } == 0)
    }

    @Test func aDeliveryForTheListsOldStationPairIsNotApplied() throws {
        final class Received: Sendable { let deliveries = Mutex<[FreshRoutesDelivery]>([]) }
        let received = Received()
        let hub = FreshRoutes()
        let unsubscribe = hub.subscribe(originId: "3700", destinationId: "2300") { delivery in
            received.deliveries.withLock { $0.append(delivery) }
        }
        defer { unsubscribe() }
        let shown = try route("2026-10-07T10:00", trains: [160], delay: 4)
        let results = [RouteSearchResult(routes: [shown], requestedTime: shown.departureTime, resolvedTime: shown.departureTime, resultType: .differentHour)]
        hub.publish(originId: "3700", destinationId: "2300", routes: [try route("2026-10-07T10:00", trains: [160], delay: 9)])
        let delivery = try #require(received.deliveries.withLock { $0.first })

        // Delivered after the list switched to another pair (whose routes may share ids): left alone
        #expect(RouteList.patch(results, with: delivery, originId: "4600", destinationId: "3700") == results)
        let patched = RouteList.patch(results, with: delivery, originId: "3700", destinationId: "2300")
        #expect(patched.map { $0.routes.map(\.delay) } == [[9]])
        #expect(patched[0].resultType == .differentHour)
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
}
