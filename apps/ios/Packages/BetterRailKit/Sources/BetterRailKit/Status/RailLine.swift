import Foundation

/// A line of the Israel Railways catalogue (`rail-lines.ts`). Israel Railways publishes no line numbering, so the id
/// and the badge number RN's catalogue carries are internal: a rider sees a line by its name and its colour only.
public struct RailLine: Sendable, Hashable, Identifiable {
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
/// (`apps/api/src/status/lines.ts`). The table is generated into `Generated/RailLines.swift`.
public enum RailLines {
    /// The lines' ids, in catalogue order (`RAIL_LINE_IDS`)
    public static let ids: [String] = all.map(\.id)

    private static let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// `getRailLine`
    public static func line(_ id: String) -> RailLine? { byId[id] }
}
