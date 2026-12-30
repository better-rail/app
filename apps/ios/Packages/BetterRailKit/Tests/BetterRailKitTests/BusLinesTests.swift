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

    @Test func theSheetListsEachStopsLinesByDepartureNearestStopFirst() throws {
        let sections = BusLines.stopSections(try fixture())
        #expect(sections.map(\.stop.code) == ["42220", "42221"])
        #expect(sections[0].rows.map(\.line.line) == ["60א", "52", "20", "63", "8א", "8", "15", "22"])
        #expect(sections[0].rows.map(\.minutes) == [7, 13, 19, 22, 23, 28, 29, 30])
        #expect(sections.flatMap(\.rows).allSatisfy { $0.isCatchable })
        let line20 = try #require(sections[0].rows.first { $0.line.line == "20" })
        #expect(line20.stop?.code == "42220")
        #expect(line20.departure.live)
        #expect(line20.later.map(\.time) == [1_797_598_920_000])
        // Line 20 also calls at the farther stop, which lists it with its own time
        #expect(sections[1].rows.map(\.line.line) == ["20"])
        #expect(sections[1].rows.map(\.minutes) == [13])
    }

    @Test func aSearchFindsLinesByNumberDestinationAndOperator() throws {
        var buses = try fixture()
        func lines(_ query: String) -> [[String]] { BusLines.stopSections(buses, query: query).map { $0.rows.map(\.line.line) } }
        // The number from its start: 8 isn't 18 or 28. A stop without a match goes
        #expect(lines("8") == [["8א", "8"]])
        #expect(lines(" 20 ") == [["20"], ["20"]])
        #expect(lines("0") == [])
        #expect(lines("חריש") == [["63"]])
        #expect(lines("קווים") == [["60א", "52", "63"]])
        // The drop-off suffix isn't shown on a destination, so only the stop named with it is found
        #expect(lines("הורדה") == [["20"]])
        // A stop by its name or its whole code, with all its lines
        #expect(lines("רציפים").first?.count == 8)
        #expect(lines("42221") == [["20"]])
        #expect(lines("4222") == [])
        #expect(lines("  ") == lines(""))
        // In another language, still by its Hebrew name
        buses.stops[1].name = "Abba Hillel"
        buses.stops[1].hebrewName = "אבא הלל"
        #expect(lines("אבא הלל") == [["20"]])
        #expect(lines("abba") == [["20"]])
    }

    @Test func theSheetKeepsFarStopsBehindAButtonButNotLightRail() throws {
        var buses = try fixture()
        func codes(_ query: String = "") -> [[String]] {
            let list = BusLines.stopList(buses, query: query)
            return [list.near.map(\.stop.code), list.more.map(\.stop.code)]
        }
        #expect(codes() == [["42220", "42221"], []])
        buses.stops[1].distance = 432
        #expect(codes() == [["42220"], ["42221"]])
        // A search looks through all of them
        #expect(codes("20") == [["42220", "42221"], []])
        buses.stops[1].lightRail = true
        #expect(codes() == [["42220", "42221"], []])
        // Nothing near: they're all listed
        buses.stops[1].lightRail = false
        buses.stops[0].distance = 400
        #expect(codes() == [["42220", "42221"], []])
    }

    @Test func aRowStartsAtTheFirstDepartureTheRiderCanWalkTo() throws {
        var buses = try fixture()
        // 123 m is a two-minute walk: line 20 now also leaves a minute after the train arrives
        buses.departures.append(
            BusDeparture(lineId: "3:20:2", line: "20", stopCode: "42220", time: start.timeIntervalSince1970 * 1000 + 60_000))
        let row = try #require(BusLines.stopSections(buses)[0].rows.first { $0.line.id == "3:20:2" })
        #expect(row.minutes == 19)
        #expect(row.isCatchable)
        #expect(row.later.count == 1)
        // Only the missed one left: it still shows
        buses.departures.removeAll { $0.lineId == "3:20:2" && $0.time != start.timeIntervalSince1970 * 1000 + 60_000 }
        let missed = try #require(BusLines.stopSections(buses)[0].rows.first { $0.line.id == "3:20:2" })
        #expect(missed.minutes == 1)
        #expect(!missed.isCatchable)
    }

    @Test func aRowIsNamedForTheDepartureItShows() throws {
        var buses = try fixture()
        // A short trip of line 20 the rider can't make
        buses.departures.append(
            BusDeparture(
                lineId: "3:20:2", line: "20", destination: "קיצור", stopCode: "42220",
                time: start.timeIntervalSince1970 * 1000 + 60_000))
        let row = try #require(BusLines.stopSections(buses)[0].rows.first { $0.line.id == "3:20:2" })
        #expect(row.line.destination == "מתחם אנרג'י")
        #expect(BusLines.stopSections(buses, query: "קיצור").isEmpty)
    }

    @Test func aRowKeepsItsIdAsItsDeparturesMoveAndPass() throws {
        var buses = try fixture()
        func ids() -> [String] { BusLines.stopSections(buses).flatMap(\.rows).filter { $0.line.id == "3:20:2" }.map(\.id) }
        let before = ids()
        #expect(Set(before).count == 2)
        let live = try #require(buses.departures.firstIndex { $0.live })
        buses.departures[live].time += 60_000
        #expect(ids() == before)
        buses.departures.remove(at: live)
        #expect(ids() == before)
    }

    @Test func aStopTheServerDidntListComesLastKnownByItsCode() throws {
        var buses = try fixture()
        buses.stops.removeAll { $0.code == "42220" }
        let sections = BusLines.stopSections(buses)
        #expect(sections.map(\.stop.code) == ["42221", "42220"])
        #expect(sections[1].stop.name.isEmpty)
        #expect(sections[1].rows.count == 8)
        #expect(sections[1].rows.allSatisfy { $0.stop == nil })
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
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(6 * 3600), now: now) != nil)
        #expect(BusLines.askTime(arrival: now.addingTimeInterval(6 * 3600 + 1), now: now) == nil)
    }

    @Test func theSummaryShowsOnlyTheStarredLinesByTime() throws {
        let buses = try fixture()
        let favorites = [
            FavoriteBusLine(id: "18:63:2", line: "63"), FavoriteBusLine(id: "3:99:1", line: "99"),
            FavoriteBusLine(id: "3:20:2", line: "20"),
        ]
        let summary = BusLines.summary(buses, arrival: start, now: start.addingTimeInterval(-3600), favorites: favorites)
        guard case .departures(let next, let count, let quiet) = summary else {
            Issue.record("Expected departures")
            return
        }
        // 99 doesn't leave in the hour, and keeps its row saying so
        #expect(count == 3)
        #expect(next.map(\.line.line) == ["20", "63"])
        #expect(quiet.map(\.line) == ["99"])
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
        #expect(summary(nil, aheadMinutes: 7 * 60) == .later)
        // Long arrived
        #expect(summary(empty, aheadMinutes: -31) == .hidden)
    }

    @Test func theSummaryHoldsTheSectionsPlaceWhileItLoadsAndSaysWhenItCant() {
        let now = start.addingTimeInterval(-20 * 60)
        let starred = [FavoriteBusLine(id: "3:20:2", line: "20"), FavoriteBusLine(id: "3:99:1", line: "99")]
        #expect(BusLines.summary(nil, arrival: start, now: now, favorites: starred) == .loading(favorites: 2))
        #expect(BusLines.summary(nil, arrival: start, now: now) == .loading(favorites: 0))
        #expect(BusLines.summary(nil, arrival: start, now: now, failed: true) == .unavailable)
        // No bus at all in the hour: one answer for the station, not a row per starred line
        let empty = StationBuses(stationId: 3100, time: start.timeIntervalSince1970 * 1000)
        #expect(BusLines.summary(empty, arrival: start, now: now, favorites: starred) == .none)
    }

    @Test func aDestinationLosesItsDropOffSuffixInEveryLanguage() {
        #expect(BusLines.destination("Tel Aviv Savidor Train Station/Alight") == "Tel Aviv Savidor Train Station")
        #expect(BusLines.destination("TA University /Disembark") == "TA University")
        for suffix in ["Drop-Off", "Drop-off", "Dropoff", "Drop Off"] {
            #expect(BusLines.destination("Cemetery Terminal/\(suffix)") == "Cemetery Terminal")
        }
        #expect(BusLines.destination("מסוף אוניברסיטת ת\"א/הורדה") == "מסוף אוניברסיטת ת\"א")
        #expect(BusLines.destination("محطة طرفية ريدينغ/نزول") == "محطة طرفية ريدينغ")
        #expect(BusLines.destination("مجمع اور يهودا /تنزيل") == "مجمع اور يهودا")
        // A street after the slash, a Metronit stop, and a name that's only the suffix stay
        #expect(BusLines.destination("Leonardo De Vinci/Kaplan") == "Leonardo De Vinci/Kaplan")
        #expect(BusLines.destination("Haifa Center/Metronit Alight") == "Haifa Center/Metronit Alight")
        #expect(BusLines.destination("/הורדה") == "/הורדה")
    }

    @Test func toggleStarsALineOnceAndUnstarsIt() throws {
        let buses = try fixture()
        let rows = BusLines.stopSections(buses)[0].rows
        var favorites = BusLines.toggle([], row: rows[0], in: buses)
        favorites = BusLines.toggle(favorites, row: rows[1], in: buses)
        #expect(favorites.map(\.line) == ["60א", "52"])
        // Named for its row while it doesn't leave
        #expect(favorites[1].destination == rows[1].line.destination)
        #expect(favorites[1].color == rows[1].line.color)
        favorites = BusLines.toggle(favorites, row: rows[0], in: buses)
        #expect(favorites.map(\.line) == ["52"])
    }

    /// Line 20's rows at the near stop, 42220 (in 19 minutes), and the far one, 42221 (in 13)
    private func line20(_ buses: StationBuses) throws -> (near: BoardRow, far: BoardRow) {
        let rows = BusLines.stopSections(buses).flatMap(\.rows).filter { $0.line.id == "3:20:2" }
        try #require(rows.map(\.line.stopCode) == ["42220", "42221"])
        return (rows[0], rows[1])
    }

    private func departures(
        _ buses: StationBuses, _ favorites: [FavoriteBusLine]
    ) throws -> (next: [BoardRow], quiet: [FavoriteBusLine]) {
        let summary = BusLines.summary(buses, arrival: start, now: start, favorites: favorites)
        guard case .departures(let next, _, let quiet) = summary else { throw CancellationError() }
        return (next, quiet)
    }

    @Test func aLineIsStarredAtOneStopAndShowsThatStopsTime() throws {
        let buses = try fixture()
        let (near, far) = try line20(buses)
        let atFar = BusLines.toggle([], row: far, in: buses)
        #expect(BusLines.starredRows(atFar, buses) == [far.id])
        #expect(try departures(buses, atFar).next == [far])
        let atNear = BusLines.toggle([], row: near, in: buses)
        #expect(BusLines.starredRows(atNear, buses) == [near.id])
        #expect(try departures(buses, atNear).next == [near])
        // Not at its stop in the hour: quiet, rather than the other stop's time
        var gone = buses
        gone.departures.removeAll { $0.stopCode == "42221" }
        #expect(try departures(gone, atFar).next.isEmpty)
        #expect(try departures(gone, atFar).quiet == atFar)
    }

    @Test func aLineStarredAtTwoStopsHasARowForEachThatNamesItsStop() throws {
        let buses = try fixture()
        let (near, far) = try line20(buses)
        let both = BusLines.toggle(BusLines.toggle([], row: near, in: buses), row: far, in: buses)
        #expect(both.map(\.stopName) == [near.stop?.name, far.stop?.name])
        let (next, quiet) = try departures(buses, both)
        #expect(next == [far, near])
        #expect(BusLines.linesAtSeveralStops(next: next, quiet: quiet) == ["3:20:2"])
        #expect(BusLines.linesAtSeveralStops(next: [near], quiet: both.suffix(1)) == ["3:20:2"])
        #expect(BusLines.linesAtSeveralStops(next: [near], quiet: []).isEmpty)
        // One star goes, the other stays
        #expect(BusLines.toggle(both, row: near, in: buses).map(\.stopCode) == ["42221"])
    }

    @Test func aLineStarredBeforeStopsWereKeptIsStarredAtTheNearest() throws {
        let buses = try fixture()
        let (near, far) = try line20(buses)
        let old = [FavoriteBusLine(id: "3:99:1", line: "99"), FavoriteBusLine(id: "3:20:2", line: "20")]
        #expect(BusLines.starredRows(old, buses).contains(near.id))
        #expect(!BusLines.starredRows(old, buses).contains(far.id))
        #expect(try departures(buses, old).next == [near])
        #expect(BusLines.toggle(old, row: near, in: buses) == [old[0]])
        // Starring it at the other stop keeps the first star where it was
        let both = BusLines.toggle(old, row: far, in: buses)
        #expect(both.map(\.stopCode) == [nil, "42220", "42221"])
        #expect(both[1].stopName == near.stop?.name)
    }

    @Test func aLineStarredBeforeNamesWereKeptStillDecodes() throws {
        let old = try JSONDecoder().decode(FavoriteBusLine.self, from: Data(#"{"id":"3:20:2","line":"20"}"#.utf8))
        #expect(old == FavoriteBusLine(id: "3:20:2", line: "20"))
        #expect(old.destination.isEmpty && old.color == nil && old.stopCode == nil)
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
        let hadera = try fixture()
        var savidor = hadera
        savidor.stationId = 3700
        let rows = BusLines.stopSections(hadera)[0].rows
        let line63 = try #require(rows.first { $0.line.line == "63" })
        let line20 = try line20(hadera)

        let store = BusFavoritesStore(directory: directory)
        await store.load()
        try store.toggle(line63, in: hadera)
        try store.toggle(line20.near, in: hadera)
        try store.toggle(line20.far, in: savidor)
        #expect(try store.toggle(line63, in: savidor))
        #expect(try store.toggle(line63, in: savidor) == false)
        try await store.save()

        let reopened = BusFavoritesStore(directory: directory)
        await reopened.load()
        #expect(reopened.lines(stationId: 3100).map(\.line) == ["63", "20"])
        #expect(reopened.lines(stationId: 3700).map(\.rowId) == [line20.far.id])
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
