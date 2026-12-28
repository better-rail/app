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

        /// The line's stations left without the train by the change to its route, in the line's order: what a map of
        /// the change shows. Nil for a train that is only late, or doesn't run at all.
        public func missedSection(on line: RailLine) -> DisruptionSection? {
            let missed = missedStations(on: line)
            guard let first = missed.first, let last = missed.last else { return nil }
            return DisruptionSection(fromStationId: first, toStationId: last, stationIds: missed)
        }

        private func missedStations(on line: RailLine) -> [String] {
            guard kind == .partlyCancelled else { return [] }
            let ids = line.stationIds
            if let skipped = train.skippedStationIds { return ids.filter(skipped.contains) }
            // A train said only to end early misses the stations after that
            guard let last = earlyDestination.flatMap(ids.firstIndex), let end = ids.firstIndex(of: train.destinationStationId)
            else { return [] }
            return Array(end > last ? ids[(last + 1)...end] : ids[end..<last])
        }
    }

    /// In the order they leave
    public var entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    /// The kinds on the list, in the order the filter offers them
    public var kinds: [Kind] { Kind.allCases.filter { count(of: $0) > 0 } }

    public func count(of kind: Kind) -> Int { entries.count { $0.kind == kind } }

    /// The trains of one kind, or all of them
    public func entries(of kind: Kind?) -> [Entry] {
        guard let kind else { return entries }
        return entries.filter { $0.kind == kind }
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
    public var trainList: LineTrains {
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
        return LineTrains(entries: entries)
    }
}

extension Disruption {
    /// It has more to tell than its trains: a stretch of the line, a reason, an end, ways around it or a page to read.
    /// Where a train changes its route or skips stations is told on the train itself.
    public var hasNotice: Bool {
        let isToldOnTrains =
            isPartlyCancelled || (kind == .skippedStops && source != .announcement && !trains.isEmpty)
        return (section != nil && !isToldOnTrains) || reason != nil || validity?.to != nil || !(alternatives ?? []).isEmpty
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
