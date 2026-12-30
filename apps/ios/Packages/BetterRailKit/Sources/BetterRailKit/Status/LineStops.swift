import Foundation

/// A stop on a line's strip of stations (`Stop` in `line-stations.tsx`): the line's own row per station it calls at
/// on the day's timetable.
public struct LineStop: Sendable, Hashable, Identifiable {
    public var stationId: String
    /// A fifth or more of the line's trains run through without calling
    public var irregular: Bool
    /// A tenth or more of the line's trains start or end here, short of the line's own end
    public var isShortTerminal: Bool
    /// The worst disruption naming the station, if any
    public var level: ServiceStatusLevel?
    /// The partly cancelled trains that no longer call here, when nothing worse names the station
    public var missedBy: [Int]

    public var id: String { stationId }

    public init(
        stationId: String, irregular: Bool = false, isShortTerminal: Bool = false, level: ServiceStatusLevel? = nil,
        missedBy: [Int] = []
    ) {
        self.stationId = stationId
        self.irregular = irregular
        self.isShortTerminal = isShortTerminal
        self.level = level
        self.missedBy = missedBy
    }
}

extension RailLine {
    /// The stations the line calls at on the day's timetable, in its order, with what the strip marks on each
    /// (`lineStops` in `line-stations.tsx`)
    public func stops(status: LineStatus?, on dayType: DayType) -> [LineStop] {
        let pattern = ServicePatterns.pattern(for: dayType)
        let skipped = Set(pattern.skipped.filter { $0.lineId == id }.map(\.stationId))
        let irregular = Set(pattern.irregular.filter { $0.lineId == id }.map(\.stationId))
        let shortTerminals = Set(pattern.terminals.filter { $0.lineId == id }.map(\.stationId))

        var levels: [String: ServiceStatusLevel] = [:]
        var missedBy: [String: [Int]] = [:]
        for disruption in status?.disruptions ?? [] {
            // Extra trains are good news, not something to flag on a station
            guard disruption.level != .goodService, let section = disruption.section else { continue }
            for stationId in section.stationIds {
                if let known = levels[stationId], disruption.level.severity(over: known) <= 0 { continue }
                levels[stationId] = disruption.level
                missedBy[stationId] =
                    disruption.isPartlyCancelled
                    ? disruption.trains.filter { $0.skippedStationIds?.contains(stationId) == true }.map(\.trainNumber)
                    : nil
            }
        }

        return stationIds.filter { !skipped.contains($0) }.map {
            LineStop(
                stationId: $0, irregular: irregular.contains($0), isShortTerminal: shortTerminals.contains($0),
                level: levels[$0], missedBy: missedBy[$0] ?? [])
        }
    }
}
