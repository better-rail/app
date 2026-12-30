import Foundation
import Testing

@testable import BetterRailKit

struct RouteListIndexTests {
    private let savidor = AlternativeStations(originId: "3100", destinationId: "3700")

    private func route(_ departure: String, _ number: Int, firstTrain: String? = nil) throws -> RouteItem {
        let time = try fixtureTime(departure)
        let first = try firstTrain.map(fixtureTime) ?? time
        let train = Train(
            trainNumber: number, originStationId: 3100, destinationStationId: 4600, departureTime: first,
            departureTimeString: "", arrivalTime: time.addingTimeInterval(1800), arrivalTimeString: "",
            originPlatform: 1, destinationPlatform: 1)
        return RouteItem(
            departureTime: time, departureTimeString: departure, arrivalTime: time.addingTimeInterval(1800),
            arrivalTimeString: "", trains: [train])
    }

    /// The evening before, the searched day with a run of night trains, and the day after
    private func list() throws -> (data: [RouteListItem], before: Date, searched: Date, after: Date) {
        let before = try fixtureDay("2026-12-08")
        let searched = try fixtureDay("2026-12-09")
        let after = try fixtureDay("2026-12-10")
        let data: [RouteListItem] = [
            .dateHeader(before),
            .route(try route("2026-12-08T23:40", 99)),
            .dateHeader(searched),
            .route(try route("2026-12-09T00:05", 101)),
            .alternativeHeader(savidor, firstRouteId: "night"),
            // After midnight on the timetable, its first train the evening before
            .route(try route("2026-12-10T00:10", 201, firstTrain: "2026-12-09T23:50")),
            .dateHeader(after),
            .route(try route("2026-12-10T06:00", 111)),
            .route(try route("2026-12-10T07:30", 113)),
        ]
        return (data, before, searched, after)
    }

    @Test func theTopRowIsTheFirstOfThoseInView() throws {
        let data = try list().data
        let index = RouteListIndex(data)
        for (place, item) in data.enumerated() { #expect(index.topIndex(of: [item.id]) == place) }
        #expect(index.topIndex(of: [data[7].id, data[3].id, "gone", data[5].id]) == 3)
        #expect(index.topIndex(of: ["gone"]) == nil)
        #expect(index.topIndex(of: []) == nil)
        // Were two rows to share an id, the first keeps it
        #expect(RouteListIndex([data[1], data[3], data[1]]).topIndex(of: [data[1].id]) == 0)
    }

    @Test func eachDayIsASectionOfTheRowsUnderItsHeader() throws {
        let (data, before, searched, after) = try list()
        let sections = RouteListIndex(data).sections
        #expect(sections.map(\.day) == [before, searched, after])
        #expect(sections.map(\.id) == [data[0].id, data[2].id, data[6].id])
        #expect(sections.map { $0.rows.map(\.index) } == [[1], [3, 4, 5], [7, 8]])
        for row in sections.flatMap(\.rows) {
            #expect(row.item == data[row.index])
            #expect(row.id == data[row.index].id)
        }
        // A row before any header is in no section
        #expect(RouteListIndex(Array(data.dropFirst())).sections.map { $0.rows.map(\.index) } == [[2, 3, 4], [6, 7]])
    }

    @Test func theDayAtTheTopIsItsFirstRowsFromTheSearchedDayOn() throws {
        let (data, before, searched, after) = try list()
        let index = RouteListIndex(data)
        // A night trains' banner is on its first train's day, and a train on the day its first leg leaves
        let days = [before, before, searched, searched, searched, searched, after, after, after]
        #expect(data.indices.map(index.day(at:)) == days)
        #expect(index.day(at: -1) == nil)
        #expect(index.day(at: data.count) == nil)
        // A banner the list ends with is on no day
        #expect(RouteListIndex(Array(data.prefix(5))).day(at: 4) == nil)

        // The evening before isn't indexed: the searched day is at the top until its own rows are
        for top in [nil, 0, 1, 2, 5, data.count] { #expect(index.topDay(topIndex: top, from: searched) == searched) }
        #expect(index.topDay(topIndex: 7, from: searched) == after)
        #expect(index.topDay(topIndex: 1, from: before) == before)
        #expect(index.topDay(topIndex: 7, from: after.addingTimeInterval(86400)) == nil)
    }

    @Test func theHoursAreTheOnesTheListWorksOut() throws {
        let (data, before, searched, after) = try list()
        let index = RouteListIndex(data)
        // The 00:10 that ends the day doesn't list 00 again
        #expect(index.hourIndex(day: searched).map(\.index) == [3])
        #expect(index.hourIndex(day: after).map(\.hour) == [6, 7])
        #expect(index.hourIndex(day: after).map(\.index) == [7, 8])
        for day in [before, searched, after, nil] {
            #expect(index.hourIndex(day: day) == RouteList.hourIndex(data, day: day))
        }
        #expect(index.hourIndex(day: after.addingTimeInterval(86400)) == [])
        // Routes before any date header are no day's
        let headless = Array(data.dropFirst())
        #expect(RouteListIndex(headless).hourIndex(day: nil).map(\.index) == [0])

        #expect(index.topHour(topIndex: nil, from: searched) == nil)
        #expect(index.topHour(topIndex: 1, from: searched) == nil)
        #expect(index.topHour(topIndex: 2, from: searched) == 0)
        #expect(index.topHour(topIndex: 6, from: searched) == 6)
        #expect(index.topHour(topIndex: data.count, from: searched) == nil)
    }
}
