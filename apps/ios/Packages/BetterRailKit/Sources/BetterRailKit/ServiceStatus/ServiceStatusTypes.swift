import Foundation

// The server's service-status contract (`service-status.types.ts`, which mirrors apps/api/src/types/service-status.ts).
// Station ids are the app's "3700"-style ids. Times stay the strings the server sends: naive wall-clock ISO strings
// for trains and validity ("2026-09-10T08:30:00"), real UTC for `generatedAt` and the `updatedAt`s.

/// A value the server may add to later; an unknown one reads as `fallback` instead of failing the whole snapshot.
public protocol LenientStringEnum: RawRepresentable, Codable, Sendable, Hashable where RawValue == String {
    static var fallback: Self { get }
}

extension LenientStringEnum {
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? Self.fallback
    }
}

/// Ordered from healthiest to most disrupted; `unknown` sorts last (`SERVICE_STATUS_LEVELS`).
public enum ServiceStatusLevel: String, CaseIterable, LenientStringEnum {
    case goodService, minorDelays, severeDelays, partSuspended, suspended, noService, unknown

    public static let fallback = ServiceStatusLevel.unknown

    /// Positive when `self` is worse than `other` (`compareServiceStatusLevels`).
    public func compare(_ other: ServiceStatusLevel) -> Int {
        Self.allCases.firstIndex(of: self)! - Self.allCases.firstIndex(of: other)!
    }

    /// The line is running, but not as scheduled (`isDisruptedLevel`).
    public var isDisrupted: Bool {
        switch self {
        case .minorDelays, .severeDelays, .partSuspended, .suspended: true
        default: false
        }
    }
}

public enum DisruptionKind: String, CaseIterable, LenientStringEnum {
    case delays, cancellations, skippedStops, curtailment, suspension, extraTrains
    public static let fallback = DisruptionKind.delays
}

public enum AffectedTrainStatus: String, LenientStringEnum {
    case delayed, cancelled, curtailed, skippingStops, added
    public static let fallback = AffectedTrainStatus.delayed
}

/// Where a disruption was seen: the live feed, an Israel Railways announcement, or their timetable vs the schedule.
public enum DisruptionSource: String, LenientStringEnum {
    case realtime, announcement, timetable
    public static let fallback = DisruptionSource.realtime
}

/// The ways Israel Railways offers around a disruption.
public enum TransportMode: String, LenientStringEnum {
    case shuttle, bus, train, lightRail, other
    public static let fallback = TransportMode.other
}

/// A sentence in every language the app speaks.
public struct LocalizedText: Codable, Sendable, Hashable {
    public var he: String
    public var en: String
    public var ru: String
    public var ar: String

    public init(he: String, en: String, ru: String, ar: String) {
        self.he = he
        self.en = en
        self.ru = ru
        self.ar = ar
    }

    /// The language's text, or English, or whatever there is (`localizedText`).
    public func text(in language: AppLanguage) -> String {
        let own =
            switch language {
            case .hebrew: he
            case .english: en
            case .russian: ru
            case .arabic: ar
            }
        return [own, en, he, ru, ar].first { !$0.isEmpty } ?? ""
    }
}

/// One way around a disruption that Israel Railways offers.
public struct TravelAlternative: Codable, Sendable, Hashable {
    public var mode: TransportMode
    /// Whether Israel Railways says it costs nothing (shuttle buses usually do)
    public var free: Bool
    public var description: LocalizedText

    public init(mode: TransportMode, free: Bool, description: LocalizedText) {
        self.mode = mode
        self.free = free
        self.description = description
    }
}

/// Delay thresholds (minutes) the server applies; shown in the legend.
public enum DelayThresholds {
    public static let minorMinutes = 5
    public static let severeMinutes = 15
}

public struct AffectedTrain: Codable, Sendable, Hashable {
    public var trainNumber: Int
    public var status: AffectedTrainStatus
    public var originStationId: String
    public var destinationStationId: String
    /// Naive wall-clock ISO strings ("YYYY-MM-DDTHH:MM:SS"), like the timetable API
    public var departureTime: String
    public var arrivalTime: String
    public var delayMinutes: Int
    public var nextStationId: String?
    public var actualDestinationStationId: String?
    public var skippedStationIds: [String]?

    public init(
        trainNumber: Int, status: AffectedTrainStatus, originStationId: String, destinationStationId: String,
        departureTime: String, arrivalTime: String, delayMinutes: Int, nextStationId: String? = nil,
        actualDestinationStationId: String? = nil, skippedStationIds: [String]? = nil
    ) {
        self.trainNumber = trainNumber
        self.status = status
        self.originStationId = originStationId
        self.destinationStationId = destinationStationId
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.delayMinutes = delayMinutes
        self.nextStationId = nextStationId
        self.actualDestinationStationId = actualDestinationStationId
        self.skippedStationIds = skippedStationIds
    }
}

public struct DisruptionSection: Codable, Sendable, Hashable {
    public var fromStationId: String
    public var toStationId: String
    /// The stations concerned, in the line's order: every station of a stretch with no service, only the skipped
    /// ones (not necessarily adjacent) for `skippedStops`.
    public var stationIds: [String]

    public init(fromStationId: String, toStationId: String, stationIds: [String]) {
        self.fromStationId = fromStationId
        self.toStationId = toStationId
        self.stationIds = stationIds
    }
}

public struct DisruptionValidity: Codable, Sendable, Hashable {
    public var from: String
    /// nil when open-ended
    public var to: String?

    public init(from: String, to: String?) {
        self.from = from
        self.to = to
    }
}

public struct Disruption: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: DisruptionKind
    public var level: ServiceStatusLevel
    /// The stretch of the line the map flags; nil when it concerns the whole line or single trains
    public var section: DisruptionSection?
    /// Live trains it concerns; empty for an announcement no live train has confirmed yet
    public var trains: [AffectedTrain]
    /// Missing from older servers, which only had the live feed
    public var source: DisruptionSource?
    /// Why, as Israel Railways put it. Announcements only.
    public var reason: LocalizedText?
    /// Ways around it Israel Railways offers. Announcements only.
    public var alternatives: [TravelAlternative]?
    /// Israel Railways' page about it
    public var link: String?
    /// When the announced disruption is in force (naive wall-clock)
    public var validity: DisruptionValidity?

    public init(
        id: String, kind: DisruptionKind, level: ServiceStatusLevel, section: DisruptionSection?,
        trains: [AffectedTrain] = [], source: DisruptionSource? = nil, reason: LocalizedText? = nil,
        alternatives: [TravelAlternative]? = nil, link: String? = nil, validity: DisruptionValidity? = nil
    ) {
        self.id = id
        self.kind = kind
        self.level = level
        self.section = section
        self.trains = trains
        self.source = source
        self.reason = reason
        self.alternatives = alternatives
        self.link = link
        self.validity = validity
    }
}

public struct LineTrainCounts: Codable, Sendable, Hashable {
    public var active: Int
    public var delayed: Int
    public var cancelled: Int
    public var maxDelayMinutes: Int

    public init(active: Int, delayed: Int, cancelled: Int, maxDelayMinutes: Int) {
        self.active = active
        self.delayed = delayed
        self.cancelled = cancelled
        self.maxDelayMinutes = maxDelayMinutes
    }
}

/// The server's echo of its catalogue, used when the app's own doesn't know the line.
public struct LineCatalogueEcho: Codable, Sendable, Hashable {
    public struct Name: Codable, Sendable, Hashable {
        public var he: String
        public var en: String

        public init(he: String, en: String) {
            self.he = he
            self.en = en
        }
    }

    public var badge: String
    public var color: String
    public var name: Name
    public var stationIds: [String]

    public init(badge: String, color: String, name: Name, stationIds: [String]) {
        self.badge = badge
        self.color = color
        self.name = name
        self.stationIds = stationIds
    }
}

public struct LineStatus: Codable, Sendable, Hashable, Identifiable {
    public var lineId: String
    public var level: ServiceStatusLevel
    /// Worst first
    public var disruptions: [Disruption]
    public var trains: LineTrainCounts
    public var line: LineCatalogueEcho

    public var id: String { lineId }

    public init(
        lineId: String, level: ServiceStatusLevel, disruptions: [Disruption], trains: LineTrainCounts,
        line: LineCatalogueEcho
    ) {
        self.lineId = lineId
        self.level = level
        self.disruptions = disruptions
        self.trains = trains
        self.line = line
    }
}

public struct ServiceStatusSnapshot: Codable, Sendable, Hashable {
    public struct Realtime: Codable, Sendable, Hashable {
        public var available: Bool
        public var updatedAt: String?

        public init(available: Bool, updatedAt: String?) {
            self.available = available
            self.updatedAt = updatedAt
        }
    }

    public struct Announcements: Codable, Sendable, Hashable {
        public var updatedAt: String?

        public init(updatedAt: String?) { self.updatedAt = updatedAt }
    }

    public struct Timetable: Codable, Sendable, Hashable {
        public var checkedAt: String?
        public var available: Bool

        public init(checkedAt: String?, available: Bool) {
            self.checkedAt = checkedAt
            self.available = available
        }
    }

    public struct Network: Codable, Sendable, Hashable {
        public var level: ServiceStatusLevel
        /// Lines per level, by the level's raw value
        public var counts: [String: Int]

        public init(level: ServiceStatusLevel, counts: [String: Int]) {
            self.level = level
            self.counts = counts
        }
    }

    public var schemaVersion: Int
    public var generatedAt: String
    public var serviceDate: String
    public var realtime: Realtime
    /// Missing from older servers
    public var announcements: Announcements?
    /// Missing from older servers
    public var timetable: Timetable?
    public var network: Network
    public var lines: [LineStatus]

    public init(
        schemaVersion: Int = 1, generatedAt: String, serviceDate: String, realtime: Realtime,
        announcements: Announcements? = nil, timetable: Timetable? = nil, network: Network, lines: [LineStatus]
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.serviceDate = serviceDate
        self.realtime = realtime
        self.announcements = announcements
        self.timetable = timetable
        self.network = network
        self.lines = lines
    }
}

// MARK: Station info (`station-info.types.ts`)

/// Whose hours these are: the entrance's gates, the ticket office, or the customer-service desk.
public enum StationHoursKind: String, LenientStringEnum {
    case entrance, ticketOffice, customerService
    public static let fallback = StationHoursKind.entrance
}

public struct StationHours: Codable, Sendable, Hashable {
    public var kind: StationHoursKind
    /// Days of the week these hours apply to: 1 = Sunday … 7 = Saturday
    public var days: [Int]
    /// "HH:mm"; nil when closed all day or open around the clock. A closing time before the opening is past midnight.
    public var opens: String?
    public var closes: String?
    /// Open around the clock
    public var allDay: Bool
    /// Closed all day
    public var closed: Bool
    /// Something the page says beside the hours ("intermittently"), as it says it
    public var note: String?

    public init(
        kind: StationHoursKind, days: [Int], opens: String?, closes: String?, allDay: Bool = false,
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

public struct GeoPoint: Codable, Sendable, Hashable {
    public var lat: Double
    public var lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }
}

public struct StationEntrance: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var name: String
    public var address: String?
    public var location: GeoPoint?
    public var hours: [StationHours]
    /// Facilities at the entrance, named as the page names them ("Ticket machines", "Public toilets")
    public var services: [String]
    /// Elevators out of service, as the page puts it; nil when it says nothing
    public var inactiveElevators: String?

    public init(
        id: Int, name: String, address: String? = nil, location: GeoPoint? = nil, hours: [StationHours],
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

/// A notice about the station on its page ("the northern entrance opens…").
public struct StationNotice: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// "dd.MM.yyyy" as the page gives it
    public var date: String?
    public var header: String
    public var content: String
    public var link: String?
    /// The page's category ("Special", "Permanent"…)
    public var type: String

    public init(id: String, date: String?, header: String, content: String, link: String?, type: String) {
        self.id = id
        self.date = date
        self.header = header
        self.content = content
        self.link = link
        self.type = type
    }
}

public struct StationInfo: Codable, Sendable, Hashable {
    public struct Closure: Codable, Sendable, Hashable {
        /// An ISO date, or nil
        public var until: String?
        public var text: String?

        public init(until: String?, text: String?) {
            self.until = until
            self.text = text
        }
    }

    public struct Parking: Codable, Sendable, Hashable {
        public var car: String?
        public var carCost: String?
        public var bike: String?
        public var bikeCost: String?

        public init(car: String? = nil, carCost: String? = nil, bike: String? = nil, bikeCost: String? = nil) {
            self.car = car
            self.carCost = carCost
            self.bike = bike
            self.bikeCost = bikeCost
        }
    }

    public var schemaVersion: Int
    public var stationId: String
    public var locale: String
    public var name: String
    /// When the whole station is closed
    public var closed: Closure?
    public var notices: [StationNotice]
    public var parking: Parking
    public var entrances: [StationEntrance]
    /// The station's page on the Israel Railways site
    public var link: String
    /// When this was read from Israel Railways
    public var fetchedAt: String

    public init(
        schemaVersion: Int = 1, stationId: String, locale: String, name: String, closed: Closure? = nil,
        notices: [StationNotice] = [], parking: Parking = Parking(), entrances: [StationEntrance], link: String,
        fetchedAt: String
    ) {
        self.schemaVersion = schemaVersion
        self.stationId = stationId
        self.locale = locale
        self.name = name
        self.closed = closed
        self.notices = notices
        self.parking = parking
        self.entrances = entrances
        self.link = link
        self.fetchedAt = fetchedAt
    }
}

// MARK: Station departures (`station-departures.types.ts`)

public struct StationDeparture: Codable, Sendable, Hashable {
    public var trainNumber: Int
    /// The scheduled time the rider can board, naive wall-clock ("2026-09-13T15:42:00")
    public var time: String
    /// Minutes late per the live feed; 0 when on time or unknown
    public var delayMinutes: Int
    /// Live platform when reported, else the scheduled one; 0 when unknown
    public var platform: Int
    /// Where the train ends; the live destination when it was curtailed
    public var destinationStationId: String
    public var cancelled: Bool
    /// The live feed has seen this train
    public var live: Bool

    public init(
        trainNumber: Int, time: String, delayMinutes: Int = 0, platform: Int = 0, destinationStationId: String,
        cancelled: Bool = false, live: Bool = false
    ) {
        self.trainNumber = trainNumber
        self.time = time
        self.delayMinutes = delayMinutes
        self.platform = platform
        self.destinationStationId = destinationStationId
        self.cancelled = cancelled
        self.live = live
    }
}

public struct StationDepartureDirection: Codable, Sendable, Hashable {
    /// The line's terminus the trains head for
    public var towardsStationId: String
    /// Soonest first
    public var trains: [StationDeparture]

    public init(towardsStationId: String, trains: [StationDeparture]) {
        self.towardsStationId = towardsStationId
        self.trains = trains
    }
}

public struct StationLineDepartures: Codable, Sendable, Hashable {
    public var lineId: String
    public var directions: [StationDepartureDirection]

    public init(lineId: String, directions: [StationDepartureDirection]) {
        self.lineId = lineId
        self.directions = directions
    }
}

public struct StationDepartures: Codable, Sendable, Hashable {
    public struct Realtime: Codable, Sendable, Hashable {
        public var available: Bool

        public init(available: Bool) { self.available = available }
    }

    public var schemaVersion: Int
    public var stationId: String
    /// Real UTC time
    public var generatedAt: String
    public var realtime: Realtime
    /// Lines with a train calling within the window, in catalogue order
    public var lines: [StationLineDepartures]

    public init(
        schemaVersion: Int = 1, stationId: String, generatedAt: String, realtime: Realtime,
        lines: [StationLineDepartures]
    ) {
        self.schemaVersion = schemaVersion
        self.stationId = stationId
        self.generatedAt = generatedAt
        self.realtime = realtime
        self.lines = lines
    }
}
