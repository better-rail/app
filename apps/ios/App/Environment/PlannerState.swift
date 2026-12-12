import BetterRailKit
import Foundation
import Observation

/// The planner's date and date type, in memory as in RN's route plan store. Its stations live in `SettingsStore`.
@MainActor
@Observable
final class PlannerState {
    var date = Date.now
    var dateType = DateType.departure
    /// The prefetch's latest result, so the list it opens draws its rows in the first frame, as RN's `useQuery` reads
    /// the cache synchronously
    @ObservationIgnored var prefetchedSearch: (key: RouteSearchKey, result: RouteSearchResult)?

    func prefetched(originId: String, destinationId: String, time: Date) -> RouteSearchResult? {
        guard let prefetchedSearch,
            prefetchedSearch.key == RouteSearchKey(originId: originId, destinationId: destinationId, time: time)
        else { return nil }
        return prefetchedSearch.result
    }
}
