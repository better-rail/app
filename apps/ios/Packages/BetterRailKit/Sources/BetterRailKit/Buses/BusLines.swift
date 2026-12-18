import Foundation

/// A line's departures from the station's stops, as the buses sheet lists it.
public struct BusLine: Sendable, Hashable, Identifiable {
    /// `BusDeparture.lineId`
    public var id: String
    public var line: String
    public var `operator`: String?
    /// The operator's brand colour, "#RRGGBB"; nil when unknown, and for a saved line without departures
    public var color: String?
    public var destination: String
    /// The stop its departures leave from; empty for a saved line without one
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
        let sorted = departures.sorted { $0.time < $1.time }
        let first = sorted[0]
        self.init(
            id: first.lineId, line: first.line, operator: first.operator, color: first.color,
            destination: first.destination, stopCode: first.stopCode, departures: sorted)
    }
}

/// One of the rider's lines in route details: only its number and next departure.
public struct BusChip: Sendable, Hashable, Identifiable {
    public var id: String
    public var line: String
    /// The operator's brand colour, "#RRGGBB"
    public var color: String?
    public var time: Date
    public var live: Bool

    public init(id: String, line: String, color: String? = nil, time: Date, live: Bool = false) {
        self.id = id
        self.line = line
        self.color = color
        self.time = time
        self.live = live
    }
}

/// What route details shows under the destination station.
public enum InlineBuses: Sendable, Hashable {
    /// Nothing to show: still loading, failed, or the server lists no bus around then
    case hidden
    /// Buses leave, and the rider hasn't chosen lines yet: asks them to, rather than listing every line
    case prompt
    case lines([BusChip])
    /// Buses leave in the window, but none of the rider's lines
    case noDepartures
}

/// Grouping the server's departures into lines, and the rider's own lines among them. The Android app has the same
/// logic in `data/buses/BusLines.kt`.
public enum BusLines {
    /// How many of the rider's lines route details lists, two to a row
    public static let inlineLimit = 6
    /// A train that arrived longer ago than this has no buses worth showing
    public static let pastLimit: TimeInterval = 30 * 60
    /// The server has nothing further ahead than this
    public static let horizon: TimeInterval = 24 * 60 * 60

    /// Each stop with a departure, in the server's order (nearest first), and its lines by their next departure.
    public static func stopSections(_ buses: StationBuses) -> [(stop: BusStop, lines: [BusLine])] {
        buses.stops.compactMap { stop in
            let lines = lines(of: buses.departures.filter { $0.stopCode == stop.code })
            return lines.isEmpty ? nil : (stop, lines)
        }
    }

    /// The rider's saved lines: the ones leaving in the window by their next departure, then the rest in the order
    /// saved, without departures. A line that calls at several of the station's stops is listed from the nearest one:
    /// the same bus passes them a minute apart, and would otherwise count as two departures.
    public static func myLines(_ buses: StationBuses?, saved: [SavedBusLine]) -> [BusLine] {
        let savedOrder = Dictionary(saved.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let stopOrder = Dictionary(
            (buses?.stops ?? []).enumerated().map { ($1.code, $0) }, uniquingKeysWith: { first, _ in first })
        var byLine: [String: [BusDeparture]] = [:]
        for departure in buses?.departures ?? [] where savedOrder[departure.lineId] != nil {
            byLine[departure.lineId, default: []].append(departure)
        }
        let running = byLine.values.map { departures in
            // The stops come nearest first; one the server didn't list counts as the farthest
            let nearest = departures.map(\.stopCode).min { (stopOrder[$0] ?? .max) < (stopOrder[$1] ?? .max) }
            return BusLine(departures.filter { $0.stopCode == nearest })
        }
        // Two lines leaving the same minute keep the order the rider saved them in
        .sorted { ($0.departures[0].time, savedOrder[$0.id] ?? 0) < ($1.departures[0].time, savedOrder[$1.id] ?? 0) }
        let idle = saved.filter { byLine[$0.id] == nil }.map {
            BusLine(id: $0.id, line: $0.line, destination: $0.destination, stopCode: "", departures: [])
        }
        return running + idle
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

    /// Removes the line when it's saved, else adds it at the end.
    public static func toggle(_ saved: [SavedBusLine], line: BusLine) -> [SavedBusLine] {
        if saved.contains(where: { $0.id == line.id }) { return saved.filter { $0.id != line.id } }
        return saved + [SavedBusLine(id: line.id, line: line.line, destination: line.destination)]
    }

    /// The time to ask the server for: the train's arrival, or nil when buses then aren't worth asking about.
    public static func askTime(arrival: Date, now: Date) -> Date? {
        let ahead = arrival.timeIntervalSince(now)
        return ahead < -pastLimit || ahead > horizon ? nil : arrival
    }

    public static func inline(_ buses: StationBuses?, saved: [SavedBusLine]) -> InlineBuses {
        // An empty answer says nothing about the rider's lines: the server has no times that far ahead
        guard let buses, !buses.departures.isEmpty else { return .hidden }
        if saved.isEmpty { return .prompt }
        let chips = myLines(buses, saved: saved).prefix(inlineLimit).compactMap { line in
            line.departures.first.map {
                BusChip(id: line.id, line: line.line, color: line.color, time: $0.date, live: $0.live)
            }
        }
        return chips.isEmpty ? .noDepartures : .lines(chips)
    }

    /// The departures as lines, ordered by each line's next departure, in the order the server listed them on a tie
    private static func lines(of departures: [BusDeparture]) -> [BusLine] {
        var order: [String] = []
        var byLine: [String: [BusDeparture]] = [:]
        for departure in departures {
            if byLine[departure.lineId] == nil { order.append(departure.lineId) }
            byLine[departure.lineId, default: []].append(departure)
        }
        return order.compactMap { byLine[$0].map(BusLine.init) }
            .enumerated()
            .sorted { ($0.element.departures[0].time, $0.offset) < ($1.element.departures[0].time, $1.offset) }
            .map(\.element)
    }
}
