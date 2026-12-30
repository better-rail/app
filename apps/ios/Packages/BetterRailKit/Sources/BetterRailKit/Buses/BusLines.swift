import Foundation

/// A line's departures from one stop, by time. The sheet's rows open it in other apps.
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

/// One row of the buses sheet and route details: a line's next departure, and its later ones from the same stop.
public struct BoardRow: Sendable, Hashable, Identifiable {
    /// The row's departure first
    public var line: BusLine
    /// Nil when the server didn't list the stop
    public var stop: BusStop?
    /// Whole minutes from the hour's start (the train's arrival, or now once it arrived) to the departure
    public var minutes: Int
    /// The walk to the stop is shorter than the wait, so the rider makes it
    public var isCatchable: Bool

    /// The same as its departures move or pass, so an opened row stays open through a refresh
    public var id: String { Self.id(line: line.id, stop: line.stopCode) }
    static func id(line: String, stop: String) -> String { "\(line)|\(stop)" }
    public var departure: BusDeparture { line.departures[0] }
    /// The same line's next departures from the stop
    public var later: [BusDeparture] { Array(line.departures.dropFirst()) }
}

/// A stop on the buses sheet, with the lines that leave it.
public struct BusStopSection: Sendable, Hashable, Identifiable {
    public var stop: BusStop
    /// A row per line, by departure
    public var rows: [BoardRow]

    public var id: String { stop.code }
}

/// The buses sheet's stops: the ones it lists right away, and the farther ones it keeps behind a button.
public struct BusStopList: Sendable, Hashable {
    public var near: [BusStopSection]
    public var more: [BusStopSection]

    public var all: [BusStopSection] { near + more }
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

/// The buses sheet's stops and lines from the server's departures, and route details' summary of them. The Android app's is
/// `BusLines` in `data/buses/Buses.kt`.
public enum BusLines {
    /// A train that arrived longer ago than this has no buses worth showing
    public static let pastLimit: TimeInterval = 30 * 60
    /// The server has nothing further ahead than this (apps/api `BUSES_HORIZON_MS`)
    public static let horizon: TimeInterval = 6 * 60 * 60
    /// SIRI, the live feed behind the times, sees a few hours ahead: an empty answer for an arrival further than this
    /// says the times aren't out yet, not that no bus runs
    public static let liveHorizon: TimeInterval = 90 * 60

    /// The stops nearest first, each with every line that leaves it: a line that calls at several of the station's stops
    /// is listed at each. `query` narrows them to the stops whose name, here or in Hebrew, has it or whose code it is, with
    /// all their lines, and to the lines whose number starts with it, or whose destination or operator has it.
    public static func stopSections(_ buses: StationBuses, query: String = "") -> [BusStopSection] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let byStop = Dictionary(grouping: buses.departures, by: \.stopCode)
        // One the server didn't list comes last, known by its code
        let unlisted = Set(byStop.keys).subtracting(buses.stops.map(\.code)).sorted().map { BusStop(code: $0, name: "") }
        return (buses.stops + unlisted).compactMap { stop in
            let isStop = matches(stop, query)
            let rows = rows(byStop[stop.code] ?? [], buses).filter { isStop || matches($0.line, query) }
            return rows.isEmpty ? nil : BusStopSection(stop: stop, rows: rows)
        }
    }

    /// Metres from the station within which the sheet lists a stop right away
    public static let nearDistance = 300

    /// The sheet's stops: up front the near ones, and light rail however far, since a rider picks it over a closer bus.
    /// The rest wait behind a button, unless there's nothing near, or a search, which looks through all of them.
    public static func stopList(_ buses: StationBuses, query: String = "") -> BusStopList {
        let sections = stopSections(buses, query: query)
        let isNear = { (section: BusStopSection) in
            section.stop.lightRail || (section.stop.distance ?? 0) <= nearDistance
        }
        let near = sections.filter(isNear)
        let isSearch = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isSearch || near.isEmpty { return BusStopList(near: sections, more: []) }
        return BusStopList(near: near, more: sections.filter { !isNear($0) })
    }

    /// A number alone is a line's or a whole stop code: stop names have numbers of their own (a floor, a street)
    private static func matches(_ stop: BusStop, _ query: String) -> Bool {
        if query.isEmpty || query == stop.code { return true }
        return !query.allSatisfy(\.isNumber)
            && [stop.name, stop.hebrewName ?? ""].contains { $0.range(of: query, options: .caseInsensitive) != nil }
    }

    private static func matches(_ line: BusLine, _ query: String) -> Bool {
        query.isEmpty
            || line.line.range(of: query, options: [.caseInsensitive, .anchored]) != nil
            || line.destination.range(of: query, options: .caseInsensitive) != nil
            || line.operator?.range(of: query, options: .caseInsensitive) != nil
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
        // No bus at all from the station says more than a row per starred line without one
        if buses.departures.isEmpty { return ahead > liveHorizon ? .later : .none }
        let starred = followed(favorites, buses)
        let ids = Set(starred.map(\.rowId))
        let next = rows(buses.departures.filter { ids.contains(BoardRow.id(line: $0.lineId, stop: $0.stopCode)) }, buses)
        let leaving = Set(next.map(\.id))
        return .departures(next: next, favorites: favorites.count, quiet: starred.filter { !leaving.contains($0.rowId) })
    }

    /// The ids of the sheet's rows the rider starred.
    public static func starredRows(_ favorites: [FavoriteBusLine], _ buses: StationBuses) -> Set<String> {
        Set(followed(favorites, buses).map(\.rowId))
    }

    /// The lines among route details' rows that are starred at more than one stop: their rows name the stop, being
    /// otherwise the same but for the time.
    public static func linesAtSeveralStops(next: [BoardRow], quiet: [FavoriteBusLine]) -> Set<String> {
        let counts = Dictionary((next.map(\.line.id) + quiet.map(\.id)).map { ($0, 1) }, uniquingKeysWith: +)
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    /// Adds the row's line at its stop to the station's starred ones, last, or removes it when it's there. The line's star
    /// at another stop stays.
    public static func toggle(_ favorites: [FavoriteBusLine], row: BoardRow, in buses: StationBuses) -> [FavoriteBusLine] {
        let line = row.line
        // A star without a stop keeps the one it's followed at now, rather than moving onto the new one's later
        let starred = zip(favorites, followed(favorites, buses)).map { $0.id == line.id ? $1 : $0 }
        let others = starred.filter { $0.rowId != row.id }
        if others.count < starred.count { return others }
        return starred + [
            FavoriteBusLine(
                id: line.id, line: line.line, destination: line.destination, color: line.color, stopCode: line.stopCode,
                stopName: row.stop?.name)
        ]
    }

    /// The time to ask the server for: the train's arrival, or nil when buses then aren't worth asking about.
    public static func askTime(arrival: Date, now: Date) -> Date? {
        let ahead = arrival.timeIntervalSince(now)
        return ahead < -pastLimit || ahead > horizon ? nil : arrival
    }

    /// A destination without its drop-off suffix; the name as it was when that's all it is. The server cleans them too
    /// (apps/api `busDestination`); this keeps the names short against a server that doesn't yet.
    public static func destination(_ name: String) -> String {
        // Plain string work: this runs for every line on every keystroke, and a Regex took most of the list's time
        guard let slash = name.lastIndex(of: "/") else { return name }
        let suffix = name[name.index(after: slash)...].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard dropOffSuffixes.contains(suffix) else { return name }
        let cleaned = name[..<slash].replacing(/\s+$/, with: "")
        return cleaned.isEmpty ? name : String(cleaned)
    }

    /// A terminal's drop-off-only stop, which the MOT names after the terminal with "/הורדה" ("/Alight", "/Drop-Off", …):
    /// where a line ends, but noise for a rider reading where it goes. "/Metronit Alight" says more, and stays.
    private static let dropOffSuffixes: Set<String> = [
        "alight", "disembark", "dropoff", "drop off", "drop-off", "הורדה", "إنزال", "نزول", "تنزيل", "высадка",
    ]

    /// The starred lines, each with the stop it's followed at: one starred before the stop was kept gets the nearest it
    /// leaves from, and none while it doesn't leave.
    private static func followed(_ favorites: [FavoriteBusLine], _ buses: StationBuses) -> [FavoriteBusLine] {
        guard favorites.contains(where: { $0.stopCode == nil }) else { return favorites }
        // The stops come nearest first; one the server didn't list counts as the farthest
        let stopOrder = Dictionary(
            buses.stops.enumerated().map { ($1.code, $0) }, uniquingKeysWith: { first, _ in first })
        return favorites.map { favorite in
            guard favorite.stopCode == nil else { return favorite }
            var favorite = favorite
            favorite.stopCode = buses.departures.filter { $0.lineId == favorite.id }.map(\.stopCode)
                .min { (stopOrder[$0] ?? .max) < (stopOrder[$1] ?? .max) }
            favorite.stopName = buses.stops.first { $0.code == favorite.stopCode }?.name
            return favorite
        }
    }

    /// A row per line and stop, by departure. A row starts at the first departure the rider can walk to in time; a line they
    /// can't make at all still shows, rather than nothing.
    private static func rows(_ departures: [BusDeparture], _ buses: StationBuses) -> [BoardRow] {
        let start = buses.time
        var order: [String] = []
        var byLine: [String: [BusDeparture]] = [:]
        for departure in departures {
            let id = BoardRow.id(line: departure.lineId, stop: departure.stopCode)
            if byLine[id] == nil { order.append(id) }
            byLine[id, default: []].append(departure)
        }
        return order.compactMap { byLine[$0]?.sorted { $0.time < $1.time } }
            .map { departures in
                let stop = buses.stops.first { $0.code == departures[0].stopCode }
                let walk = Double(stop?.walkMinutes ?? 0) * 60_000
                let catchable = departures.filter { $0.time - start >= walk }
                var line = BusLine(catchable.isEmpty ? departures : catchable)
                line.destination = destination(line.destination)
                let minutes = max(0, Int(((line.departures[0].time - start) / 60_000).rounded(.down)))
                return BoardRow(line: line, stop: stop, minutes: minutes, isCatchable: !catchable.isEmpty)
            }
            // Two leaving the same minute keep the server's order
            .enumerated()
            .sorted { ($0.element.departure.time, $0.offset) < ($1.element.departure.time, $1.offset) }
            .map(\.element)
    }
}
