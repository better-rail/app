import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

struct TrainHistoryTests {
    private func key(minutesLater: Int = 0) throws -> TrainHistoryKey {
        let departure = try #require(IsraelTime.date(fromAPI: "2026-12-29T07:49:00"))
        return TrainHistoryKey(
            from: 3700, to: 2100, departure: departure.addingTimeInterval(Double(minutesLater) * 60),
            arrival: try #require(IsraelTime.date(fromAPI: "2026-12-29T09:08:00")))
    }

    private func history(_ delays: Int?...) -> TrainHistory {
        TrainHistory(arrivalTime: "08:51", days: delays.map { HistoryDay(date: "2026-12-29", delayMinutes: $0) })
    }

    @Test func readsTheServersDays() async throws {
        let transport = HistoryTransport(
            status: 200,
            body: """
                {"schemaVersion":1,"arrivalTime":"08:51","days":[
                {"date":"2026-12-24","delayMinutes":null,"cancelled":false},
                {"date":"2026-12-27","delayMinutes":null,"cancelled":true},
                {"date":"2026-12-28","delayMinutes":4,"cancelled":false},
                {"date":"2026-12-29","delayMinutes":5,"cancelled":false}]}
                """)
        let api = TrainHistoryAPI(client: APIClient(configuration: .production, transport: transport))
        let history = try await api.getHistory(key())
        #expect(history.arrivalTime == "08:51")
        // Four minutes is on time and five is late; what isn't known is neither
        #expect(history.days.map(\.outcome) == [.unknown, .cancelled, .onTime, .late])
        #expect(history.counted == 3)
        let url = try #require(transport.urls.withLock { $0.first })
        #expect(
            url.absoluteString == "https://api.better-rail.co.il/api/v1/train-history?from=3700&to=2100"
                + "&departure=2026-12-29T07:49:00&arrival=2026-12-29T09:08:00")
    }

    @Test func theUsualDelayIsTheMiddleDays() {
        #expect(history(18, nil, 2, 5).usualDelay == 5)
        #expect(history(18, 2).usualDelay == 2)
        #expect(history(nil, nil).usualDelay == nil)
    }

    @Test func aTrainCancelledEveryTimeHasNoUsualDelay() {
        func history(_ days: (delay: Int?, cancelled: Bool)...) -> TrainHistory {
            TrainHistory(
                arrivalTime: "08:51",
                days: days.map { HistoryDay(date: "2026-12-29", delayMinutes: $0.delay, cancelled: $0.cancelled) })
        }
        let cancelled = history((nil, false), (nil, true), (nil, true))
        #expect(cancelled.onlyCancelled)
        #expect(cancelled.usualDelay == nil)
        #expect(cancelled.counted == 2)
        #expect(!history((nil, true), (3, false)).onlyCancelled)
        // Days nothing is known of aren't cancelled
        #expect(!history((nil, false), (nil, false)).onlyCancelled)
    }

    @Test func aServerWithoutHistoriesHasNoneAndAFailureIsNotOne() async throws {
        func ask(_ status: Int, _ body: String = "") async throws -> TrainHistory {
            let transport = HistoryTransport(status: status, body: body)
            return try await TrainHistoryAPI(client: APIClient(configuration: .production, transport: transport))
                .getHistory(key())
        }
        #expect(try await ask(404) == TrainHistory())
        #expect(try await ask(200, #"{"schemaVersion":2,"arrivalTime":"08:51","days":[]}"#) == TrainHistory())
        await #expect(throws: APIError.self) { try await ask(500) }
    }

    @Test func theMadeUpDaysHaveEveryStateTheSheetDraws() throws {
        let outcomes = try (0..<5).flatMap { TrainHistory.simulated(try key(minutesLater: $0)).days.map(\.outcome) }
        #expect(Set(outcomes) == Set(HistoryDay.Outcome.allCases))
        #expect(TrainHistory.simulated(try key()).days.last?.date == "2026-12-29")
    }
}

private final class HistoryTransport: HTTPTransport {
    let urls = Mutex<[URL]>([])
    let status: Int
    let body: String

    init(status: Int, body: String) {
        self.status = status
        self.body = body
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        urls.withLock { $0.append(url) }
        return (
            Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        )
    }
}
