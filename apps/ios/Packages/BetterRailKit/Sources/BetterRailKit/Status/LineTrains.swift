import Foundation

/// The trains of a line that aren't running as scheduled, as one list in the order they leave. A rider looks a train
/// up by its time, whichever disruption it is filed under, so the line's page lists them together and tells them apart
/// by what became of each.
public struct LineTrains: Sendable, Hashable {
    /// What became of a train, as the list filters them
    public enum Kind: Sendable, Hashable, CaseIterable {
        /// Runs only part of its route, or passes stations it should call at
        case partlyCancelled
        case cancelled
        case delayed
        /// An extra train
        case added
    }

    public struct Entry: Sendable, Hashable, Identifiable {
        public var train: AffectedTrain
        public var kind: Kind

        public init(train: AffectedTrain, kind: Kind) {
            self.train = train
            self.kind = kind
        }

        /// A train as the disruption it is filed under has it
        public init(train: AffectedTrain, in disruption: Disruption) {
            self.init(train: train, kind: LineTrains.kind(of: train, in: disruption))
        }

        public var id: Int { train.trainNumber }

        /// When it leaves, on Israel's wall clock: from where it really sets out, for a train that starts late
        public var departureTime: String { train.actualDepartureTime ?? train.departureTime }

        /// Where a train that starts late sets out instead
        public var lateOrigin: String? {
            guard let actual = train.actualOriginStationId, actual != train.originStationId else { return nil }
            return actual
        }

        /// Where a train that ends early ends instead
        public var earlyDestination: String? {
            guard let actual = train.actualDestinationStationId, actual != train.destinationStationId else { return nil }
            return actual
        }

        /// The stations it passes without calling between where it really starts and ends. The ones beyond those go
        /// without saying.
        /// - Parameter line: the line it runs on: a station it can't place counts as on the way
        public func skippedOnTheWay(on line: RailLine?) -> [String] {
            let skipped = train.skippedStationIds ?? []
            guard lateOrigin != nil || earlyDestination != nil else { return skipped }
            // One unbroken stretch at an end of the route is all it leaves out
            if train.notRunning != nil { return [] }
            guard let ids = line?.stationIds,
                let start = ids.firstIndex(of: lateOrigin ?? train.originStationId),
                let end = ids.firstIndex(of: earlyDestination ?? train.destinationStationId)
            else { return skipped }
            return skipped.filter { id in
                ids.firstIndex(of: id).map { (min(start, end)...max(start, end)).contains($0) } ?? true
            }
        }
    }

    /// The end of the line several trains don't run to or from: between two stations, one of them a terminus
    public struct Stretch: Sendable, Hashable {
        public var fromStationId: String
        public var toStationId: String

        public init(fromStationId: String, toStationId: String) {
            self.fromStationId = fromStationId
            self.toStationId = toStationId
        }
    }

    /// The trains of the list that head one way along the line
    public struct Direction: Sendable, Hashable, Identifiable {
        /// The line's terminus they head towards; a train's own destination when the line can't say
        public var towardsStationId: String
        public var entries: [Entry]

        public var id: String { towardsStationId }
    }

    /// In the order they leave
    public var entries: [Entry]
    /// Nil unless at least two trains leave out one unbroken end of the line
    public var stretch: Stretch?

    public init(entries: [Entry], stretch: Stretch? = nil) {
        self.entries = entries
        self.stretch = stretch
    }

    /// The kinds on the list, in the order the filter offers them
    public var kinds: [Kind] { Kind.allCases.filter { count(of: $0) > 0 } }

    public func count(of kind: Kind) -> Int { entries.count { $0.kind == kind } }

    /// The trains of one kind, or all of them
    public func entries(of kind: Kind?) -> [Entry] {
        guard let kind else { return entries }
        return entries.filter { $0.kind == kind }
    }

    /// `entries` by the way they head along the line, the direction the line's name reads first. A rider looks for a
    /// train among those going their way, and a list sorted only by time made them skip every other row.
    /// - Parameter all: the whole list `entries` is a part of, for the ways it knows
    public static func directions(of entries: [Entry], on line: RailLine?, among all: [Entry]? = nil) -> [Direction] {
        let ids = line?.stationIds ?? []
        let along = { (train: AffectedTrain) -> String? in
            guard let from = ids.firstIndex(of: train.originStationId),
                let to = ids.firstIndex(of: train.destinationStationId), from != to
            else { return nil }
            return to > from ? ids.last : ids.first
        }
        // A train that leaves the line's stations goes the way of the trains whose numbers are odd or even like its own
        var byParity: [Bool: String] = [:]
        for entry in all ?? entries {
            if let way = along(entry.train) { byParity[entry.train.trainNumber.isMultiple(of: 2)] = way }
        }
        var found: [Direction] = []
        for entry in entries {
            let train = entry.train
            let way = along(train) ?? byParity[train.trainNumber.isMultiple(of: 2)] ?? train.destinationStationId
            if let index = found.firstIndex(where: { $0.towardsStationId == way }) {
                found[index].entries.append(entry)
            } else {
                found.append(Direction(towardsStationId: way, entries: [entry]))
            }
        }
        // Stable for ways the line can't place, which stay in the order their first trains leave
        let rank = { (direction: Direction) in ids.firstIndex(of: direction.towardsStationId) ?? -1 }
        return found.enumerated().sorted { (rank($0.element), -$0.offset) > (rank($1.element), -$1.offset) }.map(\.element)
    }

    static func kind(of train: AffectedTrain, in disruption: Disruption) -> Kind {
        if disruption.isPartlyCancelled { return .partlyCancelled }
        return switch train.status {
        case .cancelled: .cancelled
        case .curtailed, .skippingStops: .partlyCancelled
        case .added: .added
        case .delayed, .other: .delayed
        }
    }
}

extension LineStatus {
    /// Every train the line's disruptions name, once each, in the order they leave
    /// - Parameter line: the line's catalogue entry, for the stretch several trains leave out
    public func trainList(on line: RailLine?) -> LineTrains {
        var found: [Int: LineTrains.Entry] = [:]
        let rank = { (kind: LineTrains.Kind) in LineTrains.Kind.allCases.firstIndex(of: kind) ?? 0 }
        for disruption in disruptions {
            for train in disruption.trains {
                let entry = LineTrains.Entry(train: train, kind: LineTrains.kind(of: train, in: disruption))
                // A train two disruptions name goes by the one that changes its route
                if let known = found[train.trainNumber], rank(known.kind) <= rank(entry.kind) { continue }
                found[train.trainNumber] = entry
            }
        }
        let entries = found.values.sorted {
            ($0.departureTime, $0.train.trainNumber) < ($1.departureTime, $1.train.trainNumber)
        }
        return LineTrains(entries: entries, stretch: line.flatMap { Self.stretch(of: entries, on: $0) })
    }

    private static func stretch(of entries: [LineTrains.Entry], on line: RailLine) -> LineTrains.Stretch? {
        let ids = line.stationIds
        let ranges: [ClosedRange<Int>] = entries.compactMap { entry in
            guard entry.kind == .partlyCancelled, let gap = entry.train.notRunning,
                let from = ids.firstIndex(of: gap.fromStationId), let to = ids.firstIndex(of: gap.toStationId), from != to
            else { return nil }
            return min(from, to)...max(from, to)
        }
        .sorted { $0.lowerBound < $1.lowerBound }
        guard ranges.count >= 2, var whole = ranges.first, let last = ids.indices.last else { return nil }
        for range in ranges.dropFirst() {
            // Two separate stretches aren't one end of the line
            guard range.lowerBound <= whole.upperBound else { return nil }
            whole = whole.lowerBound...max(whole.upperBound, range.upperBound)
        }
        let atStart = whole.lowerBound == 0
        guard atStart != (whole.upperBound == last) else { return nil }
        return LineTrains.Stretch(
            fromStationId: ids[atStart ? whole.lowerBound : whole.upperBound],
            toStationId: ids[atStart ? whole.upperBound : whole.lowerBound])
    }
}

extension Disruption {
    /// It has more to tell than its trains: a stretch of the line, a reason, an end, ways around it or a page to read.
    /// A partly cancelled train's stretch is told on the train itself.
    public var hasNotice: Bool {
        (section != nil && !isPartlyCancelled) || reason != nil || validity?.to != nil || !(alternatives ?? []).isEmpty
            || link != nil
    }
}

extension RailLine {
    /// The two ends of `stationIds`, in the order given, when they are three or more stations in a row on the line:
    /// a long list of stations reads better as where it starts and ends
    public func run(of stationIds: [String]) -> (from: String, to: String)? {
        guard stationIds.count >= 3, let first = stationIds.first, let last = stationIds.last else { return nil }
        let indices = stationIds.compactMap { self.stationIds.firstIndex(of: $0) }.sorted()
        guard indices.count == stationIds.count, let low = indices.first, let high = indices.last,
            high - low == indices.count - 1
        else { return nil }
        return (first, last)
    }

    /// `stationIds`, in the order given, broken up where they aren't neighbours on the line: trains call as usual at
    /// the stations between two rows
    public func rows(of stationIds: [String]) -> [[String]] {
        var rows: [[String]] = []
        var previous: Int?
        for id in stationIds {
            let index = self.stationIds.firstIndex(of: id)
            if let index, let previous, abs(index - previous) == 1 {
                rows[rows.count - 1].append(id)
            } else {
                rows.append([id])
            }
            previous = index
        }
        return rows
    }
}
