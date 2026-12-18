import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// `station-buses.json` is the server's answer for Hadera West (apps/api `station-buses.test.ts`), with a second stop
/// that line 20 also leaves from. The Android tests read the same file.
struct BusLinesTests {
    private func fixture() throws -> StationBuses {
        try JSONDecoder().decode(StationBuses.self, from: Fixture.data("station-buses"))
    }

    /// The operator colour the fixture gives a line
    private func color(_ lineId: String) -> String? {
        (try? fixture())?.departures.first { $0.lineId == lineId }?.color
    }

    @Test func decodesTheServersAnswer() throws {
        let buses = try fixture()
        #expect(buses.stationId == 3100)
        #expect(buses.stops.map(\.code) == ["42220", "42221"])
        #expect(buses.stops[0].distance == 123)
        #expect(buses.stops[0].hasLocation)
        #expect(buses.departures.count == 10)
        let first = buses.departures[0]
        #expect(first.lineId == "18:60א:1")
        #expect(first.line == "60א")
        #expect(first.operator == "קווים")
        #expect(first.destination == "קידמה/התמדה")
        #expect(first.routeId == "12240")
        #expect(first.color?.hasPrefix("#") == true)
        #expect(first.destinationLat == 32.462767)
        #expect(first.destinationLon == 35.058217)
        #expect(first.date == Date(timeIntervalSince1970: 1_797_597_000))
        #expect(!first.live)
        // The rail API's year-1 placeholder
        #expect(buses.departures.first { $0.line == "63" }?.scheduledTime == nil)
    }

    /// The fixture's window starts at 14:23; 60א leaves at 14:30
    private let start = Date(timeIntervalSince1970: 1_797_596_580)

    @Test func theBoardListsEachLineFromItsNearestStopByDeparture() throws {
        let rows = BusLines.board(try fixture())
        #expect(rows.map(\.line.line) == ["60א", "52", "20", "63", "8א", "8", "15", "22"])
        #expect(rows.map(\.minutes) == [7, 13, 19, 22, 23, 28, 29, 30])
        #expect(rows.allSatisfy { $0.isCatchable })
        // Line 20 also calls at the farther stop, six minutes before: the same bus isn't listed twice
        let line20 = try #require(rows.first { $0.line.line == "20" })
        #expect(line20.stop?.code == "42220")
        #expect(line20.departure.live)
        #expect(line20.later.map(\.time) == [1_797_598_920_000])
    }

    @Test func aDepartureTheRiderCantWalkToInTimeGetsADimmedRowAndTheNextOneItsOwn() throws {
        var buses = try fixture()
        // 123 m is a two-minute walk: line 20 now leaves a minute after the train arrives, and again at 14:42
        let index = try #require(buses.departures.firstIndex { $0.lineId == "3:20:2" && $0.stopCode == "42221" })
        buses.departures.remove(at: index)
        buses.departures.append(
            BusDeparture(lineId: "3:20:2", line: "20", stopCode: "42220", time: start.timeIntervalSince1970 * 1000 + 60_000))
        let rows = BusLines.board(buses).filter { $0.line.id == "3:20:2" }
        #expect(rows.map(\.minutes) == [1, 19])
        #expect(rows.map(\.isCatchable) == [false, true])
        #expect(rows[0].later.isEmpty)
        #expect(rows[1].later.count == 1)
    }

    @Test func walkingTakesAtLeastAMinuteRoundedUp() {
        #expect(BusWalk.minutes(distance: 0) == 1)
        #expect(BusWalk.minutes(distance: 80) == 1)
        #expect(BusWalk.minutes(distance: 81) == 2)
        #expect(BusWalk.minutes(distance: 240) == 3)
        #expect(BusStop(code: "1", name: "").walkMinutes == nil)
    }

    @Test func searchFindsLinesByNumberDestinationOrOperator() throws {
        let buses = try fixture()
        func lines(_ query: String) -> [String] { BusLines.board(BusLines.search(buses, query: query)).map(\.line.line) }
        // A number matches from its start: 8 and 8א, not 18 or 28
        #expect(lines("8") == ["8א", "8"])
        #expect(lines(" 60 ") == ["60א"])
        #expect(lines("2") == ["20", "22"])
        #expect(lines("חריש") == ["63"])
        #expect(lines("קווים") == ["60א", "52", "63"])
        #expect(lines("999").isEmpty)
        #expect(BusLines.search(buses, query: "  ") == buses)
    }

    @Test func askTimeSkipsLongPastAndFarFutureArrivals() {
        let now = Date(timeIntervalSince1970: 1_797_590_000)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(20 * 60), now: now) == now.addingTimeInterval(20 * 60))
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(-30 * 60), now: now) == now.addingTimeInterval(-30 * 60))
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(-31 * 60), now: now) == nil)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(24 * 3600), now: now) != nil)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(24 * 3600 + 1), now: now) == nil)
    }

    @Test func theSummaryCountsLinesAndNamesTheRidersRecentOnesLeavingSoon() throws {
        let buses = try fixture()
        let recents = [
            RecentBusLine(id: "18:63:2", line: "63"), RecentBusLine(id: "3:99:1", line: "99"),
            RecentBusLine(id: "3:20:2", line: "20"), RecentBusLine(id: "18:60א:1", line: "60א"),
        ]
        let summary = BusLines.summary(buses, arrival: start, now: start.addingTimeInterval(-3600), recents: recents)
        #expect(
            summary
                == .departures(
                    lines: 8, first: Date(timeIntervalSince1970: 1_797_597_000),
                    recents: [
                        BusChip(
                            id: "3:20:2", line: "20", color: color("3:20:2"),
                            time: Date(timeIntervalSince1970: 1_797_597_720), live: true),
                        BusChip(id: "18:63:2", line: "63", color: color("18:63:2"), time: Date(timeIntervalSince1970: 1_797_597_900)),
                    ]))
    }

    @Test func theSummarySaysWhyThereAreNoBuses() {
        let empty = StationBuses(stationId: 3100, time: start.timeIntervalSince1970 * 1000)
        func summary(_ buses: StationBuses?, aheadMinutes: Double) -> BusSummary {
            BusLines.summary(buses, arrival: start, now: start.addingTimeInterval(-aheadMinutes * 60))
        }
        #expect(summary(empty, aheadMinutes: 20) == .none)
        // Too far ahead for the live times
        #expect(summary(empty, aheadMinutes: 120) == .later)
        // Too far ahead to ask at all
        #expect(summary(nil, aheadMinutes: 25 * 60) == .later)
        // Loading or failed, and long arrived
        #expect(summary(nil, aheadMinutes: 20) == .hidden)
        #expect(summary(empty, aheadMinutes: -31) == .hidden)
    }

    @Test func rememberPutsALineFirstOnceAndKeepsTheLatest() throws {
        let rows = BusLines.board(try fixture())
        var recents: [RecentBusLine] = []
        for row in rows { recents = BusLines.remember(recents, line: row.line) }
        #expect(recents.count == BusLines.recentsKept)
        #expect(recents.first?.line == "22")
        recents = BusLines.remember(recents, line: rows[4].line)
        #expect(recents.map(\.line) == ["8א", "22", "15", "8", "63", "20"])
    }

    @Test func asksTheServerForTheArrivalInTheAppLanguage() async throws {
        let transport = BusesTransport(body: try Fixture.data("station-buses"))
        let api = BusesAPI(client: APIClient(configuration: .production, transport: transport))
        let buses = try await api.getBuses(
            stationId: 3100, time: Date(timeIntervalSince1970: 1_797_596_580), language: .russian)
        #expect(buses.departures.count == 10)
        let url = try #require(transport.urls.withLock { $0.first })
        #expect(
            url.absoluteString
                == "https://api.better-rail.co.il/api/v1/stations/3100/buses?time=1797596580000&locale=ru")
    }

    @MainActor @Test func theStoreKeepsEachStationsRecentLinesAcrossLaunches() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "bus-recents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rows = BusLines.board(try fixture())
        let line63 = try #require(rows.first { $0.line.line == "63" }).line
        let line20 = try #require(rows.first { $0.line.line == "20" }).line

        let store = BusRecentsStore(directory: directory)
        await store.load()
        try store.remember(line63, stationId: 3100)
        try store.remember(line20, stationId: 3100)
        try store.remember(line20, stationId: 3700)
        try await store.save()

        let reopened = BusRecentsStore(directory: directory)
        await reopened.load()
        #expect(reopened.lines(stationId: 3100).map(\.line) == ["20", "63"])
        #expect(reopened.lines(stationId: 3700).map(\.id) == ["3:20:2"])
        #expect(reopened.lines(stationId: 4600).isEmpty)
    }
}

private final class BusesTransport: HTTPTransport {
    let urls = Mutex<[URL]>([])
    let body: Data

    init(body: Data) {
        self.body = body
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        urls.withLock { $0.append(url) }
        return (body, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
}
