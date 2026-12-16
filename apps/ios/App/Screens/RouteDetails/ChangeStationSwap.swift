import BetterRailKit
import Foundation

/// Swaps route details' route for the one changing trains at another station (`pickChangeStation` in
/// `select-station-screen.tsx`, `replace-change-station.ts`). The change-station picker calls it; route details
/// warmed the cache with `RouteRepository.prefetchChangeStations` when it opened the picker.
@MainActor
enum ChangeStationSwap {
    enum Result {
        /// Route details now shows the route through the station: close the picker
        case replaced
        /// No route changes at this station (`routeDetails.noRouteViaStation`)
        case noRoute
        /// The search failed; worth trying again (`routeDetails.changeStationSearchFailed`)
        case failed
    }

    static func swap(to stationId: String, environment: AppEnvironment) async -> Result {
        let params = environment.navigationParams
        guard let details = params.routeDetails else { return .failed }
        let replacement: RouteItem?
        do {
            replacement = try await environment.routes.changeStationRoute(
                for: details.route, originId: details.originId, destinationId: details.destinationId,
                viaStationId: stationId)
        } catch {
            return .failed
        }
        guard var replacement else { return .noRoute }
        replacement.viaStationId = stationId
        // Unless route details moved on to another route meanwhile
        guard params.routeDetails == details else { return .replaced }
        params.routeDetails?.route = replacement
        return .replaced
    }
}
