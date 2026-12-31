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

        /// One stop along a train's scheduled route, in the order the train reaches it
        public struct Stop: Sendable, Hashable, Identifiable {
            public var stationId: String
            /// Whether the train (or its replacement) calls here
            public var calls: Bool
            /// First or last calling stop of a running stretch
            public var isEndpoint: Bool
            /// Whether a train runs the segment entering this station
            public var railAboveRuns: Bool
            /// Whether a train runs the segment leaving this station
            public var railBelowRuns: Bool
            /// Wall-clock time ("2026-09-10T08:30:00") to show beside the station, if any
            public var time: String?
            /// The replacement train sets out from this station
            public var isReplacementStart: Bool

            public var id: String { stationId }

            public init(
                stationId: String, calls: Bool, isEndpoint: Bool, railAboveRuns: Bool, railBelowRuns: Bool,
                time: String? = nil, isReplacementStart: Bool = false
            ) {
                self.stationId = stationId
                self.calls = calls
                self.isEndpoint = isEndpoint
                self.railAboveRuns = railAboveRuns
                self.railBelowRuns = railBelowRuns
                self.time = time
                self.isReplacementStart = isReplacementStart
            }
        }

        /// The line's stations between the train's scheduled ends, in the order it reaches them
        public func route(on line: RailLine) -> [String] {
            let ids = line.stationIds
            guard let start = ids.firstIndex(of: train.originStationId),
                let end = ids.firstIndex(of: train.destinationStationId)
            else { return ids }
            return start <= end ? Array(ids[start...end]) : ids[end...start].reversed()
        }

        /// The part of `route` the original train runs, whether or not it calls at every station there.
        /// Nil if the train does not run at all.
        public func runRange(in route: [String]) -> ClosedRange<Int>? {
            guard !route.isEmpty else { return nil }
            if train.status == .cancelled, lateOrigin == nil, earlyDestination == nil { return nil }
            let start = lateOrigin.flatMap(route.firstIndex) ?? 0
            let end = earlyDestination.flatMap(route.firstIndex) ?? (route.count - 1)
            return min(start, end)...max(start, end)
        }

        /// The part of `route` the replacement train runs, when there is one
        public func replacementRange(in route: [String]) -> ClosedRange<Int>? {
            guard let replacement = train.replacement,
                let start = route.firstIndex(of: replacement.originStationId),
                let end = route.firstIndex(of: replacement.destinationStationId)
            else { return nil }
            return min(start, end)...max(start, end)
        }

        /// The stretches of `route` that a train actually runs (the original train and, when present, its replacement)
        public func runningSegments(on line: RailLine) -> [[String]] {
            let ids = route(on: line)
            return [runRange(in: ids), replacementRange(in: ids)].compactMap(\.self).map { Array(ids[$0]) }
        }

        /// The stops of this train along `line`, in travel order, ready for the train's station strip. Stations the line
        /// runs through on the train's timetable are left out, unless the train itself was due there. So are the ones on the
        /// part it no longer runs that it wasn't due at: nothing changed there.
        public func stops(on line: RailLine) -> [Stop] {
            let ids = route(on: line)
            let run = runRange(in: ids)
            let replacement = replacementRange(in: ids)
            let skipped = Set(train.skippedStationIds ?? [])
            let dayType = DayType.forLine(line.id, at: IsraelTime.date(fromAPI: train.departureTime) ?? Date())
            let passed = Set(
                ServicePatterns.pattern(for: dayType).skipped.filter { $0.lineId == line.id }.map(\.stationId)
            ).subtracting(skipped)
            func runsSegment(_ first: Int, _ second: Int) -> Bool {
                (run.map { $0.contains(first) && $0.contains(second) } ?? false)
                    || (replacement.map { $0.contains(first) && $0.contains(second) } ?? false)
            }
            return ids.enumerated().compactMap { index, id in
                let inRun = run?.contains(index) ?? false
                let inReplacement = replacement?.contains(index) ?? false
                let isRangeEnd =
                    index == run?.lowerBound || index == run?.upperBound || index == replacement?.lowerBound
                    || index == replacement?.upperBound
                let isEnd = isRangeEnd || index == 0 || index == ids.count - 1
                if passed.contains(id), !isEnd { return nil }
                if let missed = train.skippedStationIds, !inRun, !inReplacement, !isEnd, !missed.contains(id) { return nil }
                let calls = (inRun || inReplacement) && (!skipped.contains(id) || isRangeEnd)
                let time: String? =
                    if index == run?.lowerBound {
                        departureTime
                    } else if index == replacement?.lowerBound {
                        train.replacement?.departureTime
                    } else if index == 0 {
                        train.departureTime
                    } else if inReplacement, !inRun {
                        // Nothing tells when the replacement gets there
                        nil
                    } else if index == ids.count - 1 {
                        train.arrivalTime.isEmpty ? nil : train.arrivalTime
                    } else {
                        nil
                    }
                return Stop(
                    stationId: id,
                    calls: calls,
                    isEndpoint: calls && isRangeEnd,
                    railAboveRuns: index > 0 && runsSegment(index - 1, index),
                    railBelowRuns: index < ids.count - 1 && runsSegment(index, index + 1),
                    time: time,
                    isReplacementStart: index == replacement?.lowerBound
                )
            }
        }

        /// The stations a train runs through without calling, though it was due there: the ones struck through amid
        /// running track on its station strip, in the order it passes them. A map marks them, as the track alone
        /// looks like any other train's.
        public func passedStops(on line: RailLine) -> [String] {
            stops(on: line).filter { !$0.calls && $0.railAboveRuns && $0.railBelowRuns }.map(\.stationId)
        }

        /// `runningSegments` without the stretches around `passedStops`, from the last station the train calls at before
        /// them to the next one after: where a map draws it running as usual. A station it calls at between two such
        /// stretches is a segment of its own.
        public func callingSegments(on line: RailLine) -> [[String]] {
            let passed = Set(passedStops(on: line))
            let calling = Set(stops(on: line).filter(\.calls).map(\.stationId))
            return runningSegments(on: line).flatMap { segment in
                segment.split(whereSeparator: passed.contains).compactMap { piece in
                    guard let first = piece.firstIndex(where: calling.contains),
                        let last = piece.lastIndex(where: calling.contains)
                    else { return nil }
                    return Array(piece[first...last])
                }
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

    /// All affected trains grouped by severity (cancelled, route change, delayed, extra), keeping departure order
    /// within each group
    public var displayEntries: [Entry] {
        entries(of: .cancelled) + entries(of: .partlyCancelled) + entries(of: .delayed) + entries(of: .added)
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

    /// The stretches of `line` where trains still run, split around closed stretches (suspensions, curtailments, or
    /// cancelled stretches). Empty when the whole line is suspended.
    public func runningSegments(on line: RailLine) -> [[String]] {
        if level == .suspended { return [] }
        return line.segments(around: disruptions.compactMap { $0.gap(on: line) })
    }
}

extension RailLine {
    /// The stretches of the line outside the gaps, each from the last station with trains before it to the first one
    /// after it, as places in `stationIds`; one that reaches past an end of the line leaves nothing there
    func segments(around gaps: [ClosedRange<Int>]) -> [[String]] {
        var segments: [[String]] = []
        var start = 0
        for gap in gaps.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if gap.lowerBound > start { segments.append(Array(stationIds[start...gap.lowerBound])) }
            start = max(start, gap.upperBound)
        }
        if start < stationIds.count - 1 { segments.append(Array(stationIds[start...])) }
        return segments
    }
}

extension Disruption {
    /// Where it leaves `line` without trains, for `RailLine.segments`. An announced suspension names the stations
    /// trains turn back at; the live feed only the ones left without trains, so its gap begins and ends beside them.
    fileprivate func gap(on line: RailLine) -> ClosedRange<Int>? {
        guard !isPartlyCancelled, kind.stopsService || kind == .cancellations, let section else { return nil }
        let ends = [section.fromStationId, section.toStationId].compactMap(line.stationIds.firstIndex(of:))
        if kind == .suspension, ends.count == 2, ends[0] != ends[1] { return min(ends[0], ends[1])...max(ends[0], ends[1]) }
        let closed = section.stationIds.isEmpty ? ends : section.stationIds.compactMap(line.stationIds.firstIndex(of:))
        guard let first = closed.min(), let last = closed.max() else { return nil }
        return (first - 1)...(last + 1)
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
