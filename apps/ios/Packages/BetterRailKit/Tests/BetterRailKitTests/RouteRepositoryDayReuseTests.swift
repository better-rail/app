import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// The day's timetable under the searches: which requests read a day already fetched and which still download their
/// own, and that either way the result is the one a search with nothing cached gets (Android
/// `RouteRepositoryDayReuseTest.kt`).
struct RouteRepositoryDayReuseTests {
    /// Answers as the server does (apps/api `rail-api.ts`, `rail-via.ts`, `alternative-stations.ts`): the whole day for
    /// any hour from 04:00 with a train after it, the next day's trains too when asked after the last one, the hour as
    /// asked before 04:00, and through a change station an overnight connection from 18:00.
    final class Server: Sendable {
        static let daytime = ["06:15", "08:15", "12:15", "17:15", "23:10"]

        let asked = Mutex<[String]>([])
        let platform = Mutex(1)
        /// Whether the change station's connection after midnight is found
        let overnight = Mutex(true)
        /// Holds every answer until the test opens it
        let gate: QueryGate<Bool>?

        init(gated: Bool = false) {
            gate = gated ? QueryGate() : nil
        }

        var count: Int { asked.withLock { $0.count } }

        func travel(_ date: String, _ hour: String, from: Int, to: Int) throws -> RouteItem {
            let departure = try fixtureTime("\(date)T\(hour)")
            let arrival = departure.addingTimeInterval(56 * 60)
            let arrivalString = RouteSearch.apiDateAndHour(arrival)
            let number = (Int(hour.prefix(2)) ?? 0) * 100 + (Int(hour.suffix(2)) ?? 0)
            let train = Train(
                trainNumber: number, originStationId: from, destinationStationId: to, departureTime: departure,
                departureTimeString: "\(date)T\(hour):00", arrivalTime: arrival,
                arrivalTimeString: "\(arrivalString.date)T\(arrivalString.hour):00",
                originPlatform: platform.withLock { $0 }, destinationPlatform: 1)
            return RouteItem(
                departureTime: departure, departureTimeString: train.departureTimeString, arrivalTime: arrival,
                arrivalTimeString: train.arrivalTimeString, trains: [train], delay: 0)
        }

        var getDay: RouteRepository.GetDay {
            { originId, destinationId, date, hour, viaStation in
                self.asked.withLock { $0.append("\(date) \(hour)\(viaStation.map { " via \($0)" } ?? "")") }
                if let gate = self.gate { _ = try await gate.wait() }
                let from = try #require(Int(originId))
                let to = try #require(Int(destinationId))
                let day = try fixtureDay(date)
                let tomorrow = try #require(IsraelTime.calendar.date(byAdding: .day, value: 1, to: day))
                let next = RouteSearch.apiDateAndHour(tomorrow).date
                func trains(_ date: String, _ hours: [String]) throws -> [RouteItem] {
                    try hours.map { try self.travel(date, $0, from: from, to: to) }
                }
                let today = try trains(date, Self.daytime)
                let asked = try fixtureTime("\(date)T\(hour)")
                // What the answer comes with, and what of it the app lists: the asked date and the night after it
                var travels = today
                var listed = today
                if viaStation != nil {
                    // Joined at the change station: a train that connects after midnight is found only from 18:00
                    if hour >= "18:00", self.overnight.withLock({ $0 }) { travels += try trains(next, ["00:40"]) }
                    listed = travels
                } else if hour < "04:00" {
                    // Sent to the rail API as asked, which answers a night hour with its own trains
                    travels = try trains(date, ["03:30"]) + today
                    listed = travels
                } else if !today.contains(where: { $0.departureTime >= asked }) {
                    // After the day's last train the rail API adds the next day's
                    travels = today + (try trains(next, ["00:30"] + Self.daytime))
                    listed = today + (try trains(next, ["00:30"]))
                }
                // The night line's trains from the open station, which only the route list shows
                var alternative: [RouteItem] = []
                if viaStation == nil, from == 4600 {
                    var night = try self.travel(date, "02:05", from: 3700, to: to)
                    night.alternative = AlternativeStations(originId: "3700", destinationId: destinationId)
                    alternative = [night]
                }
                return DayTimetable(
                    routes: listed, alternative: alternative, lastDeparture: travels.map(\.departureTime).max(),
                    lastDepartureOnDay: today.map(\.departureTime).max())
            }
        }
    }

    let clock = QueryTestClock()

    func repository(_ server: Server) -> RouteRepository {
        RouteRepository(client: QueryClient(clock: clock), getDay: server.getDay)
    }

    func at(_ hour: String, day: String = "2026-12-13") throws -> Date { try fixtureTime("\(day)T\(hour)") }

    func searched(
        _ repository: RouteRepository, _ hour: String, origin: String = "3700"
    ) async throws -> RouteSearchResult {
        let search = Recorder(
            await repository.prefetchSearch(originId: origin, destinationId: "2300", time: try at(hour)))
        try await until("the \(hour) search") { search.last?.data != nil && search.last?.isFetching == false }
        search.cancel()
        return try #require(search.last?.data)
    }

    /// What a search with nothing cached gets
    func uncached(_ hour: String, origin: String = "3700") async throws -> RouteSearchResult {
        try await searched(repository(Server()), hour, origin: origin)
    }

    /// The day route details read for `route`
    func trip(_ repository: RouteRepository, _ route: RouteItem, origin: String = "3700") async throws -> [RouteItem] {
        let details = Recorder(await repository.details(of: route, originId: origin, destinationId: "2300"))
        try await until("the trip's day") { details.last?.data?.dayRoutes.isEmpty == false }
        details.cancel()
        return try #require(details.last?.data?.dayRoutes)
    }

    func departures(_ routes: [RouteItem]) -> [String] { routes.map(\.departureTimeString) }

    @Test func anotherTimeOnADayAlreadySearchedReadsThatDay() async throws {
        let server = Server()
        let routes = repository(server)

        let morning = try await searched(routes, "08:00")
        let afternoon = try await searched(routes, "15:00")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 08:00"])
        #expect(afternoon == (try await uncached("15:00")))
        // Each result is its own time's: what it was asked for, and how far its nearest train is from it
        #expect(afternoon.requestedTime == (try at("15:00")))
        #expect(afternoon.resultType == .differentHour)
        #expect(morning.resultType == .normal)
    }

    @Test func aSearchBeforeFourDownloadsItsOwnHour() async throws {
        let server = Server()
        let routes = repository(server)

        _ = try await searched(routes, "04:00")
        let night = try await searched(routes, "03:59")
        // Its own hour, and the evening before for the trains still on their way
        #expect(Set(server.asked.withLock { $0 }) == ["2026-12-13 04:00", "2026-12-13 03:59", "2026-12-12 12:00"])
        #expect(night == (try await uncached("03:59")))
        #expect(departures(night.routes).contains("2026-12-13T03:30:00"))

        // Nor is one night hour another's; the evening before is a whole day asked at noon, already here
        _ = try await searched(routes, "03:58")
        #expect(server.asked.withLock { $0 }.last == "2026-12-13 03:58")
        #expect(server.count == 4)
        // And the night's answer isn't the day's
        #expect(try await searched(routes, "09:00") == (try await uncached("09:00")))
        #expect(server.count == 4)
    }

    @Test func aChangeStationSearchIsItsOwnHours() async throws {
        let server = Server()
        let routes = repository(server)
        func via(_ repository: RouteRepository, _ hour: String) async throws -> [RouteItem] {
            try await repository.websiteTrip(
                originId: "3700", destinationId: "2300", time: try at(hour), viaStationId: "4600")
        }

        let before = try await via(routes, "17:59")
        let from = try await via(routes, "18:00")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 17:59 via 4600", "2026-12-13 18:00 via 4600"])
        // From 18:00 the server also finds the connection after midnight
        #expect(!departures(before).contains("2026-12-14T00:40:00"))
        #expect(departures(from).contains("2026-12-14T00:40:00"))
        #expect(from == (try await via(repository(Server()), "18:00")))

        // The same request within the minute is shared: the picker's replacement reads the day just fetched
        let current = try server.travel("2026-12-13", "18:00", from: 3700, to: 2300)
        let replacement = try await routes.changeStationRoute(
            for: current, originId: "3700", destinationId: "2300", viaStationId: "4600")
        #expect(replacement?.departureTimeString == "2026-12-13T23:10:00")
        #expect(server.count == 2)
        // A search through a change station is never the pair's own day
        _ = try await searched(routes, "18:00")
        #expect(server.asked.withLock { $0 }.last == "2026-12-13 18:00")
    }

    @Test func aSearchAfterTheLastTrainDownloadsItsOwnHour() async throws {
        let server = Server()
        let routes = repository(server)

        _ = try await searched(routes, "10:00")
        let late = try await searched(routes, "23:30")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 10:00", "2026-12-13 23:30"])
        // The next day's first train, which the day's own answer lacks
        #expect(departures(late.routes).contains("2026-12-14T00:30:00"))
        #expect(late == (try await uncached("23:30")))

        // Another late minute is another request, and neither answer stands in for the day's
        _ = try await searched(routes, "23:40")
        #expect(server.asked.withLock { $0 }.last == "2026-12-13 23:40")
        #expect(try await searched(routes, "11:00") == (try await uncached("11:00")))
        #expect(server.count == 3)
    }

    @Test func anAnswerAfterTheLastTrainIsNotTakenForTheDays() async throws {
        let server = Server()
        let routes = repository(server)

        _ = try await searched(routes, "23:30")
        let morning = try await searched(routes, "10:00")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 23:30", "2026-12-13 10:00"])
        #expect(morning == (try await uncached("10:00")))
        #expect(!departures(morning.routes).contains("2026-12-14T00:30:00"))
    }

    /// A pair the server adds changes to (apps/api `rail-shortcuts.ts`): the rail API's last listed train leaves at 22:30,
    /// and the server adds a change at 22:45, after deciding which trains to list. Its answers are decoded and mapped
    /// as the app's own are, which is where an added change is told from a listed train.
    final class AddingServer: Sendable {
        static let daytime = ["06:15", "08:15", "12:15", "17:15", "22:30"]

        let asked = Mutex<[String]>([])
        /// False for a server from before it marked them
        let marksAdded: Bool

        init(marksAdded: Bool = true) {
            self.marksAdded = marksAdded
        }

        static func travel(_ date: String, _ hour: String, from: Int, to: Int, mark: String = "") -> String {
            let departure = "\(date)T\(hour):00"
            let arrival = "\(date)T\(hour.prefix(3))\((Int(hour.suffix(2)) ?? 0) + 10):00"
            let number = (Int(hour.prefix(2)) ?? 0) * 100 + (Int(hour.suffix(2)) ?? 0)
            return """
                {"departureTime":"\(departure)","arrivalTime":"\(arrival)","freeSeats":0,\(mark)"trains":[{\
                "trainNumber":\(number),"orignStation":\(from),"destinationStation":\(to),\
                "departureTime":"\(departure)","arrivalTime":"\(arrival)","routeStations":[]}]}
                """
        }

        var getDay: RouteRepository.GetDay {
            { originId, destinationId, date, hour, _ in
                self.asked.withLock { $0.append("\(date) \(hour)") }
                let from = try #require(Int(originId))
                let to = try #require(Int(destinationId))
                let day = try fixtureDay(date)
                let tomorrow = try #require(IsraelTime.calendar.date(byAdding: .day, value: 1, to: day))
                let next = RouteSearch.apiDateAndHour(tomorrow).date
                var travels = Self.daytime.map { Self.travel(date, $0, from: from, to: to) }
                // After the rail API's last train the next day's are listed too: the change added below doesn't count
                if !Self.daytime.contains(where: { $0 >= hour }) {
                    travels += (["00:30"] + Self.daytime).map { Self.travel(next, $0, from: from, to: to) }
                }
                let mark = self.marksAdded ? #""isAdded":true,"# : ""
                travels.insert(Self.travel(date, "22:45", from: from, to: to, mark: mark), at: Self.daytime.count)
                let json = #"{"result":{"travels":["# + travels.joined(separator: ",") + "]}}"
                let response = try JSONDecoder().decode(RailAPI.SearchResponse.self, from: Data(json.utf8))
                return RouteNormalization.day(
                    from: try #require(response.result?.travels), alternative: nil, requestDay: day,
                    stations: try Stations.current.get())
            }
        }
    }

    func repository(_ server: AddingServer) -> RouteRepository {
        RouteRepository(client: QueryClient(clock: clock), getDay: server.getDay)
    }

    @Test func aSearchAfterTheLastListedTrainDownloadsItsOwnHourThoughAnAddedChangeLeavesLater() async throws {
        let server = AddingServer()
        let routes = repository(server)

        let morning = try await searched(routes, "10:00")
        #expect(departures(morning.routes).contains("2026-12-13T22:45:00"))
        // The server decided on the rail API's own trains: 22:40 is after the last of them, whatever it added later
        let late = try await searched(routes, "22:40")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 10:00", "2026-12-13 22:40"])
        #expect(departures(late.routes).contains("2026-12-13T22:45:00"))
        #expect(departures(late.routes).contains("2026-12-14T00:30:00"))
        #expect(late == (try await searched(repository(AddingServer()), "22:40")))
    }

    @Test func aSearchBeforeTheLastListedTrainReadsTheDayOfAPairWithAddedChanges() async throws {
        let server = AddingServer()
        let routes = repository(server)

        _ = try await searched(routes, "10:00")
        let evening = try await searched(routes, "22:20")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 10:00"])
        #expect(departures(evening.routes).contains("2026-12-13T22:45:00"))
        #expect(evening == (try await searched(repository(AddingServer()), "22:20")))
    }

    @Test func anAnswerAfterTheLastListedTrainWithALaterAddedChangeIsNotTakenForTheDays() async throws {
        let server = AddingServer()
        let routes = repository(server)

        // It has a journey on the asked day after the asked time, but only the one the server added
        _ = try await searched(routes, "22:40")
        let morning = try await searched(routes, "10:00")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 22:40", "2026-12-13 10:00"])
        #expect(!departures(morning.routes).contains("2026-12-14T00:30:00"))
        #expect(morning == (try await searched(repository(AddingServer()), "10:00")))
    }

    @Test func anAnswerOfAServerThatMarksNoAddedChangeIsReadAsBefore() async throws {
        let server = AddingServer(marksAdded: false)
        let routes = repository(server)

        // Nothing tells the added change from a listed train, so it counts as one
        _ = try await searched(routes, "10:00")
        _ = try await searched(routes, "22:40")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 10:00"])

        let other = repository(server)
        _ = try await searched(other, "22:40")
        _ = try await searched(other, "10:00")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 10:00", "2026-12-13 22:40"])
    }

    @Test func anAnswerAfterTheLastTrainIsReadAgainForUnderAMinute() async throws {
        let server = Server()
        let routes = repository(server)

        let late = try await searched(routes, "23:30")
        clock.advance(by: 59)
        #expect(try await searched(routes, "23:30") == late)
        #expect(server.count == 1)
        clock.advance(by: 1)
        _ = try await searched(routes, "23:30")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 23:30", "2026-12-13 23:30"])
    }

    @Test func aFetchedDayIsReadForUnderAMinute() async throws {
        let server = Server()
        let routes = repository(server)

        _ = try await searched(routes, "08:00")
        clock.advance(by: 59)
        _ = try await searched(routes, "09:00")
        #expect(server.count == 1)
        clock.advance(by: 1)
        _ = try await searched(routes, "10:00")
        #expect(server.asked.withLock { $0 } == ["2026-12-13 08:00", "2026-12-13 10:00"])
        clock.advance(by: 60)
        _ = try await searched(routes, "11:00")
        #expect(server.count == 3)
        // The newest download is the one read from then on
        clock.advance(by: 59)
        _ = try await searched(routes, "12:00")
        #expect(server.count == 3)
    }

    @Test func aTripOpenedFromAFreshListShowsItsDayThenRefreshesWhenTheDayIsAMinuteOld() async throws {
        let server = Server()
        let routes = repository(server)
        func platform(_ routes: [RouteItem]?) -> Int? {
            routes?.first { $0.departureTimeString == "2026-12-13T08:15:00" }?.trains.first?.originPlatform
        }

        let loadedAt = clock.now
        let list = try await searched(routes, "08:00")
        let route = try #require(list.routes.first { $0.departureTimeString == "2026-12-13T08:15:00" })
        // The platform changes right after the list loaded
        server.platform.withLock { $0 = 5 }
        clock.advance(by: 10)
        let details = Recorder(await routes.details(of: route, originId: "3700", destinationId: "2300"))
        try await until { details.last?.data?.dayRoutes.isEmpty == false && details.last?.isFetching == false }
        // Opened within the minute: the list's day, without a download
        #expect(server.count == 1)
        #expect(platform(details.last?.data?.dayRoutes) == 1)
        // As old as the list's download, so due a refresh when that is a minute old, not a minute after opening
        #expect(details.last?.dataUpdatedAt == loadedAt)
        try await until { clock.deadlines.contains(loadedAt.addingTimeInterval(60)) }

        clock.advance(by: 49)
        await settle()
        #expect(server.count == 1)
        clock.advance(by: 1)
        try await until { details.last?.data?.route.trains.first?.originPlatform == 5 }
        #expect(server.asked.withLock { $0 } == ["2026-12-13 08:00", "2026-12-13 08:15"])
        // And the list's search has it too
        let search = await routes.cachedSearch(originId: "3700", destinationId: "2300", time: try at("08:00"))
        #expect(platform(search?.routes) == 5)
        details.cancel()
    }

    @Test func tripsOpenedFromOneListDownloadNothing() async throws {
        let server = Server()
        let routes = repository(server)

        let list = try await searched(routes, "08:00")
        for route in list.routes { #expect(try await trip(routes, route).contains(route)) }
        #expect(server.count == 1)
        // A trip before 04:00 the next day is another day's night hour
        _ = try await trip(routes, try server.travel("2026-12-14", "00:30", from: 3700, to: 2300))
        #expect(server.asked.withLock { $0 } == ["2026-12-13 08:00", "2026-12-14 00:30"])
    }

    @Test func onlyTheListShowsTheOpenStationsTrainsOfADayBothRead() async throws {
        let server = Server()
        let routes = repository(server)
        let listed = try server.travel("2026-12-13", "08:15", from: 4600, to: 2300)

        // The trip downloads the day; the list reads it with the open station's trains
        let day = try await trip(routes, listed, origin: "4600")
        let list = try await searched(routes, "08:00", origin: "4600")
        #expect(server.count == 1)
        #expect(!day.contains { $0.alternative != nil })
        let night = try #require(list.routes.first { $0.departureTimeString == "2026-12-13T02:05:00" })
        #expect(night.alternative == AlternativeStations(originId: "3700", destinationId: "2300"))
        #expect(list == (try await uncached("08:00", origin: "4600")))

        // And the other way round
        let fresh = repository(server)
        _ = try await searched(fresh, "08:00", origin: "4600")
        #expect(!(try await trip(fresh, listed, origin: "4600")).contains { $0.alternative != nil })
        #expect(server.count == 2)
    }

    @Test func searchesOfADayInFlightShareOneDownload() async throws {
        let server = Server(gated: true)
        let routes = repository(server)
        let gate = try #require(server.gate)

        let morning = Task { try await searched(routes, "08:00") }
        try await until { gate.count == 1 }
        let afternoon = Task { try await searched(routes, "15:00") }
        await settle()
        #expect(server.count == 1)
        gate.open(.success(true))
        #expect(try await morning.value.requestedTime == (try at("08:00")))
        #expect(try await afternoon.value == (try await uncached("15:00")))
        #expect(server.count == 1)
    }

    @Test func aSearchJoiningALateOnesDownloadStillAsksForItsOwn() async throws {
        let server = Server(gated: true)
        let routes = repository(server)
        let gate = try #require(server.gate)

        // In flight nobody knows the late search is past the last train
        let late = Task { try await searched(routes, "23:30") }
        try await until { gate.count == 1 }
        let morning = Task { try await searched(routes, "10:00") }
        await settle()
        #expect(server.count == 1)
        gate.open(.success(true))
        try await until { gate.count == 1 && server.count == 2 }
        gate.open(.success(true))
        #expect(try await late.value == (try await uncached("23:30")))
        #expect(try await morning.value == (try await uncached("10:00")))
        #expect(server.asked.withLock { $0 } == ["2026-12-13 23:30", "2026-12-13 10:00"])
    }

    @Test func aSearchWhoseJoinedDownloadFailsAsksForItsOwn() async throws {
        let server = Server(gated: true)
        let routes = repository(server)
        let gate = try #require(server.gate)

        let late = Recorder(
            await routes.prefetchSearch(originId: "3700", destinationId: "2300", time: try at("23:30")))
        try await until { gate.count == 1 }
        let morning = Task { try await searched(routes, "10:00") }
        await settle()
        #expect(server.count == 1)
        // The late search's download times out; the morning's own request is still to be made
        gate.open(.failure(URLError(.timedOut)))
        try await until { gate.count == 1 && server.count == 2 }
        gate.open(.success(true))
        #expect(try await morning.value == (try await uncached("10:00")))
        #expect(late.last?.data == nil)
        late.cancel()
        #expect(server.asked.withLock { $0 } == ["2026-12-13 23:30", "2026-12-13 10:00"])
    }

    @Test func aLateSearchJoinsItsOwnHoursDownloadWhenTheDayHasGoneStale() async throws {
        let server = Server(gated: true)
        let routes = repository(server)
        let gate = try #require(server.gate)

        let morning = Task { try await searched(routes, "10:00") }
        try await until { gate.count == 1 }
        gate.open(.success(true))
        _ = try await morning.value
        clock.advance(by: 59)
        let late = Task { try await searched(routes, "23:30") }
        try await until { gate.count == 1 && server.count == 2 }
        // The day turns a minute old while the late hour's own download runs; the same minute is asked again
        clock.advance(by: 1)
        let again = Recorder(
            await routes.prefetchSearch(
                originId: "3700", destinationId: "2300", time: try at("23:30").addingTimeInterval(20)))
        await settle()
        #expect(server.count == 2)
        gate.open(.success(true))
        let first = try await late.value
        try await until { again.last?.data != nil && again.last?.isFetching == false }
        #expect(again.last?.data?.routes == first.routes)
        again.cancel()
        #expect(server.asked.withLock { $0 } == ["2026-12-13 10:00", "2026-12-13 23:30"])
    }

    @Test func aTripIsNotOpenedFromADayOlderThanItsListsAnswer() async throws {
        let server = Server()
        let routes = repository(server)
        func platform(_ routes: [RouteItem]?) -> Int? {
            routes?.first { $0.departureTimeString == "2026-12-13T08:15:00" }?.trains.first?.originPlatform
        }

        _ = try await searched(routes, "10:00")
        clock.advance(by: 40)
        // The platform changes, and a night search of the same day downloads its own answer, which lists the train too
        server.platform.withLock { $0 = 5 }
        let night = try await searched(routes, "03:30")
        #expect(platform(night.routes) == 5)

        // The day from before the change is neither what the trip opens with nor what the newer list is patched with
        let route = try #require(night.routes.first { $0.departureTimeString == "2026-12-13T08:15:00" })
        #expect(platform(try await trip(routes, route)) == 5)
        let search = await routes.cachedSearch(originId: "3700", destinationId: "2300", time: try at("03:30"))
        #expect(platform(search?.routes) == 5)
        #expect(server.asked.withLock { $0 }.last == "2026-12-13 08:15")
    }

    @Test func aChangeStationWithoutAReplacementIsAskedAgain() async throws {
        let server = Server()
        server.overnight.withLock { $0 = false }
        let routes = repository(server)
        let route = try server.travel("2026-12-13", "23:30", from: 3700, to: 2300)
        func replacement() async throws -> RouteItem? {
            try await routes.changeStationRoute(
                for: route, originId: "3700", destinationId: "2300", viaStationId: "4600")
        }

        // The trains it did get end before the asked one, and they don't stand in for the next answer
        #expect(try await replacement() == nil)
        server.overnight.withLock { $0 = true }
        #expect(try await replacement()?.departureTimeString == "2026-12-14T00:40:00")
        #expect(server.count == 2)
    }

    @Test func anAnswerWithoutTrainsIsAskedAgain() async throws {
        let asks = Counter()
        let routes = RouteRepository(client: QueryClient(clock: clock)) { _, _, _, _, _ in
            asks.increment()
            return DayTimetable(routes: [], alternative: [], lastDeparture: nil, lastDepartureOnDay: nil)
        }
        func via() async throws -> [RouteItem] {
            try await routes.websiteTrip(
                originId: "3700", destinationId: "2300", time: try at("08:00"), viaStationId: "4600")
        }

        #expect(try await via().isEmpty)
        #expect(try await via().isEmpty)
        #expect(asks.value == 2)
    }

    @Test func thePlannersSearchOfANowThatMovedOnIsLetGo() async throws {
        let server = Server()
        let routes = repository(server)
        let passed = RouteSearchKey(originId: "3700", destinationId: "2300", time: try at("08:00"))
        let shown = RouteSearchKey(originId: "3700", destinationId: "2300", time: try at("08:02"))

        _ = try await searched(routes, "08:00")
        // Once the planner's observation has let go of it
        try await until {
            await routes.abandonSearch(passed)
            return await routes.client.data(for: passed) == nil
        }

        // A list showing it keeps it
        let list = Recorder(await routes.search(originId: "3700", destinationId: "2300", time: shown.time, newest: true))
        try await until { list.last?.data != nil }
        await routes.abandonSearch(shown)
        #expect(await routes.client.data(for: shown) != nil)
        list.cancel()
    }

    @Test func onlyTheLastMinutesDaysAreKept() async throws {
        let server = Server()
        let routes = repository(server)

        for minute in 0..<20 { _ = try await searched(routes, String(format: "03:%02d", minute)) }
        #expect(await routes.days.count <= 12)
        clock.advance(by: 60)
        _ = try await searched(routes, "08:00")
        #expect(await routes.days.count == 1)
    }
}
