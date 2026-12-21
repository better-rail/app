import Foundation

/// The catalogue's `lines` part (`lines.json`): the lines, what runs on each day type's timetable, and the lines that
/// are gone with the ones that took over.
public struct LineCatalogue: Sendable {
    /// The lines, in catalogue order
    public let lines: [RailLine]
    /// A retired line's id to the lines that run its trains now; none when nothing does
    public let retired: [String: [String]]
    private let patterns: [DayType: ServicePattern]
    private let byId: [String: RailLine]

    public init(lines: [RailLine], patterns: [DayType: ServicePattern] = [:], retired: [String: [String]] = [:]) {
        self.lines = lines
        self.patterns = patterns
        self.retired = retired
        byId = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public init(data: Data) throws {
        struct File: Decodable {
            var lines: [RailLine]
            var patterns: [String: ServicePattern]
            var retired: [String: [String]]?
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        // A day type this build doesn't know is left out; one the file lacks runs nothing
        let patterns = file.patterns.compactMap { name, pattern in DayType(rawValue: name).map { ($0, pattern) } }
        self.init(
            lines: file.lines, patterns: Dictionary(patterns, uniquingKeysWith: { first, _ in first }),
            retired: file.retired ?? [:])
    }

    public func line(_ id: String) -> RailLine? { byId[id] }

    public func pattern(for dayType: DayType) -> ServicePattern {
        patterns[dayType] ?? ServicePattern(lines: [], irregular: [], terminals: [], skipped: [])
    }

    /// The line an id stands for today: itself, or the first line that took over from it once it was retired. A link
    /// or a push that names a line the railway has since replaced still opens a line.
    public func lineInForce(_ id: String) -> RailLine? {
        var seen = Set<String>()
        func follow(_ id: String) -> RailLine? {
            if let line = byId[id] { return line }
            guard seen.insert(id).inserted else { return nil }
            for successor in retired[id] ?? [] {
                if let line = follow(successor) { return line }
            }
            return nil
        }
        return follow(id)
    }

    /// The lines a station's alerts are limited to, in today's catalogue: a retired line gives way to the lines that
    /// took over and call at the station, and a line the catalogue never had is dropped. Nil, every line calling
    /// there, when that was the choice or when none of the chosen lines is left: the station is still followed, so it
    /// must not go quiet. The server reads a subscription the same way (`linesInForce` in `status/lines.ts`).
    public func linesInForce(_ lineIds: [String]?, at stationId: String) -> [String]? {
        guard let lineIds else { return nil }
        var inForce: [String] = []
        func add(_ id: String) {
            if !inForce.contains(id) { inForce.append(id) }
        }
        func follow(_ id: String, _ seen: inout Set<String>) {
            guard seen.insert(id).inserted else { return }
            if let line = byId[id] {
                if line.calls(at: stationId) { add(id) }
                return
            }
            for successor in retired[id] ?? [] { follow(successor, &seen) }
        }
        for id in lineIds {
            if byId[id] != nil {
                add(id)
            } else {
                var seen = Set<String>()
                follow(id, &seen)
            }
        }
        return inForce.isEmpty ? nil : inForce
    }
}

extension [StationAlert] {
    /// The list with each station's lines as today's catalogue has them (`LineCatalogue.linesInForce`). The same list
    /// comes back when no chosen line was retired.
    public func inForce(in catalogue: LineCatalogue) -> [StationAlert] {
        map { alert in
            StationAlert(
                stationId: alert.stationId, lineIds: catalogue.linesInForce(alert.lineIds, at: alert.stationId),
                dayTypes: alert.dayTypes)
        }
    }
}
