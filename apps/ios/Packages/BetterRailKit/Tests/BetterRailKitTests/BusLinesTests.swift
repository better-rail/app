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

    private let line20 = SavedBusLine(id: "3:20:2", line: "20", destination: "מתחם אנרג'י")
    private let line63 = SavedBusLine(id: "18:63:2", line: "63", destination: "מסוף חריש/הורדה")
    private let line99 = SavedBusLine(id: "3:99:1", line: "99", destination: "חיפה")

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

    @Test func stopSectionsGroupEachStopsLinesByNextDeparture() throws {
        let sections = BusLines.stopSections(try fixture())
        #expect(sections.map(\.stop.code) == ["42220", "42221"])
        #expect(sections[0].lines.map(\.line) == ["60א", "52", "20", "63", "8א", "8", "15", "22"])
        let line20 = try #require(sections[0].lines.first { $0.line == "20" })
        #expect(line20.departures.map(\.time) == [1_797_597_720_000, 1_797_598_920_000])
        #expect(line20.departures[0].live)
        #expect(sections[1].lines.map(\.id) == ["3:20:2"])
        #expect(sections[1].lines[0].departures.count == 1)
    }

    @Test func stopSectionsSkipAStopWithoutDepartures() throws {
        var buses = try fixture()
        buses.departures.removeAll { $0.stopCode == "42221" }
        #expect(BusLines.stopSections(buses).map(\.stop.code) == ["42220"])
    }

    @Test func myLinesLeaveFromTheNearestStopAndPutIdleLinesLast() throws {
        let lines = BusLines.myLines(try fixture(), saved: [line99, line63, line20])
        #expect(lines.map(\.line) == ["20", "63", "99"])
        // Line 20 also calls at the farther stop, six minutes before: the same bus isn't counted twice
        #expect(lines[0].stopCode == "42220")
        #expect(lines[0].departures.map(\.time) == [1_797_597_720_000, 1_797_598_920_000])
        #expect(lines[1].operator == "קווים")
        #expect(lines[2] == BusLine(id: "3:99:1", line: "99", destination: "חיפה", stopCode: "", departures: []))
    }

    @Test func myLinesFallBackToAStopTheServerDidNotList() throws {
        var buses = try fixture()
        buses.stops.removeAll { $0.code == "42220" }
        let lines = BusLines.myLines(buses, saved: [line63, line20])
        #expect(lines.map(\.stopCode) == ["42221", "42220"])
        #expect(lines[0].departures.map(\.time) == [1_797_597_360_000])
    }

    @Test func myLinesLeavingTheSameMinuteKeepTheSavedOrder() throws {
        var buses = try fixture()
        let line52 = SavedBusLine(id: "18:52:2", line: "52", destination: "")
        let index = try #require(buses.departures.firstIndex { $0.lineId == line52.id })
        // 52 now leaves with the 20, at 14:42
        buses.departures[index].time = 1_797_597_720_000
        #expect(BusLines.myLines(buses, saved: [line20, line52]).map(\.line) == ["20", "52"])
        #expect(BusLines.myLines(buses, saved: [line52, line20]).map(\.line) == ["52", "20"])
    }

    @Test func myLinesWithoutAnAnswerAreAllIdle() {
        let lines = BusLines.myLines(nil, saved: [line63, line20])
        #expect(lines.map(\.line) == ["63", "20"])
        #expect(lines.allSatisfy { $0.departures.isEmpty })
    }

    @Test func searchFindsLinesByNumberDestinationOrOperator() throws {
        let buses = try fixture()
        func lines(_ query: String) -> [String] {
            BusLines.stopSections(BusLines.search(buses, query: query)).flatMap { $0.lines.map(\.line) }
        }
        // A number matches from its start: 8 and 8א, not 18 or 28
        #expect(lines("8") == ["8א", "8"])
        #expect(lines(" 60 ") == ["60א"])
        #expect(lines("2") == ["20", "22", "20"])
        #expect(lines("חריש") == ["63"])
        #expect(lines("קווים") == ["60א", "52", "63"])
        #expect(lines("999").isEmpty)
        #expect(BusLines.search(buses, query: "  ") == buses)
        // The stops stay, for the names of the rider's lines
        #expect(BusLines.search(buses, query: "63").stops == buses.stops)
    }

    @Test func toggleAddsAtTheEndAndRemoves() throws {
        let line = try #require(BusLines.stopSections(try fixture())[0].lines.first { $0.line == "63" })
        #expect(BusLines.toggle([line20], line: line) == [line20, line63])
        #expect(BusLines.toggle([line20, line63], line: line) == [line20])
    }

    @Test func askTimeSkipsLongPastAndFarFutureArrivals() {
        let now = Date(timeIntervalSince1970: 1_797_590_000)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(20 * 60), now: now) == now.addingTimeInterval(20 * 60))
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(-30 * 60), now: now) == now.addingTimeInterval(-30 * 60))
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(-31 * 60), now: now) == nil)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(24 * 3600), now: now) != nil)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(24 * 3600 + 1), now: now) == nil)
    }

    @Test func inlineAsksTheRiderToChooseBeforeListingLines() throws {
        let buses = try fixture()
        #expect(BusLines.inline(nil, saved: []) == .hidden)
        #expect(BusLines.inline(nil, saved: [line20]) == .hidden)
        #expect(BusLines.inline(StationBuses(stationId: 3100, time: 0), saved: []) == .hidden)
        #expect(BusLines.inline(buses, saved: []) == .prompt)
    }

    @Test func inlineListsTheRidersLinesWithTheirNextDeparture() throws {
        let buses = try fixture()
        #expect(
            BusLines.inline(buses, saved: [line63, line99, line20])
                == .lines([
                    BusChip(
                        id: "3:20:2", line: "20", color: color("3:20:2"),
                        time: Date(timeIntervalSince1970: 1_797_597_720), live: true),
                    BusChip(
                        id: "18:63:2", line: "63", color: color("18:63:2"),
                        time: Date(timeIntervalSince1970: 1_797_597_900)),
                ]))
        #expect(BusLines.inline(buses, saved: [line99]) == .noDepartures)
        // No times at all, as for a train hours ahead: nothing to say about the rider's lines
        #expect(BusLines.inline(StationBuses(stationId: 3100, time: 0), saved: [line20]) == .hidden)

        let all = BusLines.stopSections(buses)[0].lines.map {
            SavedBusLine(id: $0.id, line: $0.line, destination: $0.destination)
        }
        guard case .lines(let chips) = BusLines.inline(buses, saved: all) else {
            Issue.record("Expected the rider's lines")
            return
        }
        #expect(chips.map(\.line) == ["60א", "52", "20", "63", "8א", "8"])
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

    @MainActor @Test func theStoreKeepsEachStationsLinesAcrossLaunches() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "bus-lines-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sections = BusLines.stopSections(try fixture())
        let line63 = try #require(sections[0].lines.first { $0.line == "63" })
        let line20 = try #require(sections[0].lines.first { $0.line == "20" })

        let store = BusLinesStore(directory: directory)
        await store.load()
        #expect(try store.toggle(line63, stationId: 3100))
        #expect(try store.toggle(line20, stationId: 3100))
        #expect(try store.toggle(line20, stationId: 3700))
        #expect(try !store.toggle(line20, stationId: 3700))
        try await store.save()

        let reopened = BusLinesStore(directory: directory)
        await reopened.load()
        #expect(reopened.lines(stationId: 3100) == [self.line63, self.line20])
        #expect(reopened.lines(stationId: 3700).isEmpty)
        #expect(reopened.storage.value.keys.sorted() == ["3100"])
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
