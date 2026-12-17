import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// Answers every request with a fixed response and keeps the requests.
private final class StubTransport: HTTPTransport {
    let requests = Mutex<[URLRequest]>([])
    let status: Int
    let body: Data

    init(status: Int = 200, body: Data) {
        self.status = status
        self.body = body
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.withLock { $0.append(request) }
        let url = try #require(request.url)
        return (body, try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
}

struct RouteAPITests {
    private func json(_ body: SearchTrainsRequest) throws -> NSDictionary {
        try #require(JSONSerialization.jsonObject(with: APIClient.makeEncoder().encode(body)) as? NSDictionary)
    }

    @Test func requestBodyMatchesRN() throws {
        let body = try SearchTrainsRequest(
            originId: "3700", destinationId: "2300", date: "2026-12-13", hour: "07:00", viaStation: "4600"
        )
        // Numbers stay numbers and the fixed fields are strings, as route-api.ts sends them
        let expected: NSDictionary = [
            "methodName": "searchTrainLuzForDateTime", "fromStation": 3700, "toStation": 2300, "date": "2026-12-13",
            "hour": "07:00", "systemType": "1", "scheduleType": "ByDeparture", "languageId": "Hebrew", "viaStation": 4600,
        ]
        #expect(try json(body) == expected)
    }

    @Test(arguments: [nil, ""])
    func noViaStationLeavesTheKeyOut(via: String?) throws {
        let body = try SearchTrainsRequest(originId: "3700", destinationId: "2300", date: "2026-12-13", hour: "07:00", viaStation: via)
        #expect(try json(body)["viaStation"] == nil)
    }

    @Test func nonNumericStationIsRejected() {
        #expect(throws: APIError.self) {
            try SearchTrainsRequest(originId: "", destinationId: "2300", date: "2026-12-13", hour: "07:00")
        }
    }

    @Test func getRoutesPostsTheSearchAndNormalizes() async throws {
        let transport = StubTransport(body: try Fixture.data("search-train-response"))
        let client = APIClient(configuration: .init(baseURL: try #require(URL(string: "https://example.test/api/v1"))), transport: transport)
        let api = RouteAPI(client: client, stations: try Stations.current.get())

        let routes = try await api.getRoutes(originId: "1600", destinationId: "7320", date: "2026-12-13", hour: "07:00")

        #expect(routes.count == 6)
        let request = try #require(transport.requests.withLock { $0.first })
        #expect(request.url?.absoluteString == "https://example.test/api/v1/rail-api/rjpa/api/v1/timetable/searchTrainForMobile")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let sent = try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary })
        #expect(sent["fromStation"] as? Int == 1600)
    }

    @Test func serverErrorIsAnHTTPStatus() async throws {
        let client = APIClient(transport: StubTransport(status: 502, body: Data()))
        let api = RouteAPI(client: client, stations: try Stations.current.get())
        let error = await #expect(throws: APIError.self) {
            try await api.getRoutes(originId: "1600", destinationId: "7320", date: "2026-12-13", hour: "07:00")
        }
        guard case .httpStatus(502, _) = error else {
            Issue.record("expected HTTP 502, got \(String(describing: error))")
            return
        }
    }
}
