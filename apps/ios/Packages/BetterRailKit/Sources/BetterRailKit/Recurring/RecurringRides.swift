import Foundation

public enum RecurringRideMode: String, Sendable, Codable, Hashable {
    case auto, notify
}

/// A ride the device repeats on given weekdays, or runs once on a date (`RecurringRide` in `device-api.ts`, the
/// server's `RecurringRideSchema`).
public struct RecurringRide: Sendable, Codable, Hashable, Identifiable {
    public var id: String
    public var originId: Int
    public var destinationId: Int
    public var viaStationId: Int?
    /// "HH:mm", Israel time
    public var departureTime: String
    /// 0 = Sunday … 6 = Saturday; empty for a one-time ride
    public var days: [Int]
    /// "YYYY-MM-DD", Israel time: the one date a one-time ride runs on
    public var date: String?
    public var leadMinutes: Int
    public var mode: RecurringRideMode
    public var enabled: Bool
    /// "YYYY-MM-DD" dates the ride is skipped on
    public var skipDates: [String]

    public init(
        id: String, originId: Int, destinationId: Int, viaStationId: Int? = nil, departureTime: String, days: [Int],
        date: String? = nil, leadMinutes: Int, mode: RecurringRideMode, enabled: Bool = true, skipDates: [String] = []
    ) {
        self.id = id
        self.originId = originId
        self.destinationId = destinationId
        self.viaStationId = viaStationId
        self.departureTime = departureTime
        self.days = days
        self.date = date
        self.leadMinutes = leadMinutes
        self.mode = mode
        self.enabled = enabled
        self.skipDates = skipDates
    }

    /// RN reads an empty date as none (`Boolean(ride.date)`)
    var oneTimeDate: String? { date?.isEmpty == false ? date : nil }

    /// Whether a one-time ride's train already left, on Israel's clock (`isPastOneTimeRide`).
    public func isPastOneTimeRide(at now: Date) -> Bool {
        guard let date = oneTimeDate else { return false }
        return "\(date)T\(departureTime)" <= IsraelTimeKeys.minuteKey(now)
    }
}

/// A route, via station and departure time: what a weekly ride and a one-time ride can share.
public struct RecurringTrip: Sendable, Hashable {
    public var originId: Int
    public var destinationId: Int
    public var viaStationId: Int?
    /// "HH:mm"
    public var departureTime: String

    public init(originId: Int, destinationId: Int, viaStationId: Int? = nil, departureTime: String) {
        self.originId = originId
        self.destinationId = destinationId
        self.viaStationId = viaStationId
        self.departureTime = departureTime
    }
}

/// The device's recurring rides (`models/recurring-rides`).
public struct RecurringRidesState: Sendable, Codable, Hashable {
    /// The most rides the server keeps per device (`MAX_RECURRING_RIDES`)
    public static let maxRides = 10

    public var rides: [RecurringRide]

    public init(rides: [RecurringRide] = []) {
        self.rides = rides
    }

    /// Loads saved rides; a one-time ride is done once its train left (`hydrateRecurringRidesStore`).
    public init(loading rides: [RecurringRide], now: Date) {
        self.rides = rides.filter { !$0.isPastOneTimeRide(at: now) }
    }

    /// Adds the ride, or replaces the one with its id.
    public mutating func save(_ ride: RecurringRide, now: Date) {
        // A one-time ride whose train left doesn't hold a place against the limit
        var kept = rides.filter { !$0.isPastOneTimeRide(at: now) }
        if let index = kept.firstIndex(where: { $0.id == ride.id }) {
            kept[index] = ride
        } else {
            kept = Array((kept + [ride]).prefix(Self.maxRides))
        }
        rides = kept
    }

    public mutating func setEnabled(id: String, _ enabled: Bool) {
        for index in rides.indices where rides[index].id == id { rides[index].enabled = enabled }
    }

    public mutating func remove(id: String) {
        rides.removeAll { $0.id == id }
    }

    /// Drops one-time rides whose train left. Returns whether anything changed: unchanged rides don't re-sync.
    @discardableResult
    public mutating func pruneExpired(now: Date) -> Bool {
        let kept = rides.filter { !$0.isPastOneTimeRide(at: now) }
        guard kept.count != rides.count else { return false }
        rides = kept
        return true
    }

    /// The saved ride a save for `trip` replaces: the one-time ride on `date`, or without a date, the weekly ride.
    public func rideToSaveOver(_ trip: RecurringTrip, date: String? = nil) -> RecurringRide? {
        let date = date?.isEmpty == false ? date : nil
        return rides.first { ride in
            ride.originId == trip.originId && ride.destinationId == trip.destinationId
                && ride.viaStationId == trip.viaStationId && ride.departureTime == trip.departureTime
                && (date.map { ride.date == $0 } ?? (ride.oneTimeDate == nil))
        }
    }

    /// What a save from the sheet replaces, looked up as it saves: the ride it opened with (by id), or the trip's ride
    /// of that kind, which an earlier save may have added since, so the trip doesn't get it twice under another id.
    public func rideToReplace(saved: RecurringRide?, trip: RecurringTrip, date: String?) -> RecurringRide? {
        if let saved { return rides.first { $0.id == saved.id } ?? saved }
        return rideToSaveOver(trip, date: date)
    }

    /// The saved ride for this trip's train on `date`: its one-time ride if there is one, else the weekly ride.
    public func findRide(_ trip: RecurringTrip, date: String? = nil) -> RecurringRide? {
        if let date, !date.isEmpty, let once = rideToSaveOver(trip, date: date) { return once }
        return rideToSaveOver(trip)
    }
}
