import Foundation

/// A stop on a line's strip: where it calls on the day's timetable (`Stop` in `line-stations.tsx`).
public struct LineStop: Sendable, Hashable {
    public var stationId: String
    /// A fifth or more of the line's trains run through without calling
    public var irregular: Bool
    /// The worst disruption naming the station, if any
    public var level: ServiceStatusLevel?

    public init(stationId: String, irregular: Bool, level: ServiceStatusLevel?) {
        self.stationId = stationId
        self.irregular = irregular
        self.level = level
    }
}

extension RailLines {
    /// The stations the line calls at on the day's timetable, in its order, with what the strip marks on each
    /// (`lineStops`).
    public func lineStops(_ line: RailLine, status: LineStatus?, dayType: DayType) -> [LineStop] {
        let pattern = pattern(dayType)
        let skipped = Set(pattern.skipped.filter { $0.lineId == line.id }.map(\.stationId))
        let irregular = Set(pattern.irregular.filter { $0.lineId == line.id }.map(\.stationId))

        var levels: [String: ServiceStatusLevel] = [:]
        for disruption in status?.disruptions ?? [] {
            // Extra trains are good news, not something to flag on a station
            guard disruption.level != .goodService, let section = disruption.section else { continue }
            for stationId in section.stationIds {
                if let known = levels[stationId], disruption.level.compare(known) <= 0 { continue }
                levels[stationId] = disruption.level
            }
        }
        return line.stationIds.filter { !skipped.contains($0) }.map {
            LineStop(stationId: $0, irregular: irregular.contains($0), level: levels[$0])
        }
    }
}
