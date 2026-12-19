import Foundation

/// A line's departures from one stop, by time. The board's rows open it in other apps.
public struct BusLine: Sendable, Hashable, Identifiable {
    /// `BusDeparture.lineId`
    public var id: String
    public var line: String
    public var `operator`: String?
    /// The operator's brand colour, "#RRGGBB"; nil when unknown
    public var color: String?
    public var destination: String
    /// The stop its departures leave from
    public var stopCode: String
    /// By time
    public var departures: [BusDeparture]

    public init(
        id: String, line: String, operator: String? = nil, color: String? = nil, destination: String, stopCode: String,
        departures: [BusDeparture]
    ) {
        self.id = id
        self.line = line
        self.operator = `operator`
        self.color = color
        self.destination = destination
        self.stopCode = stopCode
        self.departures = departures
    }

    fileprivate init(_ departures: [BusDeparture]) {
        let first = departures[0]
        self.init(
            id: first.lineId, line: first.line, operator: first.operator, color: first.color,
            destination: first.destination, stopCode: first.stopCode, departures: departures)
    }
}

/// One row of the departure board: a departure, and the same line's next ones from the same stop.
public struct BoardRow: Sendable, Hashable, Identifiable {
    /// The row's departure first
    public var line: BusLine
    /// Nil when the server didn't list the stop
    public var stop: BusStop?
    /// Whole minutes from the board's start (the train's arrival, or now once it arrived) to the departure
    public var minutes: Int
    /// The walk to the stop is shorter than the wait, so the rider makes it
    public var isCatchable: Bool

    public var id: String { "\(line.id)|\(line.stopCode)|\(Int64(departure.time))" }
    public var departure: BusDeparture { line.departures[0] }
    /// The same line's next departures from the stop
    public var later: [BusDeparture] { Array(line.departures.dropFirst()) }
}

/// A line's next departure as a tile in route details: its number, colour and how soon it leaves.
public struct BusChip: Sendable, Hashable, Identifiable {
    public var id: String
    public var line: String
    /// The operator's brand colour, "#RRGGBB"
    public var color: String?
    public var time: Date
    /// Whole minutes from the board's start, as `BoardRow.minutes`
    public var minutes: Int
    public var live: Bool

    public init(id: String, line: String, color: String? = nil, time: Date, minutes: Int = 0, live: Bool = false) {
        self.id = id
        self.line = line
        self.color = color
        self.time = time
        self.minutes = minutes
        self.live = live
    }
}

/// What route details says under the destination station.
public enum BusSummary: Sendable, Hashable {
    /// Nothing worth a row: still loading, failed, or the train arrived long ago
    case hidden
    /// The train is further ahead than the server has bus times for
    case later
    /// The server has times then, and no bus leaves in the window
    case none
    /// `lines` lines leave in the window; `next` is each one's next catchable departure, the rider's recent lines
    /// first, then by time
    case departures(lines: Int, next: [BusChip])
}

/// The departure board from the server's departures, and route details' summary of it. The Android app's older
/// version of this logic is in `data/buses/BusLines.kt`.
public enum BusLines {
    /// A train that arrived longer ago than this has no buses worth showing
    public static let pastLimit: TimeInterval = 30 * 60
    /// The server has nothing further ahead than this
    public static let horizon: TimeInterval = 24 * 60 * 60
    /// SIRI, the live feed behind the times, sees a few hours ahead: an empty answer for an arrival further than this
    /// says the times aren't out yet, not that no bus runs
    public static let liveHorizon: TimeInterval = 90 * 60
    /// How many lines route details shows as tiles
    public static let tilesShown = 6
    /// How many recent lines a station keeps
    public static let recentsKept = 6
    /// How many of a line's next departures a row adds after its own
    public static let laterShown = 2

    /// The board, by departure time. A line that calls at several of the station's stops is listed from the nearest one: the same bus passes them minutes apart, and would
    /// otherwise show twice. A line's departures the rider can't walk to in time each get a row of their own, and the
    /// rest one row together, so a missed bus doesn't hide the next one.
    public static func board(_ buses: StationBuses) -> [BoardRow] {
        let stops = Dictionary(buses.stops.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        let start = buses.time
        var rows: [(row: BoardRow, order: Int)] = []
        for (order, line) in lines(buses).enumerated() {
            let stop = stops[line.stopCode]
            let walk = Double(stop?.walkMinutes ?? 0) * 60_000
            func row(_ departures: [BusDeparture], catchable: Bool) -> BoardRow {
                var line = line
                line.departures = departures
                let minutes = max(0, Int(((departures[0].time - start) / 60_000).rounded(.down)))
                return BoardRow(line: line, stop: stop, minutes: minutes, isCatchable: catchable)
            }
            let missed = line.departures.filter { $0.time - start < walk }
            let catchable = line.departures.filter { $0.time - start >= walk }
            rows += missed.map { (row([$0], catchable: false), order) }
            if !catchable.isEmpty { rows.append((row(Array(catchable.prefix(1 + laterShown)), catchable: true), order)) }
        }
        // Two leaving the same minute keep the server's order
        return rows.sorted { ($0.row.departure.time, $0.order) < ($1.row.departure.time, $1.order) }.map(\.row)
    }

    /// Route details' row for the destination station. `buses` is nil until the answer is in, and after it failed.
    public static func summary(
        _ buses: StationBuses?, arrival: Date, now: Date, recents: [RecentBusLine] = []
    ) -> BusSummary {
        let ahead = arrival.timeIntervalSince(now)
        if ahead > horizon { return .later }
        guard ahead >= -pastLimit, let buses else { return .hidden }
        let rows = board(buses)
        guard !rows.isEmpty else { return ahead > liveHorizon ? .later : .none }
        var next: [BoardRow] = []
        for row in rows where row.isCatchable && !next.contains(where: { $0.line.id == row.line.id }) {
            next.append(row)
        }
        let recent = Set(recents.map(\.id))
        // Stable: each group keeps its time order
        let ordered = next.filter { recent.contains($0.line.id) } + next.filter { !recent.contains($0.line.id) }
        let tiles = ordered.prefix(tilesShown).map { row in
            BusChip(
                id: row.line.id, line: row.line.line, color: row.line.color, time: row.departure.date,
                minutes: row.minutes, live: row.departure.live)
        }
        return .departures(lines: Set(rows.map(\.line.id)).count, next: Array(tiles))
    }

    /// The answer narrowed to what the rider typed: lines whose number starts with it, or whose destination or operator
    /// has it. An empty search keeps everything.
    public static func search(_ buses: StationBuses, query: String) -> StationBuses {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return buses }
        var found = buses
        found.departures = buses.departures.filter { departure in
            departure.line.range(of: query, options: [.caseInsensitive, .anchored]) != nil
                || departure.destination.range(of: query, options: .caseInsensitive) != nil
                || departure.operator?.range(of: query, options: .caseInsensitive) != nil
        }
        return found
    }

    /// Puts the line first among the station's recent ones, keeping `recentsKept`.
    public static func remember(_ recents: [RecentBusLine], line: BusLine) -> [RecentBusLine] {
        let recent = RecentBusLine(id: line.id, line: line.line)
        return Array(([recent] + recents.filter { $0.id != line.id }).prefix(recentsKept))
    }

    /// The time to ask the server for: the train's arrival, or nil when buses then aren't worth asking about.
    public static func askTime(arrival: Date, now: Date) -> Date? {
        let ahead = arrival.timeIntervalSince(now)
        return ahead < -pastLimit || ahead > horizon ? nil : arrival
    }

    /// Each line's departures from one stop, in the order the server first listed the line
    private static func lines(_ buses: StationBuses) -> [BusLine] {
        // The stops come nearest first; one the server didn't list counts as the farthest
        let stopOrder = Dictionary(
            buses.stops.enumerated().map { ($1.code, $0) }, uniquingKeysWith: { first, _ in first })
        var order: [String] = []
        var byLine: [String: [BusDeparture]] = [:]
        for departure in buses.departures {
            if byLine[departure.lineId] == nil { order.append(departure.lineId) }
            byLine[departure.lineId, default: []].append(departure)
        }
        return order.compactMap { id in
            guard let departures = byLine[id] else { return nil }
            let nearest = departures.map(\.stopCode).min { (stopOrder[$0] ?? .max) < (stopOrder[$1] ?? .max) }
            return BusLine(departures.filter { $0.stopCode == nearest }.sorted { $0.time < $1.time })
        }
    }
}
