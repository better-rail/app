import Foundation

/// How a line is running, from healthiest to most disrupted (`apps/api/src/types/service-status.ts`). A level this
/// build doesn't know reads as `unknown`.
public enum ServiceStatusLevel: String, Sendable, Hashable, CaseIterable, Decodable {
    case goodService, minorDelays, severeDelays, partSuspended, suspended, noService, unknown

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    /// Running, but not as scheduled
    public var isDisrupted: Bool {
        switch self {
        case .minorDelays, .severeDelays, .partSuspended, .suspended: true
        case .goodService, .noService, .unknown: false
        }
    }

    /// Positive when this is worse than `other`
    public func severity(over other: ServiceStatusLevel) -> Int {
        (Self.allCases.firstIndex(of: self) ?? 0) - (Self.allCases.firstIndex(of: other) ?? 0)
    }

    /// The delay (minutes) the server counts as minor, and as severe; shown in the legend (`MINOR_DELAY_MINUTES`,
    /// `SEVERE_DELAY_MINUTES`)
    public static let minorDelayMinutes = 7
    public static let severeDelayMinutes = 15

    /// The worst of `levels`; nil when there are none
    public static func worst(_ levels: some Sequence<ServiceStatusLevel>) -> ServiceStatusLevel? {
        levels.max { $0.severity(over: $1) < 0 }
    }
}

public enum DisruptionKind: String, Sendable, Hashable, Decodable {
    case delays, cancellations, skippedStops, curtailment, suspension, extraTrains, other

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }

    /// No trains run on the disruption's stretch
    public var stopsService: Bool { self == .suspension || self == .curtailment }
}

/// A sentence in every language the app speaks
public struct StatusText: Sendable, Hashable, Decodable {
    public var he: String
    public var en: String
    public var ru: String
    public var ar: String

    /// Hebrew when the language's own text is empty
    public func text(in language: AppLanguage) -> String {
        let own =
            switch language {
            case .hebrew: he
            case .english: en
            case .russian: ru
            case .arabic: ar
            }
        return own.isEmpty ? he : own
    }

    /// The rider's language, or English, or whatever there is (`localizedText` in `service-status-text.ts`)
    public func localized(in language: AppLanguage) -> String {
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

/// The ways Israel Railways offers around a disruption. One this build doesn't know reads as `other`.
public enum TransportMode: String, Sendable, Hashable, Decodable {
    case shuttle, bus, train, lightRail, other

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

/// One way around a disruption that Israel Railways offers
public struct TravelAlternative: Sendable, Hashable, Decodable {
    public var mode: TransportMode
    /// Whether Israel Railways says it costs nothing (shuttle buses usually do)
    public var free: Bool
    public var description: StatusText
}

/// What happened to a live train. A status this build doesn't know reads as `other`.
public enum AffectedTrainStatus: String, Sendable, Hashable, Decodable {
    case delayed, cancelled, curtailed, skippingStops, added, other

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

/// Where a disruption was seen: the live feed, an Israel Railways announcement, or their timetable against the
/// schedule. A source this build doesn't know reads as `other`.
public enum DisruptionSource: String, Sendable, Hashable, Decodable {
    case realtime, announcement, timetable, other

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

public struct AffectedTrain: Sendable, Hashable, Decodable {
    /// A stretch by its two ends
    public struct Stretch: Sendable, Hashable, Decodable {
        public var fromStationId: String
        public var toStationId: String
    }

    /// The train run in place of the cancelled part of another
    public struct Replacement: Sendable, Hashable, Decodable {
        public var trainNumber: Int
        public var originStationId: String
        public var destinationStationId: String
        public var departureTime: String
    }

    public var trainNumber: Int
    public var status: AffectedTrainStatus
    public var originStationId: String
    public var destinationStationId: String
    /// Israel's wall clock ("2026-09-10T08:30:00"), like the timetable API
    public var departureTime: String
    public var arrivalTime: String
    public var delayMinutes: Int
    public var nextStationId: String?
    /// Where a curtailed train ends instead
    public var actualDestinationStationId: String?
    /// Where and when a partly cancelled train that starts late sets out instead
    public var actualOriginStationId: String?
    public var actualDepartureTime: String?
    /// The stations it passes; for a partly cancelled train, the ones left without it and without its replacement
    public var skippedStationIds: [String]?
    /// Partly cancelled trains only: the stretch neither it nor its replacement runs, when there is one such stretch
    public var notRunning: Stretch?
    /// Partly cancelled trains only
    public var replacement: Replacement?
}

/// The stretch of a line a disruption concerns
public struct DisruptionSection: Sendable, Hashable, Decodable {
    public var fromStationId: String
    public var toStationId: String
    /// Every station of a stretch with no service; only the skipped ones for skipped stops
    public var stationIds: [String]
}

public struct Disruption: Sendable, Hashable, Decodable, Identifiable {
    /// When an announced disruption is in force, on Israel's wall clock
    public struct Validity: Sendable, Hashable, Decodable {
        /// nil on a change in force when Israel Railways doesn't say since when
        public var from: String?
        /// nil when open-ended
        public var to: String?
        /// Israel Railways gave the hour itself, and not only a day or a part of it. Missing from older servers.
        public var fromTimeGiven: Bool?
        public var toTimeGiven: Bool?
    }

    public var id: String
    public var kind: DisruptionKind
    public var level: ServiceStatusLevel
    /// nil when it concerns the whole line or single trains
    public var section: DisruptionSection?
    /// Live trains it concerns; empty for an announcement no live train has confirmed yet
    public var trains: [AffectedTrain]
    /// On skipped stops: the trains are cancelled on part of their route, and the section is the stations left
    /// without them
    public var partlyCancelled: Bool?
    /// Missing from older servers, which only had the live feed
    public var source: DisruptionSource?
    /// Why, as Israel Railways put it. Announcements only.
    public var reason: StatusText?
    /// Announcements only
    public var alternatives: [TravelAlternative]?
    /// Israel Railways' page about it
    public var link: String?
    public var validity: Validity?

    public var isPartlyCancelled: Bool { partlyCancelled == true }

    /// About single live trains rather than a stretch of the line: the delays, and a lone cancellation, whole or in
    /// part. Those can be anywhere on the line, so a station goes by its own next trains instead (`isAboutTrains` in `station-status.ts`).
    public var isAboutTrains: Bool { isPartlyCancelled || (section == nil && source != .announcement) }
}

public struct LineStatus: Sendable, Hashable, Decodable, Identifiable {
    public struct Trains: Sendable, Hashable, Decodable {
        public var active: Int
        public var delayed: Int
        public var cancelled: Int
        public var maxDelayMinutes: Int
    }

    /// The server's own catalogue entry, for a line this build's catalogue (`RailLines`) doesn't know. It also carries
    /// the line's badge, which is internal and isn't read.
    public struct CatalogueEcho: Sendable, Hashable, Decodable {
        public struct Name: Sendable, Hashable, Decodable {
            public var he: String
            public var en: String
        }

        /// "#RRGGBB"
        public var color: String
        public var name: Name
        public var stationIds: [String]
    }

    public var lineId: String
    public var level: ServiceStatusLevel
    /// Worst first
    public var disruptions: [Disruption]
    public var trains: Trains
    public var line: CatalogueEcho?

    public var id: String { lineId }

    /// What a list row says is wrong with the line, worst first. Extra trains aren't a problem, and delays give way to
    /// cancelled trains: the line's own page has both.
    public var headlineDisruptions: [Disruption] {
        let problems = disruptions.filter { $0.level != .goodService }
        guard problems.contains(where: { $0.kind == .cancellations }) else { return problems }
        return problems.filter { $0.kind != .delays }
    }
}

/// A change Israel Railways announced, in force or still to come: works, a fault, more trains, a new entrance. What of
/// it a line can show is also in the line's disruptions while it lasts.
public struct ServiceUpdate: Sendable, Hashable, Decodable, Identifiable {
    /// A status this build doesn't know reads as `current`
    public enum Status: String, Sendable, Hashable, Decodable {
        case current, upcoming

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .current
        }
    }

    /// A stretch of a line with no trains, its ends included: they are where trains turn back
    public struct Closure: Sendable, Hashable, Decodable {
        public var lineId: String
        public var section: DisruptionSection
    }

    public var id: String
    public var status: Status
    /// In force, bad for service, and on no line: shown above the lines too
    public var prominent: Bool
    public var title: StatusText
    /// Why, in a few words, when Israel Railways says
    public var reason: StatusText?
    public var summary: StatusText
    /// The specifics, a point each
    public var details: [StatusText]
    /// The lines whose trains change
    public var lineIds: [String]
    /// The stretches of them with no trains meanwhile
    public var closures: [Closure]
    /// The stations closed meanwhile, whether or not trains run through them
    public var closedStationIds: [String]
    /// The stations it is for, whose cards show it; missing from an older server
    public var stationIds: [String]?
    /// The announcements it was read from, by their ids among a station's notices; missing from an older server
    public var noticeIds: [String]?
    /// The period it is in, or its next one
    public var validity: Disruption.Validity
    /// Israel Railways' page about it
    public var link: String?
}

/// The network's health per line (`GET /service-status`)
public struct ServiceStatusSnapshot: Sendable, Hashable, Decodable {
    public struct Realtime: Sendable, Hashable, Decodable {
        public var available: Bool
        public var updatedAt: String?
    }

    public struct Announcements: Sendable, Hashable, Decodable {
        public var updatedAt: String?
    }

    public struct Timetable: Sendable, Hashable, Decodable {
        public var checkedAt: String?
        public var available: Bool
    }

    public struct Network: Sendable, Hashable, Decodable {
        public var level: ServiceStatusLevel
        /// How many lines are at each level, by the level's name
        public var counts: [String: Int]

        public func count(of level: ServiceStatusLevel) -> Int { counts[level.rawValue] ?? 0 }
    }

    public var schemaVersion: Int
    /// Real UTC time
    public var generatedAt: String
    /// The service day ("2026-09-13")
    public var serviceDate: String?
    /// The live feed's state
    public var realtime: Realtime?
    /// When Israel Railways' announcements were last read in; missing from older servers
    public var announcements: Announcements?
    /// When Israel Railways' timetable was last compared with the schedule; missing from older servers
    public var timetable: Timetable?
    public var network: Network?
    public var lines: [LineStatus]
    /// Every announced change, what is in force first, then by date; missing from older servers
    public var updates: [ServiceUpdate]?

    /// The lines that aren't running as scheduled, worst first
    public var disruptedLines: [LineStatus] {
        lines.filter(\.level.isDisrupted).sorted { $0.level.severity(over: $1.level) > 0 }
    }

    /// How the network is running, for its headline
    public var headlineLevel: ServiceStatusLevel { lines.overallLevel }

    public func line(_ id: String) -> LineStatus? { lines.first { $0.lineId == id } }
}

extension Sequence where Element == LineStatus {
    /// How these lines are running, taken together: the worst disruption; `noService` when nothing runs on any of them
    /// (Shabbat, a holiday, the small hours); `unknown` when a running line's state isn't known; else `goodService`
    public var overallLevel: ServiceStatusLevel {
        let running = map(\.level).filter { $0 != .noService }
        guard !running.isEmpty else { return .noService }
        if let worst = ServiceStatusLevel.worst(running.filter(\.isDisrupted)) { return worst }
        return running.contains(.unknown) ? .unknown : .goodService
    }
}

/// The next trains calling at a station, per line and direction (`GET /stations/:id/departures`)
public struct StationDepartures: Sendable, Hashable, Decodable {
    public struct Train: Sendable, Hashable, Decodable, Identifiable {
        public var trainNumber: Int
        /// The scheduled time to board, as Israel's wall clock ("2026-09-13T15:42:00")
        public var time: String
        public var delayMinutes: Int
        /// 0 when unknown
        public var platform: Int
        public var destinationStationId: String
        public var cancelled: Bool
        /// The live feed has seen this train
        public var live: Bool

        public var id: Int { trainNumber }

        /// "15:42"
        public var clock: String {
            guard let separator = time.firstIndex(of: "T") else { return time }
            return String(time[time.index(after: separator)...].prefix(5))
        }
    }

    public struct Direction: Sendable, Hashable, Decodable, Identifiable {
        /// The line's terminus the trains head for
        public var towardsStationId: String
        /// Soonest first
        public var trains: [Train]

        public var id: String { towardsStationId }
    }

    public struct Line: Sendable, Hashable, Decodable, Identifiable {
        public var lineId: String
        public var directions: [Direction]

        public var id: String { lineId }
    }

    public struct Realtime: Sendable, Hashable, Decodable {
        public var available: Bool
    }

    public var schemaVersion: Int
    public var stationId: String
    /// Real UTC time
    public var generatedAt: String?
    public var realtime: Realtime
    /// Lines with a train calling within the window, in catalogue order
    public var lines: [Line]
}

/// What a fetch has to show: nothing yet, nothing to be had, or the value. RN's queries tell the three apart as
/// `undefined`, `null` and the data, and a station's status reads them differently.
public enum Fetched<Value: Sendable & Hashable>: Sendable, Hashable {
    case loading
    /// The server has none to give (it answered 404 or 503), or the fetch failed for good
    case unavailable
    case loaded(Value)

    /// A query's data: nil while it loads, and nil inside once the server said it has none
    public init(_ data: Value??) {
        switch data {
        case nil: self = .loading
        case .some(nil): self = .unavailable
        case .some(.some(let value)): self = .loaded(value)
        }
    }

    public var value: Value? {
        if case .loaded(let value) = self { value } else { nil }
    }

    public var isLoading: Bool { self == .loading }
}

/// The server's status routes (`service-status-api.ts`, `station-info-api.ts`)
public struct ServiceStatusAPI: Sendable {
    public var client: APIClient

    public init(client: APIClient) {
        self.client = client
        // RN's axios timeout for the status
        self.client.timeout = 20
    }

    public func getServiceStatus() async throws(APIError) -> ServiceStatusSnapshot {
        let request = try client.makeRequest(method: "GET", path: "service-status")
        let snapshot = try await client.send(request, as: ServiceStatusSnapshot.self)
        guard snapshot.schemaVersion == 1 else { throw .decoding("Unexpected service status payload") }
        return snapshot
    }

    public func getDepartures(stationId: String) async throws(APIError) -> StationDepartures {
        let request = try client.makeRequest(method: "GET", path: "stations/\(stationId)/departures")
        let departures = try await client.send(request, as: StationDepartures.self)
        guard departures.schemaVersion == 1 else { throw .decoding("Unexpected departures payload") }
        return departures
    }

    /// `getDepartures` as RN's `StationInfoApi` has it: nil when the server has no timetable to answer from (404, 503)
    public func getNextTrains(stationId: String) async throws(APIError) -> StationDepartures? {
        do throws(APIError) {
            return try await getDepartures(stationId: stationId)
        } catch where error.isNothingToShow {
            return nil
        }
    }

    /// The station's page from Israel Railways in `language` (`GET /stations/:id/info`): its entrances and their
    /// hours, facilities, notices and parking. nil when there is none to show: the server has no source for it, or
    /// doesn't know the station (404, 503).
    public func getStationInfo(stationId: String, language: AppLanguage) async throws(APIError) -> StationInfo? {
        let request = try client.makeRequest(
            method: "GET", path: "stations/\(stationId)/info",
            query: [URLQueryItem(name: "locale", value: language.rawValue)])
        do throws(APIError) {
            let info = try await client.send(request, as: StationInfo.self)
            guard info.schemaVersion == 1 else { throw .decoding("Unexpected station info payload") }
            return info
        } catch where error.isNothingToShow {
            return nil
        }
    }
}

extension APIError {
    /// 404 or 503: the station routes answer so when they have nothing to show
    fileprivate var isNothingToShow: Bool {
        if case .httpStatus(let status, _) = self { status == 404 || status == 503 } else { false }
    }
}
