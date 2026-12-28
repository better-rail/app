import Foundation
import Testing

@testable import BetterRailKit

/// The night line (Android `AlternativeRoutesTest.kt`): Hadera West → Tel Aviv HaShalom has 00:05, then 04:01; the
/// server adds Hadera West → Savidor in between.
struct AlternativeRoutesTests {
    let savidor = AlternativeStations(originId: "3100", destinationId: "3700")

    private func at(_ hour: Int, _ minute: Int, day: Int = 9) throws -> Date {
        try fixtureTime(String(format: "2026-12-%02dT%02d:%02d", day, hour, minute))
    }

    private func route(
        _ departure: Date, minutes: Double, _ numbers: [Int], destination: Int, alternative: AlternativeStations?
    ) -> RouteItem {
        let arrival = departure.addingTimeInterval(minutes * 60)
        let trains = numbers.map {
            Train(
                trainNumber: $0, originStationId: 3100, destinationStationId: destination, departureTime: departure,
                departureTimeString: "", arrivalTime: arrival, arrivalTimeString: "", originPlatform: 1,
                destinationPlatform: 1
            )
        }
        return RouteItem(
            departureTime: departure, departureTimeString: "", arrivalTime: arrival, arrivalTimeString: "",
            trains: trains, alternative: alternative
        )
    }

    /// A train between the asked stations
    private func trip(_ departure: Date, minutes: Double, _ numbers: Int...) -> RouteItem {
        route(departure, minutes: minutes, numbers, destination: 4600, alternative: nil)
    }

    /// Another station's train, Savidor unless `stations` says otherwise
    private func night(
        _ departure: Date, minutes: Double, _ numbers: Int..., stations: AlternativeStations? = nil
    ) -> RouteItem {
        route(departure, minutes: minutes, numbers, destination: 3700, alternative: stations ?? savidor)
    }

    // MARK: Decoding and mapping

    private func travel(_ number: Int, _ departure: String, _ arrival: String, _ origin: Int, _ destination: Int) -> String {
        """
        {"departureTime":"\(departure)","arrivalTime":"\(arrival)","freeSeats":100,"trains":[{"trainNumber":\(number),\
        "orignStation":\(origin),"destinationStation":\(destination),"departureTime":"\(departure)",\
        "arrivalTime":"\(arrival)","originPlatform":2,"destPlatform":1}]}
        """
    }

    private var askedTravels: String {
        [
            travel(101, "2026-12-09T00:05:00", "2026-12-09T00:40:00", 3100, 4600),
            travel(105, "2026-12-09T04:01:00", "2026-12-09T04:36:00", 3100, 4600),
        ].joined(separator: ",")
    }

    private var alternativeTravels: String {
        [
            travel(201, "2026-12-09T01:01:00", "2026-12-09T01:30:00", 3100, 3700),
            travel(203, "2026-12-09T02:01:00", "2026-12-09T02:30:00", 3100, 3700),
            travel(205, "2026-12-09T03:01:00", "2026-12-09T03:30:00", 3100, 3700),
        ].joined(separator: ",")
    }

    private func response(alternative: String?) throws -> RailAPI.SearchResult {
        let field = alternative.map { #""alternative":\#($0),"# } ?? ""
        let json = #"{"result":{"travels":[\#(askedTravels)],"startFromIndex":0,\#(field)"numOfResultsToShow":5}}"#
        return try #require(try JSONDecoder().decode(RailAPI.SearchResponse.self, from: Data(json.utf8)).result)
    }

    private func mapped(_ result: RailAPI.SearchResult, withAlternative: Bool) throws -> [RouteItem] {
        RouteNormalization.routes(
            from: try #require(result.travels), alternative: result.alternative, withAlternative: withAlternative,
            requestDay: try fixtureDay("2026-12-09"), stations: try Stations.current.get())
    }

    @Test func theAlternativeTravelsAreParsedMarkedWithTheirStationsAndMergedByDeparture() throws {
        let result = try response(
            alternative: #"{"fromStation":3100,"toStation":3700,"travels":[\#(alternativeTravels)]}"#)
        #expect(result.alternative?.fromStation == 3100)
        #expect(result.alternative?.toStation == 3700)

        let routes = try mapped(result, withAlternative: true)
        #expect(routes.map { $0.trainNumbers } == [[101], [201], [203], [205], [105]])
        #expect(routes.map(\.alternative) == [nil, savidor, savidor, savidor, nil])
        #expect(routes[1].trains[0].destinationStationId == 3700)
        #expect(
            routes.filter { $0.alternative != nil }.allSatisfy {
                !$0.isMuchLonger && !$0.isMuchShorter && $0.overtakenBy == nil
            })
    }

    @Test func anAnswerWithoutTheFieldOrASearchThatDoesntWantItHasOnlyTheAskedTrains() throws {
        let old = try response(alternative: nil)
        #expect(old.alternative == nil)
        #expect(try mapped(old, withAlternative: true).map(\.trainNumbers) == [[101], [105]])

        let full = try response(
            alternative: #"{"fromStation":3100,"toStation":3700,"travels":[\#(alternativeTravels)]}"#)
        #expect(try mapped(full, withAlternative: false).map(\.trainNumbers) == [[101], [105]])
    }

    @Test func anUnreadableAlternativeIsLeftOutAndABrokenTravelInItSkipped() throws {
        let broken = try response(alternative: #"{"fromStation":"x","travels":[]}"#)
        #expect(broken.alternative == nil)
        #expect(broken.travels?.count == 2)

        let partly = try response(
            alternative: #"{"fromStation":3100,"toStation":3700,"travels":[{"departureTime":1},\#(alternativeTravels)]}"#)
        #expect(partly.alternative?.travels.count == 3)
    }

    @Test func aGTFSAnswerInIsraelRailwaysPlaceMarksAllItsRoutesUntilALiveRefreshBringsTheirs() throws {
        let time = try at(0, 0)
        let shown = { (routes: [RouteItem]) in
            RouteList.showsFallback([
                RouteSearchResult(routes: routes, requestedTime: time, resolvedTime: time, resultType: .normal)
            ])
        }
        let night = #"{"fromStation":3100,"toStation":3700,"travels":[\#(alternativeTravels)]}"#
        let json = #"{"result":{"travels":[\#(askedTravels)],"source":"gtfs","alternative":\#(night)}}"#
        let result = try #require(try JSONDecoder().decode(RailAPI.SearchResponse.self, from: Data(json.utf8)).result)
        #expect(result.source == "gtfs")

        let live = try mapped(result, withAlternative: true)
        #expect(!shown(live))
        let fallback = RouteNormalization.routes(
            from: try #require(result.travels), alternative: result.alternative, withAlternative: true,
            isFallback: true,
            requestDay: try fixtureDay("2026-12-09"), stations: try Stations.current.get())
        #expect(fallback.allSatisfy { $0.isFallback == true })
        // The same trains otherwise, so only the source differs
        #expect(!shown(RouteList.patch(fallback, with: live)))
        #expect(shown(RouteList.patch(live, with: fallback)))
    }

    @Test func mergingPutsTheOpenStationsTrainFirstOnATieAndKeepsTheSameListWhenTheresNothingToAdd() throws {
        let asked = [trip(try at(0, 5), minutes: 35, 101), trip(try at(4, 1), minutes: 35, 105)]
        #expect(RouteList.mergeAlternative(asked, []) == asked)
        let tie = night(try at(4, 1), minutes: 30, 207)
        #expect(RouteList.mergeAlternative(asked, [tie]).map(\.trainNumbers) == [[101], [207], [105]])
    }

    /// The night's trains to Savidor, hourly from 01:01 to 04:01
    private func nightRun() throws -> [RouteItem] {
        try [(1, 201), (2, 203), (3, 205), (4, 207)].map { night(try at($0.0, 1), minutes: 31, $0.1) }
    }

    @Test func aRunStaysWholeWhenAnAskedRouteRidesOneOfItsTrains() throws {
        // As on 2026-12-17: the 04:01 is at Savidor at 04:32, and the route to HaShalom on it goes on at 05:10
        let lastTrain = [
            trip(try at(0, 5), minutes: 36, 101), trip(try at(4, 1), minutes: 71, 207, 501),
            trip(try at(4, 55), minutes: 46, 107),
        ]
        let merged = RouteList.mergeAlternative(lastTrain, try nightRun())
        #expect(merged.map(\.trainNumbers) == [[101], [201], [203], [205], [207], [207, 501], [107]])

        // To University the route leaves at 03:01 and rides the 04:01 too: it follows the run, not its own train
        let middleTrain = [trip(try at(0, 5), minutes: 36, 101), trip(try at(3, 1), minutes: 177, 205, 207, 613)]
        let data = RouteList.groupAlternatives(
            RouteList.organize([result(middleTrain + (try nightRun()), requested: try at(0, 0))]))
        #expect(
            data.compactMap(\.route).map(\.trainNumbers) == [[101], [201], [203], [205], [207], [205, 207, 613]])
        #expect(data.filter { if case .alternativeHeader = $0 { true } else { false } }.count == 1)
        #expect(data.indices.filter { RouteList.endsAlternativeGroup(data, index: $0) } == [6])
        // 0 date, 1 00:05, 2 run header, 3 01:01, 4 02:01, 5 03:01, 6 04:01, 7 the 03:01 that rides it: one entry an hour
        #expect(RouteList.hourIndex(data, day: try fixtureDay("2026-12-09")).map(\.hour) == [0, 1, 2, 3, 4])
    }

    @Test func aTrainOfTheAskedStationsOwnStillEndsARunAndSoDoesADay() throws {
        // Not on any of the run's trains: the asked station has a train then, and each gap around it its own run
        let own = RouteList.mergeAlternative([trip(try at(2, 30), minutes: 36, 103)], try nightRun())
        #expect(own.map(\.trainNumbers) == [[201], [203], [103], [205], [207]])

        // A route on a train of the same number another day isn't riding this run's
        let nextDay = trip(try at(4, 1, day: 10), minutes: 71, 207, 501)
        let late = night(try at(23, 30), minutes: 31, 209)
        let early = night(try at(0, 30, day: 10), minutes: 31, 211)
        let rider = trip(try at(23, 30), minutes: 120, 209, 211)
        #expect(
            RouteList.inListOrder([rider, nextDay, late, early]).map(\.trainNumbers) == [[209], [209, 211], [211], [207, 501]])
    }

    // MARK: The list

    private func result(_ routes: [RouteItem], requested: Date) -> RouteSearchResult {
        RouteSearchResult(routes: routes, requestedTime: requested, resolvedTime: requested, resultType: .normal)
    }

    @Test func anotherStationsTrainsAreNeitherFlaggedNorComparedWithTheAskedOnes() throws {
        // Alone, the 01:10 would make the slow 01:00 much longer and the one to wait for
        let slow = trip(try at(1, 0), minutes: 90, 101)
        let fast = night(try at(1, 10), minutes: 20, 201)
        let routes = RouteList.organize([result([slow, fast], requested: try at(1, 0))]).compactMap(\.route)
        #expect(routes.map(\.trainNumbers) == [[101], [201]])
        #expect(routes.allSatisfy { !$0.isMuchLonger && !$0.isMuchShorter && $0.overtakenBy == nil })
        #expect(routes.map(\.alternative) == [nil, savidor])
    }

    @Test func consecutiveAlternativeTrainsShareOneHeaderWhichADateHeaderOrOtherStationsBreak() throws {
        let other = AlternativeStations(originId: "3700", destinationId: "2100")
        let data: [RouteListItem] = [
            .dateHeader(try fixtureDay("2026-12-09")),
            .route(trip(try at(0, 5), minutes: 35, 101)),
            .route(night(try at(1, 1), minutes: 30, 201)),
            .route(night(try at(2, 1), minutes: 30, 203)),
            .route(night(try at(3, 1), minutes: 30, 205)),
            .route(trip(try at(4, 1), minutes: 35, 105)),
            .route(night(try at(23, 30), minutes: 30, 207)),
            .dateHeader(try fixtureDay("2026-12-10")),
            .route(night(try at(0, 30, day: 10), minutes: 30, 209)),
            .route(night(try at(1, 30, day: 10), minutes: 30, 211, stations: other)),
        ]
        func header(_ index: Int, _ stations: AlternativeStations? = nil) throws -> RouteListItem {
            .alternativeHeader(stations ?? savidor, firstRouteId: try #require(data[index].route).id)
        }
        let grouped = RouteList.groupAlternatives(data)
        #expect(
            grouped == [
                data[0], data[1], try header(2), data[2], data[3], data[4], data[5], try header(6), data[6], data[7],
                try header(8), data[8], try header(9, other), data[9],
            ])
        // The container closes after the 03:01, the 23:30 and each run after midnight
        #expect(grouped.indices.filter { RouteList.endsAlternativeGroup(grouped, index: $0) } == [5, 8, 11, 13])
        // Headers are keyed apart, so the list can tell their rows apart
        #expect(Set(grouped.map(\.id)).count == grouped.count)
        // Already grouped, or nothing to group: the same rows
        #expect(RouteList.groupAlternatives(grouped) == grouped)
        let plain = [data[0], data[1], data[5]]
        #expect(RouteList.groupAlternatives(plain) == plain)
    }

    @Test func filtersApplyToAlternativeTrainsAndAHiddenTrainBetweenTwoRunsJoinsThem() throws {
        let data = RouteList.organize([
            result(
                [
                    night(try at(1, 1), minutes: 30, 201),
                    // Much longer than the 01:20 next to it
                    trip(try at(1, 30), minutes: 120, 101),
                    trip(try at(1, 20), minutes: 40, 102, 103),
                    night(try at(2, 1), minutes: 30, 203),
                    night(try at(3, 1), minutes: 60, 205, 206),
                ], requested: try at(1, 0))
        ])
        let direct = RouteList.groupAlternatives(RouteList.filter(data, hideSlowTrains: true, maxChanges: 0))
        let first = try #require(direct.compactMap(\.route).first)
        #expect(
            Array(direct.prefix(2)) == [
                .dateHeader(try fixtureDay("2026-12-09")), .alternativeHeader(savidor, firstRouteId: first.id),
            ])
        #expect(direct.compactMap(\.route).map { $0.trainNumbers[0] } == [201, 203])
        // Filtering an already grouped list drops its headers, for grouping again
        let regrouped = RouteList.groupAlternatives(
            RouteList.filter(RouteList.groupAlternatives(data), hideSlowTrains: true, maxChanges: 0))
        #expect(regrouped == direct)
    }

    @Test func theHeaderNamesWhicheverPickedStationsTheOpenOnesReplace() {
        // Hadera West → HaShalom becomes Hadera West → Savidor
        #expect(
            AlternativeStations(originId: "3100", destinationId: "3700").replaced(originId: "3100", destinationId: "4600")
                == .destination)
        // HaShalom → Hadera West becomes Savidor → Hadera West
        #expect(
            AlternativeStations(originId: "3700", destinationId: "3100").replaced(originId: "4600", destinationId: "3100")
                == .origin)
        // HaShalom → Bat Galim becomes Savidor → HaShmona
        #expect(
            AlternativeStations(originId: "3700", destinationId: "2100").replaced(originId: "4600", destinationId: "2200")
                == .both)
    }

    // MARK: Scrolling

    private func groupedNight() throws -> [RouteListItem] {
        RouteList.groupAlternatives([
            .dateHeader(try fixtureDay("2026-12-09")),
            .route(trip(try at(0, 5), minutes: 35, 101)),
            .route(night(try at(1, 1), minutes: 30, 201)),
            .route(night(try at(2, 1), minutes: 30, 203)),
            .dateHeader(try fixtureDay("2026-12-10")),
            .route(night(try at(1, 1, day: 10), minutes: 30, 207)),
        ])
    }

    @Test func theListOpensOnTheRunsHeaderWhenItsFirstTrainIsTheClosest() throws {
        let grouped = try groupedNight()
        // 0 date, 1 00:05, 2 header, 3 01:01, 4 02:01, 5 date, 6 header, 7 01:01
        #expect(RouteList.initialScrollIndex(grouped, time: try at(1, 0), dateType: .departure) == 2)
        #expect(RouteList.initialScrollIndex(grouped, time: try at(2, 0), dateType: .departure) == 4)
        // A later day's first run keeps its date in view too (by arrival: by departure, a list that starts the evening
        // before opens at the top)
        #expect(RouteList.initialScrollIndex(grouped, time: try at(1, 0, day: 10), dateType: .arrival) == 5)
        // The day's first train still opens on its date
        #expect(RouteList.scrollAnchor(grouped, index: 1) == 0)
    }

    @Test func aRunsHeaderScrollsWithItsFirstTrainsDay() throws {
        let grouped = try groupedNight()
        let today = try at(12, 0)
        #expect(RouteList.scrollTarget(grouped, index: 2, headerHeight: 40, today: today) == .init(index: 2, viewOffset: 0))
        #expect(RouteList.scrollTarget(grouped, index: 6, headerHeight: 40, today: today) == .init(index: 6, viewOffset: 40))
    }

    @Test func anotherStationsNightTrainsGetTheirHoursAndAJumpToARunsFirstTrainShowsItsHeader() throws {
        let data = RouteList.groupAlternatives([
            .dateHeader(try fixtureDay("2026-12-09")),
            .route(trip(try at(0, 5), minutes: 30, 101)),
            .route(night(try at(1, 1), minutes: 30, 201)),
            .route(night(try at(2, 1), minutes: 30, 203)),
            .route(trip(try at(4, 1), minutes: 30, 105)),
        ])
        // 0 date, 1 00:05, 2 run header, 3 01:01, 4 02:01, 5 04:01
        let entries = RouteList.hourIndex(data, day: try fixtureDay("2026-12-09"))
        #expect(
            entries == [
                HourIndexEntry(hour: 0, index: 1), HourIndexEntry(hour: 1, index: 3), HourIndexEntry(hour: 2, index: 4),
                HourIndexEntry(hour: 4, index: 5),
            ])
        #expect(entries.map { RouteList.scrollAnchor(data, index: $0.index) } == [0, 2, 4, 5])
    }

    // MARK: Search

    @Test func noDifferentHourWarningWhenTheClosestTrainIsAnotherStations() async throws {
        let requested = try at(2, 0)
        let asked = [trip(try at(0, 5), minutes: 35, 101), trip(try at(4, 1), minutes: 35, 105)]
        #expect(try await RouteSearch.search(requestedTime: requested) { _, _ in asked }.resultType == .differentHour)
        let withNight = RouteList.mergeAlternative(
            asked, [night(try at(1, 1), minutes: 30, 201), night(try at(2, 1), minutes: 30, 203)])
        let result = try await RouteSearch.search(requestedTime: requested) { _, _ in withNight }
        #expect(result.resultType == .normal)
        #expect(RouteList.warning(for: [result]) == nil)
    }

    @Test func differentHourWarningWhenEvenAnotherStationsClosestTrainIsFarFromTheAskedTime() async throws {
        let requested = try at(2, 0)
        let far = RouteList.mergeAlternative(
            [trip(try at(6, 0), minutes: 35, 101)], [night(try at(4, 21), minutes: 30, 201)])
        #expect(try await RouteSearch.search(requestedTime: requested) { _, _ in far }.resultType == .differentHour)
    }

    @Test func alternativeTrainsAloneDontCountAsTheDaysTrains() async throws {
        let requested = try at(2, 0)
        let tomorrow = trip(try at(6, 0, day: 10), minutes: 35, 111)
        let tonight = night(try at(2, 1), minutes: 30, 203)
        let result = try await RouteSearch.search(requestedTime: requested) { date, _ in
            date == "2026-12-09" ? [tonight] : [tomorrow]
        }
        #expect(result.resultType == .differentDate)
        #expect(result.routes == [tomorrow])
    }

    @Test func theEveningBeforesOpenStationTrainStillOnItsWayIsKept() async throws {
        // Asked at 00:30: the 23:50 from Savidor arrives at 00:40, after the asked time
        let requested = try at(0, 30)
        let lateNight = night(try at(23, 50, day: 8), minutes: 50, 199)
        let today = trip(try at(0, 45), minutes: 35, 101)
        let result = try await RouteSearch.search(requestedTime: requested) { date, _ in
            date == "2026-12-08" ? [lateNight] : [today]
        }
        #expect(result.routes.map(\.trainNumbers) == [[199], [101]])
        #expect(result.routes.first?.alternative == savidor)
    }
}

/// The open station's name in a train's departure / arrival label, from the night-trains design spec.
struct AlternativeLabelNameTests {
    let stations: Stations

    init() throws {
        stations = try Stations.current.get()
    }

    private func name(_ open: String, _ picked: String, _ language: AppLanguage) -> String? {
        stations.alternativeLabelName(of: open, replacing: picked, in: language)
    }

    @Test func savidorNextToHaShalomDropsTheSharedCity() {
        #expect(name("3700", "4600", .hebrew) == "סבידור מרכז")
        #expect(name("3700", "4600", .english) == "Savidor Center")
        #expect(name("3700", "4600", .russian) == "Мерказ - Центральная")
        // The city's spelling differs, so the full name
        #expect(name("3700", "4600", .arabic) == "تل ابيب – ساڤيدور المركز")
    }

    @Test func haShmonaNextToBatGalim() {
        #expect(name("2100", "2200", .hebrew) == "מרכז השמונה")
        #expect(name("2100", "2200", .english) == "Haifa Center - HaShmona")
    }

    @Test func oneWordAfterTheCityKeepsTheFullName() {
        #expect(name("3100", "3900", .hebrew) == "חדרה - מערב")
    }

    @Test func aNameWithoutASeparatorKeepsTheFullName() {
        #expect(name("3300", "3310", .hebrew) == "נתניה")
        #expect(name("400", "300", .hebrew) == "מודיעין - מרכז")
    }

    @Test func theRuleOnPlainNames() {
        #expect(AlternativeStations.labelName(of: "A - B C", replacing: " A  – D") == "B C")
        // Only the first separator splits
        #expect(AlternativeStations.labelName(of: "A – B - C", replacing: "A - D") == "B - C")
        #expect(AlternativeStations.labelName(of: "A-B C", replacing: "A - D") == "A-B C")
        #expect(AlternativeStations.labelName(of: "A - B ", replacing: "A - D") == "A - B")
        #expect(name("9999", "4600", .hebrew) == nil)
        #expect(name("3700", "9999", .english) == "Tel Aviv - Savidor Center")
    }
}
