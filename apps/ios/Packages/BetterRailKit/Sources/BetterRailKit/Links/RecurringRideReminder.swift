import Foundation

/// The reminder the server sends before a recurring ride leaves (`recurring-ride-notifications.ts`). A tap opens the
/// route list at its departure; while the app is open, it's the only notification shown in the foreground.
public struct RecurringRideReminder: Sendable, Hashable {
    public static let type = "recurring-ride"

    public var recurringRideId: String
    public var originId: Int
    public var destinationId: Int
    /// The real departure instant (the payload's `departureAt` milliseconds)
    public var departureAt: Date

    public init(recurringRideId: String, originId: Int, destinationId: Int, departureAt: Date) {
        self.recurringRideId = recurringRideId
        self.originId = originId
        self.destinationId = destinationId
        self.departureAt = departureAt
    }

    /// The reminder in a notification's payload (`userInfo`), wherever it's nested, as `findRecurringRideReminder`.
    /// The values may be strings or numbers.
    public static func find(in payload: Any?) -> RecurringRideReminder? {
        find(in: payload, depth: 0)
    }

    private static func find(in raw: Any?, depth: Int) -> RecurringRideReminder? {
        guard depth <= 5 else { return nil }
        if let record = raw as? [AnyHashable: Any] {
            if record["type"] as? String == type { return parse(record) }
            return record.values.lazy.compactMap { find(in: $0, depth: depth + 1) }.first
        }
        if let list = raw as? [Any] {
            return list.lazy.compactMap { find(in: $0, depth: depth + 1) }.first
        }
        return nil
    }

    private static func parse(_ raw: [AnyHashable: Any]) -> RecurringRideReminder? {
        let id: String =
            switch raw["recurringRideId"] {
            case nil, is NSNull: ""
            case let text as String: text
            case let value?: "\(value)"
            }
        let origin = JSCoercion.number(fromAny: raw["originId"])
        let destination = JSCoercion.number(fromAny: raw["destinationId"])
        let departure = JSCoercion.number(fromAny: raw["departureAt"])
        guard !id.isEmpty, let originId = integer(origin), let destinationId = integer(destination), departure.isFinite
        else { return nil }
        return RecurringRideReminder(
            recurringRideId: id, originId: originId, destinationId: destinationId,
            departureAt: Date(timeIntervalSince1970: departure / 1000)
        )
    }

    /// `Number.isInteger`
    private static func integer(_ value: Double) -> Int? {
        value.isFinite && value.rounded(.towardZero) == value ? Int(exactly: value) : nil
    }
}
