import Foundation

/// A line calling at a station, with what the server said about it (`StationLineStatus`).
public struct StationLineStatus: Sendable, Hashable {
    public var line: RailLine
    /// nil when the snapshot has no entry for the line
    public var status: LineStatus?
    public var level: ServiceStatusLevel

    public init(line: RailLine, status: LineStatus?, level: ServiceStatusLevel) {
        self.line = line
        self.status = status
        self.level = level
    }
}

/// A station's status from the network's (`station-status.ts`): which lines call there on the day's timetable, how
/// each is doing, the disruptions that name the station, and how its own next trains are running.
public struct StationStatus: Sendable, Hashable {
    /// The station's headline level; nil while it waits on the station's next trains to say
    public var level: ServiceStatusLevel?
    /// The lines calling at the station on the day's timetable, in catalogue order
    public var lines: [StationLineStatus]
    /// The disruptions that name the station, worst first
    public var disruptions: [Disruption]

    public init(level: ServiceStatusLevel?, lines: [StationLineStatus], disruptions: [Disruption]) {
        self.level = level
        self.lines = lines
        self.disruptions = disruptions
    }
}

/// The station's headline the way its card colours it (`StationStatusKind`).
public enum StationStatusKind: String, Sendable, Hashable, CaseIterable {
    case good, delays, cancellations, planned, noService, closed, unknown
}

extension RailLines {
    /// The lines that call at the station on the day's timetable, not those that only run through it
    /// (`linesCallingAt`).
    public func linesCalling(at stationId: String, on dayType: DayType) -> [RailLine] {
        let pattern = pattern(dayType)
        let skipped = Set(pattern.skipped.filter { $0.stationId == stationId }.map(\.lineId))
        return lines.filter {
            pattern.lines.contains($0.id) && $0.stationIds.contains(stationId) && !skipped.contains($0.id)
        }
    }

    /// The day's timetable the line runs on: today's if it does, else the first it runs on (`dayTypeForLine`).
    public func dayType(forLine lineId: String, now: Date = .now) -> DayType {
        let today = DayType.current(now: now)
        let runsOn = { (type: DayType) in pattern(type).lines.contains(lineId) }
        if runsOn(today) { return today }
        return DayType.allCases.first(where: runsOn) ?? today
    }

    /// The day's timetable a line calls at the station on: today's if one does, else the first one does
    /// (`dayTypeForStation`).
    public func dayType(forStation stationId: String, now: Date = .now) -> DayType {
        let today = DayType.current(now: now)
        if !linesCalling(at: stationId, on: today).isEmpty { return today }
        return DayType.allCases.first { !linesCalling(at: stationId, on: $0).isEmpty } ?? today
    }
}

public enum StationStatusLogic {
    /// How far ahead the station's own trains count towards its headline
    static let nextTrainsHorizon: TimeInterval = 60 * 60
    /// Late trains it takes, among those, before the station has delays; one train badly late is enough alone
    static let lateTrainsForDelays = 2

    static func worst(_ levels: [ServiceStatusLevel]) -> ServiceStatusLevel? {
        levels.reduce(nil) { worst, level in
            guard let worst else { return level }
            return level.compare(worst) > 0 ? level : worst
        }
    }

    /// Whether a disruption is about single live trains rather than a stretch of the line: the delays, and a lone
    /// cancellation. Those can be anywhere on the line, so a station only goes by its own next trains.
    static func isAboutTrains(_ disruption: Disruption) -> Bool {
        disruption.section == nil && disruption.source != .announcement
    }

    /// How the trains about to call at the station are running, as the board on its card shows them: a cancelled
    /// train, or one badly late, is severe; two or more cancelled leave the station part suspended; a few late trains
    /// are delays (`nextTrainsLevel`).
    public static func nextTrainsLevel(_ departures: StationDepartures, now: Date) -> ServiceStatusLevel? {
        let horizon = now.addingTimeInterval(nextTrainsHorizon)
        let soon = departures.lines.flatMap { $0.directions.flatMap(\.trains) }.filter { train in
            // An unreadable time can't be placed after the horizon, as `new Date("…")` NaN compares false in RN
            guard let time = IsraelTime.date(fromAPI: train.time) else { return false }
            return time <= horizon
        }
        let cancelled = soon.filter(\.cancelled)
        let late = soon.filter { !$0.cancelled && $0.delayMinutes >= DelayThresholds.minorMinutes }
        if cancelled.count >= 2 { return .partSuspended }
        if cancelled.count == 1 || late.contains(where: { $0.delayMinutes >= DelayThresholds.severeMinutes }) {
            return .severeDelays
        }
        if late.count >= lateTrainsForDelays { return .minorDelays }
        return nil
    }

    /// The station's headline: what names it, with how its own next trains run; else the worst of what its lines have
    /// elsewhere; else how its lines are. Delays and single cancellations on a line count only through the station's
    /// own trains; while those aren't in it waits (nil), and when they can't be had it falls back to the lines'.
    /// - Parameter departures: `.loading` while they load, `.loaded(nil)` when they can't be had
    static func headline(
        lines: [StationLineStatus], disruptions: [Disruption], departures: Loadable<StationDepartures?>, now: Date
    ) -> ServiceStatusLevel? {
        let lineDisruptions = lines.flatMap { $0.status?.disruptions ?? [] }
        let aboutTrains = lineDisruptions.filter { isAboutTrains($0) && $0.level.isDisrupted }
        let known: StationDepartures? =
            if case .loaded(let departures?) = departures, departures.realtime.available { departures } else { nil }
        let trainsKnown = known != nil

        let ownTrains = known.flatMap { nextTrainsLevel($0, now: now) }
        let here = worst((disruptions.map(\.level) + (ownTrains.map { [$0] } ?? [])).filter(\.isDisrupted))
        if let here { return here }
        if case .loading = departures, !aboutTrains.isEmpty { return nil }

        let elsewhereLevels =
            trainsKnown ? lineDisruptions.filter { !isAboutTrains($0) }.map(\.level) : lines.map(\.level)
        if let elsewhere = worst(elsewhereLevels.filter(\.isDisrupted)) { return elsewhere }
        if lines.contains(where: { $0.level == .goodService || (trainsKnown && $0.level.isDisrupted) }) {
            return .goodService
        }
        if !lines.isEmpty, lines.allSatisfy({ $0.level == .noService }) { return .noService }
        return .unknown
    }

    /// The disruptions of every line in the snapshot that name the station, once each, worst first
    /// (`stationDisruptions`).
    public static func stationDisruptions(_ snapshot: ServiceStatusSnapshot?, stationId: String) -> [Disruption] {
        guard let snapshot else { return [] }
        var seen = Set<String>()
        var found: [Disruption] = []
        for line in snapshot.lines {
            for disruption in line.disruptions {
                guard let section = disruption.section, section.stationIds.contains(stationId) else { continue }
                let key = "\(disruption.id):\(section.fromStationId)-\(section.toStationId)"
                guard seen.insert(key).inserted else { continue }
                found.append(disruption)
            }
        }
        // Stable, as Array.prototype.sort
        return found.enumerated().sorted { a, b in
            let order = b.element.level.compare(a.element.level)
            return order != 0 ? order < 0 : a.offset < b.offset
        }.map(\.element)
    }

    /// - Parameters:
    ///   - departures: the station's next trains: `.loading` while loading, `.loaded(nil)` when they can't be had
    ///   - now: a real instant; the departures' naive times are read on Israel's clock
    public static func stationStatus(
        _ snapshot: ServiceStatusSnapshot?, stationId: String, dayType: DayType,
        departures: Loadable<StationDepartures?>, now: Date, lines catalogue: RailLines = .bundled
    ) -> StationStatus {
        let lines = catalogue.linesCalling(at: stationId, on: dayType).map { line in
            let status = snapshot?.lines.first { $0.lineId == line.id }
            // A line the snapshot leaves out has no trains right now; with no snapshot at all, nothing is known
            let level: ServiceStatusLevel = snapshot != nil ? (status?.level ?? .noService) : .unknown
            return StationLineStatus(line: line, status: status, level: level)
        }
        let disruptions = stationDisruptions(snapshot, stationId: stationId)
        return StationStatus(
            level: headline(lines: lines, disruptions: disruptions, departures: departures, now: now), lines: lines,
            disruptions: disruptions)
    }

    /// Green when all is well, orange for delays, red for cancellations and suspended stretches, a colour of its own
    /// for works Israel Railways announced, and grey when closed, nothing runs, or nothing is known
    /// (`stationStatusKind`). nil while the headline waits on the station's next trains.
    public static func kind(_ status: StationStatus, stationClosed: Bool = false) -> StationStatusKind? {
        if stationClosed { return .closed }
        guard let level = status.level else { return nil }
        // Announced works are planned, whatever their level, once they're the worst of what names the station
        if status.disruptions.first(where: { $0.level.isDisrupted })?.source == .announcement { return .planned }
        switch level {
        case .goodService: return .good
        case .minorDelays, .severeDelays: return .delays
        case .partSuspended, .suspended: return .cancellations
        case .noService: return .noService
        case .unknown: return .unknown
        }
    }
}

/// A query's value as RN's `data` reads it: undefined while loading, else what came (which may be nil).
public enum Loadable<Value: Sendable & Hashable>: Sendable, Hashable {
    case loading
    case loaded(Value)
}
