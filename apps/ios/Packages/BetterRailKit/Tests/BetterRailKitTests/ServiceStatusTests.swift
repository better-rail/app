import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

private final class StatusTransport: HTTPTransport {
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

struct ServiceStatusTests {
    private static let snapshot = """
        {
          "schemaVersion": 1, "generatedAt": "2026-12-16T10:00:00.000Z", "serviceDate": "2026-12-16",
          "realtime": { "available": true, "updatedAt": "2026-12-16T09:59:40.000Z" },
          "network": { "level": "partSuspended", "counts": { "goodService": 1, "partSuspended": 1, "minorDelays": 1 } },
          "lines": [
            { "lineId": "1", "level": "goodService", "disruptions": [],
              "trains": { "active": 12, "delayed": 0, "cancelled": 0, "maxDelayMinutes": 0 },
              "line": { "badge": "1", "color": "#E11B22", "name": { "he": "א", "en": "A" }, "stationIds": ["1600", "3700"] } },
            { "lineId": "2", "level": "minorDelays",
              "disruptions": [
                { "id": "2-delays", "kind": "delays", "level": "minorDelays", "section": null, "source": "realtime",
                  "trains": [
                    { "trainNumber": 221, "status": "delayed", "originStationId": "1600", "destinationStationId": "5900",
                      "departureTime": "2026-12-16T11:02:00", "arrivalTime": "2026-12-16T13:10:00", "delayMinutes": 7 }
                  ] }
              ],
              "trains": { "active": 9, "delayed": 1, "cancelled": 0, "maxDelayMinutes": 7 },
              "line": { "badge": "2", "color": "#F58220", "name": { "he": "ב", "en": "B" }, "stationIds": [] } },
            { "lineId": "6", "level": "partSuspended",
              "disruptions": [
                { "id": "6-works", "kind": "suspension", "level": "partSuspended", "source": "announcement",
                  "section": { "fromStationId": "2800", "toStationId": "2820", "stationIds": ["2800", "2820"] },
                  "trains": [],
                  "reason": { "he": "עבודות תשתית", "en": "Infrastructure works", "ru": "", "ar": "أعمال" },
                  "alternatives": [
                    { "mode": "shuttle", "free": true,
                      "description": { "he": "אוטובוסים", "en": "Shuttle buses", "ru": "Автобусы", "ar": "حافلات" } }
                  ],
                  "link": "https://www.rail.co.il/updates/1", "validity": { "from": "2026-12-16T00:00:00", "to": null } },
                { "id": "6-new", "kind": "somethingNew", "level": "somethingWorse", "section": null, "trains": [] }
              ],
              "trains": { "active": 3, "delayed": 0, "cancelled": 0, "maxDelayMinutes": 0 },
              "line": { "badge": "6", "color": "#0072BC", "name": { "he": "ו", "en": "F" }, "stationIds": [] } }
          ],
          "updates": [
            { "id": "update:1", "category": "disruption", "status": "upcoming", "prominent": false,
              "title": { "he": "שינויים בקו החוף", "en": "Changes on the coastal line", "ru": "", "ar": "" },
              "reason": { "he": "עבודות תשתית", "en": "Infrastructure works", "ru": "", "ar": "" },
              "summary": { "he": "תחנת בנימינה תיסגר", "en": "Binyamina is closed", "ru": "", "ar": "" },
              "details": [{ "he": "היסעים ללא עלות", "en": "Shuttles are free", "ru": "", "ar": "" }],
              "lineIds": ["1", "2", "3"], "closedStationIds": ["2820", "2800"],
              "closures": [
                { "lineId": "1", "section": { "fromStationId": "2300", "toStationId": "3100", "stationIds": ["2300", "2800", "2820", "3100"] } }],
              "validity": { "from": "2027-01-08T00:00:00", "to": "2027-01-09T04:00:00" },
              "link": "https://www.rail.co.il?page=binyamina-080127" },
            { "id": "update:2", "category": "something new", "status": "something new", "prominent": true,
              "title": { "he": "א", "en": "A", "ru": "", "ar": "" }, "summary": { "he": "א", "en": "A", "ru": "", "ar": "" },
              "details": [], "lineIds": [], "closures": [], "closedStationIds": [], "validity": { "from": "2026-12-16T00:00:00", "to": null } }
          ]
        }
        """

    private static let departures = """
        {
          "schemaVersion": 1, "stationId": "3700", "generatedAt": "2026-12-16T10:00:00.000Z",
          "realtime": { "available": true },
          "lines": [
            { "lineId": "1",
              "directions": [
                { "towardsStationId": "1600",
                  "trains": [
                    { "trainNumber": 114, "time": "2026-12-16T12:07:00", "delayMinutes": 4, "platform": 2,
                      "destinationStationId": "1600", "cancelled": false, "live": true }
                  ] }
              ] }
          ]
        }
        """

    @Test func screensUseTheRecentStatusOnlyDuringInitialLoading() {
        let now = StatusFixture.now
        let closed = StatusFixture.snapshot([StatusFixture.lineStatus("6", .suspended)])
        let cached = QueryState(data: closed, dataUpdatedAt: now)
        let loading = QueryState<ServiceStatusSnapshot>(isFetching: true)
        let bridged = loading.bridged(by: cached, now: now)
        #expect(bridged.data == closed)
        #expect(bridged.dataUpdatedAt == now)
        #expect(bridged.isFetching)
        let expiry = now.addingTimeInterval(QueryOptions.serviceStatus.cacheTime)
        #expect(loading.bridged(by: cached, now: expiry).data == nil)

        let offline = QueryState<ServiceStatusSnapshot>(error: URLError(.notConnectedToInternet))
        #expect(offline.bridged(by: cached, now: now).data == nil)
        let open = StatusFixture.snapshot([StatusFixture.lineStatus("6", .goodService)])
        #expect(QueryState(data: open, isFetching: true).bridged(by: cached, now: now).data == open)
    }

    @Test func announcedChangesDecodeAndMayBeMissing() throws {
        let decoder = JSONDecoder()
        let updates = try #require(
            try decoder.decode(ServiceStatusSnapshot.self, from: Data(Self.snapshot.utf8)).updates)
        #expect(updates.map(\.status) == [.upcoming, .current])
        #expect(updates.map(\.prominent) == [false, true])
        #expect(updates[0].reason?.localized(in: .english) == "Infrastructure works" && updates[1].reason == nil)
        #expect(updates[0].details.map { $0.localized(in: .russian) } == ["Shuttles are free"])
        #expect(updates[0].validity.to == "2027-01-09T04:00:00")
        #expect(updates[1].link == nil && updates[1].validity.to == nil)
        // An older server sends none
        let older = Data(#"{"schemaVersion": 1, "generatedAt": "2026-12-16T10:00:00.000Z", "lines": []}"#.utf8)
        #expect(try decoder.decode(ServiceStatusSnapshot.self, from: older).updates == nil)
    }

    @Test func statusDecodesWithItsDisruptionsWorstFirst() async throws {
        let transport = StatusTransport(body: Self.snapshot)
        let api = ServiceStatusAPI(client: APIClient(configuration: .local, transport: transport))
        let status = try await api.getServiceStatus()

        #expect(transport.requests.withLock { $0.first?.url?.path } == "/api/v1/service-status")
        #expect(status.disruptedLines.map(\.lineId) == ["6", "2"])
        let works = try #require(status.line("6")?.disruptions.first)
        #expect(works.kind.stopsService)
        #expect(works.section?.stationIds == ["2800", "2820"])
        #expect(works.reason?.text(in: .english) == "Infrastructure works")
        // No Russian text: Hebrew stands in
        #expect(works.reason?.text(in: .russian) == "עבודות תשתית")
        #expect(works.alternatives?.first?.free == true)
        #expect(status.line("2")?.disruptions.first?.trains.first?.delayMinutes == 7)
    }

    @Test func aKindOrLevelThisBuildDoesNotKnowStillDecodes() async throws {
        let api = ServiceStatusAPI(client: APIClient(configuration: .local, transport: StatusTransport(body: Self.snapshot)))
        let unknown = try #require(try await api.getServiceStatus().line("6")?.disruptions.last)
        #expect(unknown.kind == .other)
        #expect(unknown.level == .unknown)
        #expect(!unknown.level.isDisrupted)
    }

    @Test func levelsCompareBySeverity() {
        #expect(ServiceStatusLevel.suspended.severity(over: .minorDelays) > 0)
        #expect(ServiceStatusLevel.goodService.severity(over: .minorDelays) < 0)
    }

    @Test func theHeadlineSaysWhenNothingRuns() {
        func headline(_ levels: ServiceStatusLevel...) -> ServiceStatusLevel {
            StatusFixture.snapshot(levels.enumerated().map { StatusFixture.lineStatus("\($0 + 1)", $1) }).headlineLevel
        }
        // Shabbat and holidays: no line has a train, which isn't good service
        #expect(headline(.noService, .noService) == .noService)
        #expect(headline(.noService, .goodService) == .goodService)
        #expect(headline(.noService, .unknown, .goodService) == .unknown)
        #expect(headline(.noService, .minorDelays, .unknown, .suspended) == .suspended)
    }

    @Test func departuresDecodeWithTheirClockTime() async throws {
        let transport = StatusTransport(body: Self.departures)
        let api = ServiceStatusAPI(client: APIClient(configuration: .local, transport: transport))
        let departures = try await api.getDepartures(stationId: "3700")

        #expect(transport.requests.withLock { $0.first?.url?.path } == "/api/v1/stations/3700/departures")
        let train = try #require(departures.lines.first?.directions.first?.trains.first)
        #expect(train.clock == "12:07")
        #expect(train.delayMinutes == 4)
        #expect(train.platform == 2)
    }

    @Test func aServerWithoutTheRouteThrows() async {
        let api = ServiceStatusAPI(
            client: APIClient(configuration: .local, transport: StatusTransport(status: 404, body: "Not found")))
        await #expect(throws: APIError.self) { try await api.getServiceStatus() }
    }

    @Test func anotherSchemaIsRefused() async {
        let api = ServiceStatusAPI(
            client: APIClient(
                configuration: .local,
                transport: StatusTransport(body: #"{"schemaVersion":2,"generatedAt":"","lines":[]}"#)))
        await #expect(throws: APIError.self) { try await api.getServiceStatus() }
    }
}
