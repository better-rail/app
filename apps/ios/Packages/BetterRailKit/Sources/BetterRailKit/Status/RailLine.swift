import Foundation

/// A line of the Israel Railways catalogue (`rail-lines.ts`). Israel Railways publishes no line numbering, so the id
/// and the badge number RN's catalogue carries are internal: a rider sees a line by its name and its colour only.
public struct RailLine: Sendable, Hashable, Identifiable, Decodable {
    /// The catalogue id the server's status and the service patterns go by. Never shown.
    public var id: String
    /// "#RRGGBB"
    public var color: String
    /// The colour text takes on `color`, "#RRGGBB"
    public var textColor: String
    /// The line's two ends, in every language
    public var name: StatusText
    /// The corridor, first terminus to last, as "3700"-style station ids
    public var stationIds: [String]

    public func name(in language: AppLanguage) -> String { name.text(in: language) }

    public func calls(at stationId: String) -> Bool { stationIds.contains(stationId) }
}

/// The line catalogue shown on the Service Status screens. The server groups live trains with the same catalogue
/// (`apps/api/src/status/lines.ts`). It is the one in use (`RailCatalogue.current`): the catalogue the app shipped
/// with, or a newer one it downloaded.
public enum RailLines {
    /// The line catalogue, in its order (`rail-lines.ts`)
    public static var all: [RailLine] { RailCatalogue.current.lines.lines }

    /// The lines' ids, in catalogue order (`RAIL_LINE_IDS`)
    public static var ids: [String] { all.map(\.id) }

    /// `getRailLine`
    public static func line(_ id: String) -> RailLine? { RailCatalogue.current.lines.line(id) }

    /// The line an id stands for today: itself, or the line that took over once it was retired
    public static func lineInForce(_ id: String) -> RailLine? { RailCatalogue.current.lines.lineInForce(id) }
}
