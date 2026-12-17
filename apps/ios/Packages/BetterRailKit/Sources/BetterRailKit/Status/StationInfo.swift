import Foundation

/// Whose hours a row holds: the entrance's gates, the ticket office, or the customer-service desk
/// (`station-info.types.ts`, the server's `apps/api/src/types/station-info.ts`). A kind this build doesn't know reads
/// as `other`, which no table shows.
public enum StationHoursKind: String, Sendable, Hashable, Decodable {
    case entrance, ticketOffice, customerService, other

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

/// One row of an entrance's opening hours
public struct StationHours: Sendable, Hashable, Decodable {
    public var kind: StationHoursKind
    /// Days of the week these hours apply to: 1 = Sunday … 7 = Saturday
    public var days: [Int]
    /// "HH:mm"; nil when closed all day or open around the clock. A closing time before the opening time is past
    /// midnight.
    public var opens: String?
    public var closes: String?
    /// Open around the clock
    public var allDay: Bool
    /// Closed all day
    public var closed: Bool
    /// Something the page says beside the hours ("intermittently"), as it says it
    public var note: String?

    public init(
        kind: StationHoursKind, days: [Int], opens: String? = nil, closes: String? = nil, allDay: Bool = false,
        closed: Bool = false, note: String? = nil
    ) {
        self.kind = kind
        self.days = days
        self.opens = opens
        self.closes = closes
        self.allDay = allDay
        self.closed = closed
        self.note = note
    }
}

public struct StationEntrance: Sendable, Hashable, Decodable, Identifiable {
    public struct Location: Sendable, Hashable, Decodable {
        public var lat: Double
        public var lon: Double

        public init(lat: Double, lon: Double) {
            self.lat = lat
            self.lon = lon
        }
    }

    public var id: Int
    public var name: String
    public var address: String?
    public var location: Location?
    public var hours: [StationHours]
    /// Facilities at the entrance, named as the page names them ("Ticket machines", "Public toilets")
    public var services: [String]
    /// Elevators out of service, as the page puts it; nil when it says nothing
    public var inactiveElevators: String?

    public init(
        id: Int, name: String, address: String? = nil, location: Location? = nil, hours: [StationHours],
        services: [String] = [], inactiveElevators: String? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.location = location
        self.hours = hours
        self.services = services
        self.inactiveElevators = inactiveElevators
    }
}

/// A notice about the station on its page ("the northern entrance opens…")
public struct StationNotice: Sendable, Hashable, Decodable, Identifiable {
    public var id: String
    /// "dd.MM.yyyy" as the page gives it; nil when missing
    public var date: String?
    public var header: String
    public var content: String
    public var link: String?
    /// The page's category ("Special", "Permanent"…)
    public var type: String
}

/// A station's page from Israel Railways, cleaned up by the server (`GET /stations/:id/info`): the entrances with
/// their opening hours and those of the ticket office and the customer-service desk, the facilities at each, notices
/// about the station, and parking.
public struct StationInfo: Sendable, Hashable, Decodable {
    /// The whole station is closed
    public struct Closure: Sendable, Hashable, Decodable {
        /// An ISO date, or nil
        public var until: String?
        /// What the page says about it
        public var text: String?
    }

    public struct Parking: Sendable, Hashable, Decodable {
        public var car: String?
        public var carCost: String?
        public var bike: String?
        public var bikeCost: String?
    }

    public var schemaVersion: Int
    public var stationId: String
    /// The language the page is in: "he", "en", "ru" or "ar"
    public var locale: String
    public var name: String
    /// nil while the station is open as usual
    public var closed: Closure?
    public var notices: [StationNotice]
    public var parking: Parking
    public var entrances: [StationEntrance]
    /// The station's page on the Israel Railways site
    public var link: String
    /// When this was read from Israel Railways
    public var fetchedAt: String
}
