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

/// What route details says under the destination station.
public enum BusSummary: Sendable, Hashable {
    /// Nothing worth a row: the train arrived long ago
    case hidden
    /// Asking the server; `favorites` is how many lines the rider starred, the rows the answer will likely fill
    case loading(favorites: Int)
    /// The server couldn't be asked
    case unavailable
    /// The train is further ahead than the server has bus times for
    case later
    /// The server has times then, and no bus leaves in the hour
    case none
    /// What the rider's lines do in the hour. `next` is the next catchable departure of each line the rider starred
    /// that leaves, by time; `quiet` the starred lines that don't, in the order starred, so every starred line keeps its
    /// row. `favorites` is how many lines they starred, so none starred tells apart from none leaving.
    case departures(next: [BoardRow], favorites: Int, quiet: [FavoriteBusLine] = [])
}

/// The departure board from the server's departures, and route details' summary of it. The Android app's is
/// `BusLines` in `data/buses/Buses.kt`.
public enum BusLines {
    /// A train that arrived longer ago than this has no buses worth showing
    public static let pastLimit: TimeInterval = 30 * 60
    /// The server has nothing further ahead than this
    public static let horizon: TimeInterval = 24 * 60 * 60
    /// SIRI, the live feed behind the times, sees a few hours ahead: an empty answer for an arrival further than this
    /// says the times aren't out yet, not that no bus runs
    public static let liveHorizon: TimeInterval = 90 * 60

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
            if !catchable.isEmpty { rows.append((row(catchable, catchable: true), order)) }
        }
        // Two leaving the same minute keep the server's order
        return rows.sorted { ($0.row.departure.time, $0.order) < ($1.row.departure.time, $1.order) }.map(\.row)
    }

    /// Route details' row for the destination station. `buses` is nil until the answer is in, and after it failed, which
    /// `failed` tells apart.
    public static func summary(
        _ buses: StationBuses?, arrival: Date, now: Date, favorites: [FavoriteBusLine] = [], failed: Bool = false
    ) -> BusSummary {
        let ahead = arrival.timeIntervalSince(now)
        if ahead > horizon { return .later }
        guard ahead >= -pastLimit else { return .hidden }
        guard let buses else { return failed ? .unavailable : .loading(favorites: favorites.count) }
        let rows = board(buses)
        // No bus at all from the station says more than a row per starred line without one
        if rows.isEmpty { return ahead > liveHorizon ? .later : .none }
        let starred = Set(favorites.map(\.id))
        // Each starred line's next departure the rider makes; one they can't make still shows, rather than nothing. In
        // the board's order, its own between departures at the same time (as the Android app's grouping keeps it).
        let starredRows = rows.filter { starred.contains($0.line.id) }
        let byLine = Dictionary(grouping: starredRows, by: \.line.id)
        var seen = Set<String>()
        let next = starredRows.map(\.line.id).filter { seen.insert($0).inserted }
            .compactMap { id in byLine[id].flatMap { rows in rows.first(where: \.isCatchable) ?? rows.first } }
            .enumerated()
            .sorted { ($0.element.departure.time, $0.offset) < ($1.element.departure.time, $1.offset) }
            .map(\.element)
        let leaving = Set(next.map(\.line.id))
        return .departures(next: next, favorites: favorites.count, quiet: favorites.filter { !leaving.contains($0.id) })
    }

    /// Adds the line to the station's starred ones, last, or removes it when it's there.
    public static func toggle(_ favorites: [FavoriteBusLine], line: BusLine) -> [FavoriteBusLine] {
        favorites.contains { $0.id == line.id }
            ? favorites.filter { $0.id != line.id }
            : favorites + [FavoriteBusLine(id: line.id, line: line.line, destination: line.destination, color: line.color)]
    }

    /// The time to ask the server for: the train's arrival, or nil when buses then aren't worth asking about.
    public static func askTime(arrival: Date, now: Date) -> Date? {
        let ahead = arrival.timeIntervalSince(now)
        return ahead < -pastLimit || ahead > horizon ? nil : arrival
    }

    /// A destination without its drop-off suffix; the name as it was when that's all it is. The server cleans them too
    /// (apps/api `busDestination`); this keeps the names short against a server that doesn't yet.
    public static func destination(_ name: String) -> String {
        // A terminal's drop-off-only stop, which the MOT names after the terminal with "/הורדה" ("/Alight", "/Drop-Off",
        // …): where a line ends, but noise for a rider reading where it goes. "/Metronit Alight" says more, and stays.
        // (A Regex isn't Sendable, so it can't be a static.)
        let dropOffSuffix = #/\s*/\s*(?:alight|disembark|drop[\s-]?off|הורדה|إنزال|نزول|تنزيل|высадка)\s*$/#.ignoresCase()
        let cleaned = name.replacing(dropOffSuffix, with: "")
        return cleaned.isEmpty ? name : cleaned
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
            var line = BusLine(departures.filter { $0.stopCode == nearest }.sorted { $0.time < $1.time })
            line.destination = destination(line.destination)
            return line
        }
    }
}
