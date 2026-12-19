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

    @Test func askTimeSkipsLongPastAndFarFutureArrivals() {
        let now = Date(timeIntervalSince1970: 1_797_590_000)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(20 * 60), now: now) == now.addingTimeInterval(20 * 60))
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(-30 * 60), now: now) == now.addingTimeInterval(-30 * 60))
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(-31 * 60), now: now) == nil)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(24 * 3600), now: now) != nil)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(24 * 3600 + 1), now: now) == nil)
    }

    @Test func theSummaryShowsOnlyTheStarredLinesByTime() throws {
        let buses = try fixture()
        let favorites = [
            FavoriteBusLine(id: "18:63:2", line: "63"), FavoriteBusLine(id: "3:99:1", line: "99"),
            FavoriteBusLine(id: "3:20:2", line: "20"),
        ]
        let summary = BusLines.summary(buses, arrival: start, now: start.addingTimeInterval(-3600), favorites: favorites)
        guard case .departures(let next, let count) = summary else {
            Issue.record("Expected departures")
            return
        }
        // 99 doesn't leave in the window
        #expect(count == 3)
        #expect(next.map(\.line.line) == ["20", "63"])
        #expect(next.map(\.minutes) == [19, 22])
        #expect(next.allSatisfy { $0.isCatchable })
        #expect(next[0].departure.live)
        #expect(BusLines.summary(buses, arrival: start, now: start) == .departures(next: [], favorites: 0))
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

    @Test func toggleStarsALineOnceAndUnstarsIt() throws {
        let rows = BusLines.board(try fixture())
        var favorites = BusLines.toggle([], line: rows[0].line)
        favorites = BusLines.toggle(favorites, line: rows[1].line)
        #expect(favorites.map(\.line) == ["60א", "52"])
        favorites = BusLines.toggle(favorites, line: rows[0].line)
        #expect(favorites.map(\.line) == ["52"])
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

    @MainActor @Test func theStoreKeepsEachStationsStarredLinesAcrossLaunches() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "bus-favorites-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rows = BusLines.board(try fixture())
        let line63 = try #require(rows.first { $0.line.line == "63" }).line
        let line20 = try #require(rows.first { $0.line.line == "20" }).line

        let store = BusFavoritesStore(directory: directory)
        await store.load()
        try store.toggle(line63, stationId: 3100)
        try store.toggle(line20, stationId: 3100)
        try store.toggle(line20, stationId: 3700)
        #expect(try store.toggle(line63, stationId: 3700))
        #expect(try store.toggle(line63, stationId: 3700) == false)
        try await store.save()

        let reopened = BusFavoritesStore(directory: directory)
        await reopened.load()
        #expect(reopened.lines(stationId: 3100).map(\.line) == ["63", "20"])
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
