import Foundation

/// A line calling at a station, with how it is doing
public struct StationLineStatus: Sendable, Hashable, Identifiable {
    public var line: RailLine
    /// What the server said about the line; nil when the snapshot has no entry for it
    public var status: LineStatus?
    public var level: ServiceStatusLevel

    public var id: String { line.id }
}

/// The station's headline the way its card colours it: green when all is well, orange for delays, red for
/// cancellations and suspended stretches, a colour of its own for works Israel Railways announced, and grey when the
/// station is closed, nothing runs, or nothing is known (`StationStatusKind` in `station-status.ts`).
public enum StationStatusKind: String, Sendable, Hashable, CaseIterable {
    case good, delays, cancellations, planned, noService, closed, unknown
}

/// A station's status from the network's: which lines call there on the day's timetable, how each is doing, the
/// disruptions that name the station, and how its own next trains are running (`station-status.ts`).
public struct StationStatus: Sendable, Hashable {
    /// The station's headline level; nil while it waits on the station's next trains to say
    public var level: ServiceStatusLevel?
    /// The lines calling at the station on the day's timetable, in catalogue order
    public var lines: [StationLineStatus]
    /// The lines the card lists: the ones with trains now or soon, or whose state isn't known
    public var runningLines: [StationLineStatus] { lines.filter { $0.level != .noService } }
    /// The disruptions that name the station, worst first
    public var disruptions: [Disruption]
    /// A cancelled train is behind the headline. A lone one is filed under severe delays, so the level can't say it.
    public var hasCancelledTrains: Bool

    /// How far ahead the station's own trains count towards its headline
    static let nextTrainsHorizon: TimeInterval = 60 * 60
    /// Late trains it takes, among those, before the station has delays; one train badly late is enough alone
    static let lateTrainsForDelays = 2

    /// `stationStatus`
    /// - Parameters:
    ///   - snapshot: nil while there is none: nothing is known then
    ///   - departures: the station's next trains: `.loading` while they are fetched, `.unavailable` when they can't be
    ///     had
    public init(
        snapshot: ServiceStatusSnapshot?, stationId: String, dayType: DayType, departures: Fetched<StationDepartures>,
        now: Date
    ) {
        lines = RailLines.calling(at: stationId, on: dayType).map { line in
            let status = snapshot?.line(line.id)
            // A line the snapshot leaves out has no trains right now; with no snapshot at all, nothing is known
            let level: ServiceStatusLevel = snapshot == nil ? .unknown : status?.level ?? .noService
            return StationLineStatus(line: line, status: status, level: level)
        }
        disruptions = snapshot?.disruptions(naming: stationId) ?? []
        level = Self.headline(lines: lines, disruptions: disruptions, departures: departures, now: now)
        hasCancelledTrains = Self.hasCancelledTrains(
            lines: lines, disruptions: disruptions, departures: departures, now: now)
    }

    /// The station's headline: what names it, with how its own next trains run; else the worst of what its lines
    /// have elsewhere; else how its lines are. Delays and single cancellations on a line count only through the
    /// station's own trains; while those aren't in yet it waits (nil), and when they can't be had it falls back to
    /// the lines'.
    private static func headline(
        lines: [StationLineStatus], disruptions: [Disruption], departures: Fetched<StationDepartures>, now: Date
    ) -> ServiceStatusLevel? {
        let lineDisruptions = lines.flatMap { $0.status?.disruptions ?? [] }
        let aboutTrains = lineDisruptions.filter { $0.isAboutTrains && $0.level.isDisrupted }
        // The board only says how the trains run while the live feed is in
        let board = departures.value.flatMap { $0.realtime.available ? $0 : nil }

        let here = disruptions.filter { !$0.isAboutTrains }.map(\.level) + [board?.nextTrainsLevel(now: now)].compactMap(\.self)
        if let worst = ServiceStatusLevel.worst(here.filter(\.isDisrupted)) { return worst }
        if departures.isLoading, !aboutTrains.isEmpty { return nil }

        let elsewhere =
            board != nil ? lineDisruptions.filter { !$0.isAboutTrains }.map(\.level) : lines.map(\.level)
        if let worst = ServiceStatusLevel.worst(elsewhere.filter(\.isDisrupted)) { return worst }
        if lines.contains(where: { $0.level == .goodService || (board != nil && $0.level.isDisrupted) }) {
            return .goodService
        }
        if !lines.isEmpty, lines.allSatisfy({ $0.level == .noService }) { return .noService }
        return .unknown
    }

    /// Whether one of the station's own next trains is cancelled; without its board, whether the lines' level it falls
    /// back to counts a lone cancellation
    private static func hasCancelledTrains(
        lines: [StationLineStatus], disruptions: [Disruption], departures: Fetched<StationDepartures>, now: Date
    ) -> Bool {
        if let board = departures.value, board.realtime.available {
            return board.nextTrains(now: now).contains(where: \.cancelled)
        }
        guard !disruptions.contains(where: { !$0.isAboutTrains && $0.level.isDisrupted }) else { return false }
        return lines.contains { line in
            line.status?.disruptions.contains {
                ($0.kind == .cancellations || $0.isPartlyCancelled) && $0.level == .severeDelays
            } ?? false
        }
    }

    /// How the card colours the headline; nil while the headline waits on the station's next trains
    /// (`stationStatusKind`).
    /// - Parameter stationClosed: the station's page says the whole station is closed (`StationInfo.closed`)
    public func kind(stationClosed: Bool = false) -> StationStatusKind? {
        if stationClosed { return .closed }
        guard let level else { return nil }
        // Works Israel Railways announced are planned, whatever their level, once they are the worst of what names
        // the station
        if disruptions.first(where: \.level.isDisrupted)?.source == .announcement { return .planned }
        return switch level {
        case .goodService: .good
        case .severeDelays where hasCancelledTrains: .cancellations
        case .minorDelays, .severeDelays: .delays
        case .partSuspended, .suspended: .cancellations
        case .noService: .noService
        case .unknown: .unknown
        }
    }
}

extension StationDepartures {
    /// Every train on the board, across lines and directions
    public var trains: [Train] { lines.flatMap { $0.directions.flatMap(\.trains) } }

    /// The trains near enough to count towards the station's headline
    func nextTrains(now: Date) -> [Train] {
        let horizon = now.addingTimeInterval(StationStatus.nextTrainsHorizon)
        return trains.filter { train in train.date.map { $0 <= horizon } ?? false }
    }

    /// How the trains about to call at the station are running, the way the board on its card shows them: a
    /// cancelled train, or one badly late, is severe; two or more cancelled leave the station part suspended; a few
    /// late trains are delays. A single train a few minutes late isn't the station's news, so that's nil
    /// (`nextTrainsLevel`).
    public func nextTrainsLevel(now: Date) -> ServiceStatusLevel? {
        let soon = nextTrains(now: now)
        let cancelled = soon.filter(\.cancelled)
        let late = soon.filter { !$0.cancelled && $0.delayMinutes >= ServiceStatusLevel.minorDelayMinutes }
        if cancelled.count >= 2 { return .partSuspended }
        if cancelled.count == 1 || late.contains(where: { $0.delayMinutes >= ServiceStatusLevel.severeDelayMinutes }) {
            return .severeDelays
        }
        if late.count >= StationStatus.lateTrainsForDelays { return .minorDelays }
        return nil
    }
}

extension StationDepartures.Train {
    /// The scheduled time to board as an instant; nil when `time` isn't a wall-clock time
    public var date: Date? { IsraelTime.date(fromAPI: time) }

    /// When the train is expected, its delay counted in
    public var expectedDate: Date? { date?.addingTimeInterval(TimeInterval(delayMinutes) * 60) }
}

extension ServiceStatusSnapshot {
    /// The lines the status list shows: the ones with trains now or soon, or whose state isn't known, then the ones
    /// without service. None when nothing runs at all (the small hours, the weekend), which the list says in a line.
    public var listedLines: [LineStatus] {
        let running = lines.filter { $0.level != .noService }
        return running.isEmpty ? [] : running + lines.filter { $0.level == .noService }
    }

    /// The disruptions of every line that name the station, once each, worst first (`stationDisruptions`)
    public func disruptions(naming stationId: String) -> [Disruption] {
        var seen = Set<String>()
        var found: [Disruption] = []
        for line in lines {
            for disruption in line.disruptions {
                guard let section = disruption.section, section.stationIds.contains(stationId) else { continue }
                let key = "\(disruption.id):\(section.fromStationId)-\(section.toStationId)"
                if seen.insert(key).inserted { found.append(disruption) }
            }
        }
        return found.worstFirst(\.level)
    }
}

extension Array {
    /// Sorted by level, worst first, keeping the order of equals as JS's sort does
    func worstFirst(_ level: (Element) -> ServiceStatusLevel) -> [Element] {
        enumerated().sorted { a, b in
            let difference = level(a.element).severity(over: level(b.element))
            return difference == 0 ? a.offset < b.offset : difference > 0
        }.map(\.element)
    }
}
