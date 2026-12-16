import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// Answers with a fixed response and keeps the requests.
private final class RecordingTransport: HTTPTransport {
    let requests = Mutex<[URLRequest]>([])
    let body: Data

    init(body: String) {
        self.body = Data(body.utf8)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.withLock { $0.append(request) }
        let url = try #require(request.url)
        return (body, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }

    func sent() throws -> (method: String?, url: String?, body: NSDictionary) {
        let request = try #require(requests.withLock { $0.last })
        let body = try #require(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary })
        return (request.httpMethod, request.url?.absoluteString, body)
    }
}

/// The alarm endpoints, with the bodies `ride-api.ts` sends
struct RideAlarmAPITests {
    private func api(_ transport: RecordingTransport) throws -> RideAlarmAPI {
        RideAlarmAPI(client: APIClient(configuration: .init(baseURL: try #require(URL(string: "https://example.test/api/v1"))), transport: transport))
    }

    @Test func setsTheAlarmAndReadsWhenEachStopRings() async throws {
        let transport = RecordingTransport(body: #"{"success":true,"stops":[{"train":0,"fireDate":1797141180000},{"train":1,"fireDate":1797143280000}]}"#)
        let request = SetRideAlarmRequest(
            rideId: "ride-1", token: "apns-token", alarmId: "6f9619ff-8b86-4d11-b42d-00c04fc964ff", leadMinutes: 5,
            stops: [0, 1], locale: "he"
        )

        let stops = try await api(transport).setRideAlarm(request)

        #expect(stops == [.init(train: 0, fireDate: Date(timeIntervalSince1970: 1_797_141_180)), .init(train: 1, fireDate: Date(timeIntervalSince1970: 1_797_143_280))])
        let sent = try transport.sent()
        #expect(sent.method == "PUT")
        #expect(sent.url == "https://example.test/api/v1/ride/alarm")
        let expected: NSDictionary = [
            "rideId": "ride-1", "token": "apns-token", "alarmId": "6f9619ff-8b86-4d11-b42d-00c04fc964ff", "leadMinutes": 5,
            "stops": [0, 1], "locale": "he",
        ]
        #expect(sent.body == expected)
    }

    @Test func aRefusedAlarmHasNoStops() async throws {
        let transport = RecordingTransport(body: #"{"success":false}"#)
        let request = SetRideAlarmRequest(rideId: "ride-1", token: "t", alarmId: "a", leadMinutes: 5, stops: [1], locale: "en")

        #expect(try await api(transport).setRideAlarm(request) == nil)
    }

    @Test func removesTheAlarm() async throws {
        let transport = RecordingTransport(body: #"{"success":true}"#)

        #expect(try await api(transport).removeRideAlarm(rideId: "ride-1"))

        let sent = try transport.sent()
        #expect(sent.method == "DELETE")
        #expect(sent.url == "https://example.test/api/v1/ride/alarm")
        #expect(sent.body == ["rideId": "ride-1"])
    }
}
