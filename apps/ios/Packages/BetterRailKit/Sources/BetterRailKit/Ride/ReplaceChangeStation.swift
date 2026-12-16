import Foundation

/// The current route re-planned through another change station (`replace-change-station.ts`). The fetching and caching
/// belong to the query layer: search with `viaStation`, keep results for `staleTime`, and drop an empty one from the cache,
/// since a timetable can change.
public enum ReplaceChangeStation {
    public static let staleTime: TimeInterval = 60
    /// Roughly what fits on screen; each prefetch costs 2–3 rail API calls
    public static let maxPrefetch = 4

    /// From a search through the new station: the route boarding at the same time, else the first listed one boarding
    /// later.
    public static func replacement(in routes: [RouteItem], departureTime: Date) -> RouteItem? {
        routes.first { $0.departureTime == departureTime } ?? routes.first { $0.departureTime > departureTime }
    }
}
