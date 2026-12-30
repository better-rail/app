import Foundation
import Testing

@testable import BetterRailKit

/// `RouteListIndex` answers in one lookup what the route list used to work out from the whole list at every scrolled
/// row, and `RouteItem.id` is kept instead of spelled again at every use: both must say what the old code said.
struct RouteListIndexTests {
    private let savidor = AlternativeStations(originId: "3100", destinationId: "3700")

    private func route(
        _ departure: String, _ numbers: Int..., alternative: AlternativeStations? = nil, firstTrain: String? = nil
    ) throws -> RouteItem {
        let time = try fixtureTime(departure)
        let first = try firstTrain.map(fixtureTime) ?? time
        let trains = numbers.enumerated().map { leg, number in
            Train(
                trainNumber: number, originStationId: 3100, destinationStationId: 4600,
                departureTime: leg == 0 ? first : time, departureTimeString: "",
                arrivalTime: time.addingTimeInterval(1800), arrivalTimeString: "", originPlatform: 1,
                destinationPlatform: 1)
        }
        return RouteItem(
            departureTime: time, departureTimeString: departure, arrivalTime: time.addingTimeInterval(1800),
            arrivalTimeString: "", trains: trains, alternative: alternative)
    }

    /// The evening before, the searched day with two runs of night trains, and a later day that opens on a run
    private func list() throws -> [RouteListItem] {
        RouteList.groupAlternatives([
            .dateHeader(try fixtureDay("2026-12-08")),
            .route(try route("2026-12-08T23:40", 99)),
            .dateHeader(try fixtureDay("2026-12-09")),
            .route(try route("2026-12-09T00:05", 101)),
            .route(try route("2026-12-09T01:01", 201, alternative: savidor)),
            .route(try route("2026-12-09T02:01", 203, alternative: savidor)),
            // Rides the run's last train, so it follows the run though it leaves earlier
            .route(try route("2026-12-09T01:50", 203, 300)),
            .route(try route("2026-12-09T04:01", 105)),
            .route(try route("2026-12-09T04:31", 107)),
            .route(try route("2026-12-09T05:10", 109, 110)),
            .route(try route("2026-12-09T23:30", 211, alternative: savidor)),
            .dateHeader(try fixtureDay("2026-12-10")),
            .route(try route("2026-12-10T01:01", 207, alternative: savidor)),
            .route(try route("2026-12-10T06:00", 111)),
        ])
    }

    // MARK: The old code, as the list ran it at every row

    private func oldId(_ route: RouteItem) -> String {
        let milliseconds = Int64((route.departureTime.timeIntervalSince1970 * 1000).rounded())
        return "\(milliseconds)-\(route.trainNumbers.map(String.init).joined(separator: ","))"
    }

    private func oldDay(at index: Int, in data: [RouteListItem]) -> Date? {
        switch data[index] {
        case .dateHeader(let day): return day
        case .route(let route):
            return IsraelTime.calendar.startOfDay(for: route.trains.first?.departureTime ?? route.departureTime)
        case .alternativeHeader:
            return data.indices.contains(index + 1) ? oldDay(at: index + 1, in: data) : nil
        }
    }

    private func oldTopDay(_ data: [RouteListItem], topIndex: Int?, from searchedDay: Date) -> Date? {
        if let topIndex, data.indices.contains(topIndex), let day = oldDay(at: topIndex, in: data) {
            if day >= searchedDay { return day }
        }
        return data.lazy.compactMap { item -> Date? in
            if case .dateHeader(let day) = item, day >= searchedDay { return day }
            return nil
        }.first
    }

    // MARK: Route ids

    @Test func aRoutesIdIsItsDepartureInstantAndTrainNumbers() throws {
        let direct = try route("2026-12-09T04:01", 105)
        #expect(direct.id == "\(Int64(direct.departureTime.timeIntervalSince1970 * 1000))-105")
        #expect(try route("2026-12-09T05:10", 109, 110).id.hasSuffix("-109,110"))
        for route in try list().compactMap(\.route) { #expect(route.id == oldId(route)) }
        // Without trains, and at a fraction of a millisecond
        var odd = direct
        odd.trains = []
        odd.departureTime = Date(timeIntervalSince1970: 1_796_800_000.0004)
        #expect(odd.id == "1796800000000-")
        #expect(odd.id == oldId(odd))
    }

    @Test func aRoutesIdFollowsItsDepartureAndItsTrains() throws {
        var route = try route("2026-12-09T05:10", 109, 110)
        route.departureTime = route.departureTime.addingTimeInterval(60)
        #expect(route.id == oldId(route))
        route.trains.removeLast()
        #expect(route.id == oldId(route))
        route.trains[0].trainNumber = 7
        #expect(route.id == oldId(route))
        #expect(route.id.hasSuffix("-7"))
        // What isn't in the id leaves it be
        let id = route.id
        route.delay = 4
        route.trains[0].delay = 4
        route.arrivalTime = route.arrivalTime.addingTimeInterval(240)
        #expect(route.id == id)
    }

    @Test func aRoutesIdIsNotStoredOrSentWithIt() throws {
        var route = try route("2026-12-09T05:10", 109, 110, alternative: savidor)
        route.isFallback = true
        let encoded = try JSONEncoder().encode(route)
        let keys = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any]).keys
        #expect(
            keys.sorted() == [
                "alternative", "arrivalTime", "arrivalTimeString", "delay", "departureTime", "departureTimeString",
                "isCancelled", "isFallback", "isMuchLonger", "isMuchShorter", "trains",
            ])
        let decoded = try JSONDecoder().decode(RouteItem.self, from: encoded)
        #expect(decoded == route)
        #expect(decoded.id == oldId(route))
        // A route stored before `isFallback` existed still decodes
        route.isFallback = nil
        #expect(try JSONDecoder().decode(RouteItem.self, from: try JSONEncoder().encode(route)) == route)
    }

    @Test func aRouteWithAnImpossibleDepartureStillDecodes() throws {
        var route = try route("2026-12-09T05:10", 109)
        route.departureTime = Date(timeIntervalSinceReferenceDate: 1e17)
        #expect(route.id == "\(Int64.max)-109")
        let decoded = try JSONDecoder().decode(RouteItem.self, from: try JSONEncoder().encode(route))
        #expect(decoded.id == route.id)
        route.departureTime = Date(timeIntervalSinceReferenceDate: -1e17)
        #expect(route.id == "\(Int64.min)-109")
    }

    // MARK: The list's index

    @Test func rowsKeepTheirIdsAndPlaces() throws {
        let data = try list()
        let index = RouteListIndex(data)
        #expect(data.indices.map(index.id(at:)) == data.map(\.id))
        for (place, item) in data.enumerated() { #expect(index.topIndex(of: [item.id]) == place) }
        // The topmost of the rows in view, in whatever order they're told
        #expect(index.topIndex(of: [data[7].id, data[4].id, data[9].id]) == 4)
        #expect(index.topIndex(of: ["gone", data[6].id]) == 6)
        #expect(index.topIndex(of: ["gone"]) == nil)
        #expect(index.topIndex(of: []) == nil)
    }

    @Test func eachDayIsASectionOfTheRowsUnderItsHeader() throws {
        let data = try list()
        let index = RouteListIndex(data)
        let headers = data.compactMap { item -> Date? in if case .dateHeader(let day) = item { day } else { nil } }
        #expect(index.sections.map(\.day) == headers)
        #expect(index.sections.map(\.id) == index.sections.map { RouteListItem.dateHeader($0.day).id })
        for section in index.sections { #expect(data[section.headerIndex] == .dateHeader(section.day)) }
        // Every row but the headers, once, in order, with its own id
        let rows = index.sections.flatMap(\.rows)
        let expected = data.indices.filter { if case .dateHeader = data[$0] { false } else { true } }
        #expect(rows.map(\.index) == expected)
        #expect(rows.map(\.item) == expected.map { data[$0] })
        #expect(rows.map(\.id) == expected.map { data[$0].id })
        // A row before any header is in no section
        let headless = RouteListIndex(Array(data.dropFirst()))
        #expect(headless.sections.flatMap(\.rows).map(\.index) == Array(2..<(data.count - 1)).filter { $0 != 12 })
    }

    @Test func aRowsDayIsTheOneTheListWorkedOut() throws {
        let data = try list()
        let index = RouteListIndex(data)
        for row in data.indices { #expect(index.day(at: row) == oldDay(at: row, in: data), "row \(row)") }
        #expect(index.day(at: -1) == nil)
        #expect(index.day(at: data.count) == nil)
        // A banner is on its first train's day, and on none when the list ends with it
        let cut: [RouteListItem] = [
            .dateHeader(try fixtureDay("2026-12-09")),
            // After midnight on the timetable, its first train the evening before
            .route(try route("2026-12-10T00:10", 1, 2, firstTrain: "2026-12-09T23:50")),
            .alternativeHeader(savidor, firstRouteId: "x"), .alternativeHeader(savidor, firstRouteId: "y"),
        ]
        let cutIndex = RouteListIndex(cut)
        let day = try fixtureDay("2026-12-09")
        #expect(cut.indices.map(cutIndex.day(at:)) == [day, day, nil, nil])
        #expect(cut.indices.map(cutIndex.day(at:)) == cut.indices.map { oldDay(at: $0, in: cut) })
    }

    @Test func theDayAndHourAtTheTopAreTheOnesTheListWorkedOut() throws {
        let data = try list()
        let index = RouteListIndex(data)
        // Past the end for one update when a filter shortens the list
        let tops: [Int?] = [nil, -1] + data.indices.map { $0 } + [data.count, data.count + 5]
        for day in ["2026-12-08", "2026-12-09", "2026-12-10", "2026-12-11"] {
            let searchedDay = try fixtureDay(day)
            for top in tops {
                #expect(
                    index.topDay(topIndex: top, from: searchedDay) == oldTopDay(data, topIndex: top, from: searchedDay),
                    "top \(String(describing: top)) from \(day)")
                #expect(
                    index.topHour(topIndex: top, from: searchedDay)
                        == top.flatMap { RouteList.topHour(data, topIndex: $0, from: searchedDay) },
                    "top \(String(describing: top)) from \(day)")
            }
        }
        // The evening before isn't indexed: the searched day is at the top until its own rows are
        let searchedDay = try fixtureDay("2026-12-09")
        #expect(index.topDay(topIndex: 1, from: searchedDay) == searchedDay)
        #expect(index.topHour(topIndex: 1, from: searchedDay) == nil)
        #expect(index.topHour(topIndex: 4, from: searchedDay) == 1)
    }

    @Test func eachDaysHourIndexIsTheOneTheListWorkedOut() throws {
        let data = try list()
        let index = RouteListIndex(data)
        for day in ["2026-12-07", "2026-12-08", "2026-12-09", "2026-12-10"] {
            let day = try fixtureDay(day)
            #expect(index.hourIndex(day: day) == RouteList.hourIndex(data, day: day))
        }
        #expect(index.hourIndex(day: nil) == [])
        // The 01:50 that follows the run it rides doesn't list 01 again
        #expect(index.hourIndex(day: try fixtureDay("2026-12-09")).map(\.hour) == [0, 1, 2, 4, 5, 23])
        // Routes before any date header are no day's
        let headless = Array(data.dropFirst())
        #expect(RouteListIndex(headless).hourIndex(day: nil) == RouteList.hourIndex(headless, day: nil))
        #expect(RouteListIndex(headless).hourIndex(day: nil).map(\.index) == [0])
        #expect(RouteListIndex([]).hourIndex(day: nil) == [])
    }
}
