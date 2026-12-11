import Foundation

/// The reminder the server sends before a recurring ride leaves, and what it carries for opening the route
/// (`recurring-ride-notifications.ts`). iOS shows it as a regular alert; its custom keys sit in the push payload.
public struct RecurringRideReminder: Sendable, Hashable {
    public static let type = "recurring-ride"

    public var recurringRideId: String
    public var originId: Int
    public var destinationId: Int
    /// The departure: the server sends the real instant, in ms
    public var departureAt: Date

    public init(recurringRideId: String, originId: Int, destinationId: Int, departureAt: Date) {
        self.recurringRideId = recurringRideId
        self.originId = originId
        self.destinationId = destinationId
        self.departureAt = departureAt
    }

    /// The reminder in a notification's payload (`userInfo`), wherever it's nested (`findRecurringRideReminder`).
    public static func find(in payload: Any?, depth: Int = 0) -> RecurringRideReminder? {
        guard depth <= 5 else { return nil }
        let values: [Any]
        if let record = payload as? [AnyHashable: Any] {
            if record["type"] as? String == type { return parse(record) }
            values = Array(record.values)
        } else if let list = payload as? [Any] {
            values = list
        } else {
            return nil
        }
        for value in values {
            if let found = find(in: value, depth: depth + 1) { return found }
        }
        return nil
    }

    /// Whether to present a notification while the app is open: only a reminder (`shouldPresentNotification` on iOS).
    public static func shouldPresent(payload: [AnyHashable: Any]) -> Bool {
        find(in: payload) != nil
    }

    private static func parse(_ raw: [AnyHashable: Any]) -> RecurringRideReminder? {
        let id = jsString(raw["recurringRideId"])
        guard !id.isEmpty, let origin = jsNumber(raw["originId"]), origin.isInteger,
            let destination = jsNumber(raw["destinationId"]), destination.isInteger,
            let departure = jsNumber(raw["departureAt"]), departure.isFinite,
            let originId = Int(exactly: origin), let destinationId = Int(exactly: destination)
        else { return nil }
        return RecurringRideReminder(
            recurringRideId: id, originId: originId, destinationId: destinationId,
            departureAt: Date(timeIntervalSince1970: departure / 1000)
        )
    }

    /// JS `String(value ?? "")`, for the values a push carries
    private static func jsString(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: ""
        case let string as String: string
        case let number as NSNumber: number.stringValue
        default: String(describing: value!)
        }
    }

    /// JS `Number(value)` for strings and numbers; nil where it's NaN
    private static func jsNumber(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber:
            return number.doubleValue
        case let string as String:
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return 0 }
            return Double(trimmed).flatMap { $0.isNaN ? nil : $0 }
        default:
            return nil
        }
    }
}

extension Double {
    fileprivate var isInteger: Bool { isFinite && rounded(.towardZero) == self }
}
