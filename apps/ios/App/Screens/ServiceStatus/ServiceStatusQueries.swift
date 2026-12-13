import BetterRailKit
import Foundation

/// The Service Status queries (`use-service-status.ts`, `use-station-info.ts`), shared by every screen that shows
/// them so they read one cache entry.
extension AppEnvironment {
    /// The live status; `background` for the planner's icon and banner, which only glance at it
    func observeServiceStatus(background: Bool = false) async -> QueryObservation<ServiceStatusSnapshot> {
        let api = ServiceStatusAPI(client: api)
        let simulate = Self.simulatesServiceStatus
        return await queryClient.observe(ServiceStatusKey(), options: .serviceStatus(background: background)) {
            if simulate { return SimulatedServiceStatus.snapshot() }
            return try await api.getServiceStatus()
        }
    }

    func refetchServiceStatus() async {
        await queryClient.invalidate(ServiceStatusKey.self) { _ in true }
    }

    /// The station's page from Israel Railways in the app's language; nil when there's none to show
    func observeStationInfo(_ stationId: String) async -> QueryObservation<StationInfo?> {
        let api = ServiceStatusAPI(client: api)
        let key = StationInfoKey(stationId: stationId, locale: language)
        return await queryClient.observe(key, options: .stationInfo) {
            try await api.getStationInfo(stationId: key.stationId, locale: key.locale)
        }
    }

    /// The station's next trains, every half minute while its card is up
    func observeStationDepartures(_ stationId: String) async -> QueryObservation<StationDepartures?> {
        let api = ServiceStatusAPI(client: api)
        let simulate = Self.simulatesServiceStatus
        return await queryClient.observe(StationDeparturesKey(stationId: stationId), options: .stationDepartures) {
            if simulate { return SimulatedServiceStatus.departures(stationId: stationId) }
            return try await api.getDepartures(stationId: stationId)
        }
    }

    /// The rider's lines, from the route being planned and the favourites (`userLineIds(userRoutes(…))`)
    var userRoutes: [UserRoute] {
        RailLines.userRoutes(
            plannedOriginId: settings.routePlan.originId, plannedDestinationId: settings.routePlan.destinationId,
            favorites: favorites.routes.map { (originId: $0.originId, destinationId: $0.destinationId) })
    }
}

extension QueryState {
    /// RN's `isError`: the last fetch failed
    var isError: Bool { error != nil }
}
