import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

private final class InfoTransport: HTTPTransport {
    let requests = Mutex<[URLRequest]>([])
    let status: Int
    let body: Data

    init(status: Int = 200, body: String) {
        self.status = status
        self.body = Data(body.utf8)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.withLock { $0.append(request) }
        let url = try #require(request.url)
        return (body, try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
}

/// `station-info-api.ts` and its types
struct StationInfoTests {
    private static let info = """
        {
          "schemaVersion": 1, "stationId": "4600", "locale": "en", "name": "Tel Aviv HaShalom",
          "closed": { "until": "2026-09-20T04:00:00", "text": "Closed for works" },
          "notices": [
            { "id": "n1", "date": "2026-09-10", "header": "Elevator works", "content": "<p>Until further notice</p>",
              "link": null, "type": "works" }
          ],
          "parking": { "car": "No parking", "carCost": null, "bike": "Bicycle racks", "bikeCost": null },
          "entrances": [
            { "id": 12, "name": "North", "address": "HaShalom Road", "location": { "lat": 32.0735, "lon": 34.7932 },
              "services": ["Ticket machines", "Toilets"], "inactiveElevators": "Platform 2",
              "hours": [
                { "kind": "entrance", "days": [1, 2, 3, 4, 5], "opens": "04:45", "closes": "00:15", "allDay": false,
                  "closed": false, "note": null },
                { "kind": "ticketOffice", "days": [6], "opens": null, "closes": null, "allDay": false, "closed": true,
                  "note": "Holiday eves" },
                { "kind": "lostAndFound", "days": [1], "opens": "08:00", "closes": "12:00", "allDay": false,
                  "closed": false, "note": null }
              ] }
          ],
          "link": "https://www.rail.co.il/stations/4600", "fetchedAt": "2026-09-13T09:00:00.000Z"
        }
        """

    private static let departures = """
        { "schemaVersion": 1, "stationId": "4600", "generatedAt": "2026-09-13T10:00:00.000Z",
          "realtime": { "available": false }, "lines": [] }
        """

    private func api(status: Int = 200, _ body: String) -> (ServiceStatusAPI, InfoTransport) {
        let transport = InfoTransport(status: status, body: body)
        return (ServiceStatusAPI(client: APIClient(configuration: .local, transport: transport)), transport)
    }

    @Test func theStationsPageIsAskedForInTheRidersLanguage() async throws {
        let (api, transport) = api(Self.info)
        let info = try #require(try await api.getStationInfo(stationId: "4600", language: .hebrew))

        let url = try #require(transport.requests.withLock { $0.first?.url })
        #expect(url.path == "/api/v1/stations/4600/info")
        #expect(url.query == "locale=he")
        #expect(info.closed == StationInfo.Closure(until: "2026-09-20T04:00:00", text: "Closed for works"))
        #expect(info.notices.map(\.header) == ["Elevator works"])
        #expect(info.parking.bike == "Bicycle racks")
        let entrance = try #require(info.entrances.first)
        #expect(entrance.location == StationEntrance.Location(lat: 32.0735, lon: 34.7932))
        #expect(entrance.inactiveElevators == "Platform 2")
        // A kind of hours this build doesn't know still decodes
        #expect(entrance.hours.map(\.kind) == [.entrance, .ticketOffice, .other])
        #expect(entrance.hours(of: .ticketOffice).first?.note == "Holiday eves")
        // Sunday noon: open until a quarter past midnight
        #expect(info.entrances.openState(at: WallClock(day: 1, minutes: 12 * 60)) == .open(until: "00:15"))
    }

    @Test(arguments: [404, 503])
    func aStationWithNothingToShowIsNilNotAnError(status: Int) async throws {
        #expect(try await api(status: status, "nothing").0.getStationInfo(stationId: "4600", language: .english) == nil)
        #expect(try await api(status: status, "nothing").0.getNextTrains(stationId: "4600") == nil)
    }

    @Test func anyOtherFailureThrows() async {
        let (down, _) = api(status: 500, "down")
        await #expect(throws: APIError.self) { try await down.getStationInfo(stationId: "4600", language: .english) }
        await #expect(throws: APIError.self) { try await down.getNextTrains(stationId: "4600") }
        let (newer, _) = api(Self.info.replacing(#""schemaVersion": 1"#, with: #""schemaVersion": 2"#))
        await #expect(throws: APIError.self) { try await newer.getStationInfo(stationId: "4600", language: .english) }
    }

    @Test func theNextTrainsSayWhetherTheLiveFeedIsBehindThem() async throws {
        let (api, transport) = api(Self.departures)
        let departures = try #require(try await api.getNextTrains(stationId: "4600"))
        #expect(transport.requests.withLock { $0.first?.url?.path } == "/api/v1/stations/4600/departures")
        #expect(!departures.realtime.available)
        #expect(departures.trains.isEmpty)
        // An empty board has nothing to say about delays here
        #expect(departures.nextTrainsLevel(now: StatusFixture.now) == nil)
        #expect(Fetched(Optional(departures)) == .loaded(departures))
        #expect(Fetched<StationDepartures>(.some(nil)) == .unavailable)
        #expect(Fetched<StationDepartures>(nil).isLoading)
    }

    @Test func aStationQuerysStateReadsAsLoadingLoadedOrUnavailable() throws {
        let departures = try JSONDecoder().decode(StationDepartures.self, from: Data(Self.departures.utf8))
        #expect(Fetched(QueryState<StationDepartures?>(isFetching: true)) == .loading)
        #expect(Fetched(QueryState<StationDepartures?>()) == .loading)
        #expect(Fetched(QueryState<StationDepartures?>(data: departures)) == .loaded(departures))
        // The server answered that it has nothing, or didn't answer at all
        #expect(Fetched(QueryState<StationDepartures?>(data: .some(nil))) == .unavailable)
        #expect(Fetched(QueryState<StationDepartures?>(error: URLError(.timedOut), isFetching: true)) == .unavailable)
        // What was fetched stays through a failed refresh
        #expect(Fetched(QueryState<StationDepartures?>(data: departures, error: URLError(.timedOut))) == .loaded(departures))

        #expect(StationPageKey(stationId: "3700", language: .hebrew) != StationPageKey(stationId: "3700", language: .english))
        #expect(QueryOptions.serviceStatus.refetchInterval == 30)
        #expect(QueryOptions.serviceStatusGlance.refetchInterval == 300)
        #expect(QueryOptions.stationPage.cacheTime == 86_400)
    }

    @Test func theRidersLanguageOrEnglishOrWhateverThereIs() {
        let text = StatusText(he: "עבודות", en: "Works", ru: "", ar: "")
        #expect(text.localized(in: .hebrew) == "עבודות")
        #expect(text.localized(in: .russian) == "Works")
        #expect(StatusText(he: "עבודות", en: "", ru: "", ar: "").localized(in: .arabic) == "עבודות")
        #expect(StatusText(he: "", en: "", ru: "", ar: "").localized(in: .english) == "")
    }

    @Test func shortDaysAndTheEndOfADisruptionReadAsDateFnsWritesThem() throws {
        #expect((1...7).map { LocalizedDate.shortWeekday(day: $0, language: .english) }
            == ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])
        #expect(LocalizedDate.shortWeekday(day: 7, language: .hebrew) == "שבת")
        #expect(LocalizedDate.shortWeekday(day: 0, language: .english) == "")
        #expect(LocalizedDate.shortWeekday(day: 8, language: .english) == "")

        let end = try #require(IsraelTime.date(fromAPI: "2026-08-23T04:00:00"))
        #expect(LocalizedDate.shortDay(end, language: .english) == "Sun, 23 Aug")
        #expect(LocalizedDate.shortDay(end, language: .hebrew) == "יום א׳, 23 אוג׳")
        #expect(LocalizedDate.shortDay(end, language: .russian) == "вск, 23 авг.")
        #expect(LocalizedDate.shortDay(end, name: "Sun evening", language: .english) == "Sun evening, 23 Aug")
    }
}
