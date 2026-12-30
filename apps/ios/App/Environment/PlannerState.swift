import BetterRailKit
import Foundation
import Observation

/// The planner's date and date type, in memory as in RN's route plan store. Its stations live in `SettingsStore`.
@MainActor
@Observable
final class PlannerState {
    private var time = PlannerTime(now: .now)
    /// The time searched ahead of Find Routes, and shown: the picked one, or a recent "now". Setting one that isn't
    /// ahead means "now", which keeps moving.
    var date: Date {
        get { time.date }
        set { time.pick(newValue, now: .now) }
    }
    var dateType = DateType.departure
    /// The prefetch's latest result, so the list it opens draws its rows in the first frame, as RN's `useQuery` reads
    /// the cache synchronously
    @ObservationIgnored var prefetchedSearch: (key: RouteSearchKey, result: RouteSearchResult)?
    /// The searches run ahead for "now": once "now" has moved on and its search is in, the earlier ones are let go
    @ObservationIgnored private var nowSearches: [RouteSearchKey] = []

    /// Searching at "now" rather than at a picked time
    var isNow: Bool { time.isNow }

    func ranAheadForNow(_ key: RouteSearchKey) {
        guard !nowSearches.contains(key) else { return }
        nowSearches.append(key)
        // Bounded: with no connection none of them comes in, and none is let go
        nowSearches.removeFirst(max(0, nowSearches.count - Self.maxNowSearches))
    }

    /// An hour of an idle planner's searches for "now"
    private static let maxNowSearches = 30

    /// With `key`'s search in: the searches of every "now" before it, which Find Routes never asks for again
    func passedNowSearches(before key: RouteSearchKey) -> [RouteSearchKey] {
        let passed = nowSearches.filter { $0.time != key.time }
        nowSearches.removeAll { $0.time != key.time }
        return passed
    }

    /// "Now" goes on while the planner is open, and a picked time that has come becomes it
    func followClock() { refresh(maxAge: PlannerTime.openAge) }

    /// The time for a search the rider asks for: never an old "now", whatever the app was doing since
    func searchTime() -> Date {
        refresh(maxAge: PlannerTime.searchAge)
        return time.date
    }

    private func refresh(maxAge: TimeInterval) {
        var next = time
        next.refresh(now: .now, maxAge: maxAge)
        // Only a change is one to whoever reads it
        if next != time { time = next }
    }

    func prefetched(originId: String, destinationId: String, time: Date) -> RouteSearchResult? {
        guard let prefetchedSearch,
            prefetchedSearch.key == RouteSearchKey(originId: originId, destinationId: destinationId, time: time)
        else { return nil }
        return prefetchedSearch.result
    }
}
