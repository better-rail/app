import Foundation

/// A stop on a line's strip of stations (`Stop` in `line-stations.tsx`): the line's own row per station it calls at
/// on the day's timetable.
public struct LineStop: Sendable, Hashable, Identifiable {
    public var stationId: String
    /// A fifth or more of the line's trains run through without calling
    public var irregular: Bool
    /// The worst disruption naming the station, if any
    public var level: ServiceStatusLevel?

    public var id: String { stationId }

    public init(stationId: String, irregular: Bool = false, level: ServiceStatusLevel? = nil) {
        self.stationId = stationId
        self.irregular = irregular
        self.level = level
    }
}

extension RailLine {
    /// The stations the line calls at on the day's timetable, in its order, with what the strip marks on each
    /// (`lineStops` in `line-stations.tsx`)
    public func stops(status: LineStatus?, on dayType: DayType) -> [LineStop] {
        let pattern = ServicePatterns.pattern(for: dayType)
        let skipped = Set(pattern.skipped.filter { $0.lineId == id }.map(\.stationId))
        let irregular = Set(pattern.irregular.filter { $0.lineId == id }.map(\.stationId))

        var levels: [String: ServiceStatusLevel] = [:]
        for disruption in status?.disruptions ?? [] {
            // Extra trains are good news, not something to flag on a station
            guard disruption.level != .goodService, let section = disruption.section else { continue }
            for stationId in section.stationIds {
                if let known = levels[stationId], disruption.level.severity(over: known) <= 0 { continue }
                levels[stationId] = disruption.level
            }
        }

        return stationIds.filter { !skipped.contains($0) }.map {
            LineStop(stationId: $0, irregular: irregular.contains($0), level: levels[$0])
        }
    }
}
