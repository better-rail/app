import Foundation

/// How a train did on one day where the rider gets off (the Android app's `data/history/TrainHistory.kt`; RN has none).
public struct HistoryDay: Sendable, Hashable, Decodable {
    public enum Outcome: Sendable, Hashable, CaseIterable {
        case onTime, late, cancelled, unknown
    }

    /// "2026-12-29"
    public var date: String
    /// Nil when not known, which is not on time
    public var delayMinutes: Int?
    public var cancelled: Bool

    public init(date: String, delayMinutes: Int? = nil, cancelled: Bool = false) {
        self.date = date
        self.delayMinutes = delayMinutes
        self.cancelled = cancelled
    }

    public var outcome: Outcome {
        if cancelled { return .cancelled }
        guard let delayMinutes else { return .unknown }
        return delayMinutes < TrainHistory.lateMinutes ? .onTime : .late
    }
}

/// A train's last days of the same timetable, the oldest first (the server's `/train-history`).
public struct TrainHistory: Sendable, Hashable, Decodable {
    /// Late in a train's history: this many minutes or more, as in a live ride. The service status asks more of a
    /// line, 7.
    public static let lateMinutes = 5

    public var schemaVersion: Int
    /// When it is due by its usual timetable, "08:51", which today's may differ from; nil without a day
    public var arrivalTime: String?
    public var days: [HistoryDay]

    public init(schemaVersion: Int = 1, arrivalTime: String? = nil, days: [HistoryDay] = []) {
        self.schemaVersion = schemaVersion
        self.arrivalTime = arrivalTime
        self.days = days
    }

    /// The days that tell something
    public var counted: Int { days.count { $0.outcome != .unknown } }

    /// It ran on no day that tells something, so it has no usual delay
    public var onlyCancelled: Bool { counted > 0 && days.allSatisfy { $0.delayMinutes == nil } }

    /// The middle day's delay
    public var usualDelay: Int? {
        let delays = days.compactMap(\.delayMinutes).sorted()
        return delays.isEmpty ? nil : delays[(delays.count - 1) / 2]
    }
}

/// The train by its times between the rider's two stations, as its number changes between days
public struct TrainHistoryKey: QueryKey {
    public typealias Value = TrainHistory
    public static let queryName = "trainHistory"

    public var from: Int
    public var to: Int
    public var departure: Date
    public var arrival: Date

    public init(from: Int, to: Int, departure: Date, arrival: Date) {
        self.from = from
        self.to = to
        self.departure = departure
        self.arrival = arrival
    }

    public init(_ train: Train) {
        self.init(
            from: train.originStationId, to: train.destinationStationId, departure: train.departureTime,
            arrival: train.arrivalTime)
    }
}

extension QueryOptions {
    public static let trainHistory = QueryOptions(staleTime: 5 * 60, retry: .count(1))
}

/// The server's `/train-history`.
public struct TrainHistoryAPI: Sendable {
    public var client: APIClient

    public init(client: APIClient) {
        self.client = client
        self.client.timeout = 15
    }

    /// Without a day when nothing is recorded of the train
    public func getHistory(_ key: TrainHistoryKey) async throws(APIError) -> TrainHistory {
        let request = try client.makeRequest(
            method: "GET", path: "train-history",
            query: [
                URLQueryItem(name: "from", value: String(key.from)), URLQueryItem(name: "to", value: String(key.to)),
                URLQueryItem(name: "departure", value: Self.wallClock(key.departure)),
                URLQueryItem(name: "arrival", value: Self.wallClock(key.arrival)),
            ])
        do throws(APIError) {
            let history = try await client.send(request, as: TrainHistory.self)
            // A newer schema is nothing this version can show
            return history.schemaVersion == 1 ? history : TrainHistory()
        } catch {
            // A server that doesn't have it yet
            if case .httpStatus(404, _) = error { return TrainHistory() }
            throw error
        }
    }

    /// "2026-12-29T07:49:00" on Israel's clock
    private static func wallClock(_ date: Date) -> String {
        date.formatted(
            Date.ISO8601FormatStyle(timeZone: IsraelTime.timeZone).year().month().day().dateSeparator(.dash)
                .time(includingFractionalSeconds: false).timeSeparator(.colon))
    }
}

#if DEBUG
extension TrainHistory {
    /// Made-up days, one of five kinds by the time the train leaves: mixed, all on time, all late, with a cancelled one,
    /// and all cancelled. For previews, and debug builds launched with `-SimulateTrainHistory YES`.
    public static func simulated(_ key: TrainHistoryKey) -> TrainHistory {
        let cancelled = -1
        let kinds: [[Int?]] = [
            [nil, nil, 0, 3, 12, 0, 1, 5, 2, 18],
            [nil, nil, nil, nil, nil, nil, nil, 0, 0, 4],
            [nil, nil, nil, nil, nil, nil, nil, 11, 18, 7],
            [0, 2, 0, cancelled, 0, 31, 1, 0, 6, 0],
            [nil, nil, nil, nil, nil, nil, nil, cancelled, cancelled, cancelled],
        ]
        let time = IsraelTime.calendar.dateComponents([.hour, .minute], from: key.departure)
        let delays = kinds[((time.hour ?? 0) + (time.minute ?? 0)) % kinds.count]
        let style = Date.ISO8601FormatStyle(timeZone: IsraelTime.timeZone).year().month().day()
        return TrainHistory(
            arrivalTime: ClockFormat.time(key.arrival, use12Hour: false),
            days: delays.enumerated().map { index, delay in
                let ago = index - (delays.count - 1)
                let date = IsraelTime.calendar.date(byAdding: .day, value: ago, to: key.departure) ?? key.departure
                return HistoryDay(
                    date: date.formatted(style), delayMinutes: delay == cancelled ? nil : delay,
                    cancelled: delay == cancelled)
            })
    }
}
#endif
