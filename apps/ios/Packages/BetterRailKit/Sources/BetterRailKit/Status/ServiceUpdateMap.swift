import Foundation

/// What the maps show of an announced change while it is open: its lines, where trains run on them meanwhile, and what
/// is closed. That is its own picture, of the days it is about, whatever runs today.
extension ServiceUpdate {
    /// Its lines in this build's catalogue; a map shows nothing of a change that has none
    public var lines: [RailLine] { lineIds.compactMap(RailLines.line) }

    /// The one station a change with no lines is about, for a map to go to
    public var loneStationId: String? { lines.isEmpty && stationIds?.count == 1 ? stationIds?.first : nil }

    /// It has a stretch or a station closed, which a map can mark
    public var hasClosures: Bool { !closures.isEmpty || !closedStationIds.isEmpty }

    /// What a map that shows it is on. It goes there again when the same change comes to close something else.
    public struct MapFocus: Sendable, Hashable {
        let id: String
        let closures: [Closure]
        let closedStationIds: [String]
    }

    public var mapFocus: MapFocus { MapFocus(id: id, closures: closures, closedStationIds: closedStationIds) }

    /// The stations of `line` from one end of each closed stretch to the other, in the line's order
    public func closedStretches(on line: RailLine) -> [[String]] {
        let ids = line.stationIds
        return closures.filter { $0.lineId == line.id }.compactMap { closure in
            guard let from = ids.firstIndex(of: closure.section.fromStationId),
                let to = ids.firstIndex(of: closure.section.toStationId), from != to
            else { return nil }
            return Array(ids[min(from, to)...max(from, to)])
        }
    }

    /// `closedStretches` without the track at their ends that another of its lines still runs on: what a map goes to. A line
    /// that doesn't call where the others turn back is cut farther on, at the next station of its own.
    public func focusStretches(on line: RailLine) -> [[String]] {
        let others = lines.filter { $0.id != line.id }.map { (ids: $0.stationIds, running: runningSegments(on: $0)) }
        /// Another line runs on from `end` towards `next`, though it may not get there
        func isOpen(_ end: String, towards next: String) -> Bool {
            others.contains { other in
                guard let from = other.ids.firstIndex(of: end), let to = other.ids.firstIndex(of: next) else { return false }
                let following = other.ids[from + (to > from ? 1 : -1)]
                return other.running.contains { $0.contains(end) && $0.contains(following) }
            }
        }
        return closedStretches(on: line).map { stretch in
            var rest = stretch[...]
            while rest.count > 1, isOpen(rest[rest.startIndex], towards: rest[rest.startIndex + 1]) { rest.removeFirst() }
            while rest.count > 1, isOpen(rest[rest.endIndex - 1], towards: rest[rest.endIndex - 2]) { rest.removeLast() }
            // All of it open to the others: it is this line's own closure
            return rest.count > 1 ? Array(rest) : stretch
        }
    }

    /// The stretches of `line` where trains run: up to the stations the closed ones begin and end at, where they turn
    /// back. Empty when none do.
    public func runningSegments(on line: RailLine) -> [[String]] {
        line.segments(
            around: closedStretches(on: line).compactMap { stretch in
                guard let from = stretch.first.flatMap(line.stationIds.firstIndex(of:)) else { return nil }
                return from...(from + stretch.count - 1)
            })
    }

    /// The stations to mark on `line`: where its trains turn back and the ones that are closed, or its two ends when
    /// the change closes nothing
    public func markedStations(on line: RailLine) -> [String] {
        let ids = line.stationIds
        guard hasClosures else { return [ids.first, ids.last].compactMap(\.self) }
        let turns = runningSegments(on: line).flatMap { [$0.first, $0.last].compactMap(\.self) }
            .filter { $0 != ids.first && $0 != ids.last }
        return ids.filter { turns.contains($0) || closedStationIds.contains($0) }
    }
}
