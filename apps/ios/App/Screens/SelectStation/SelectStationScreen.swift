import BetterRailKit
import BetterRailUI
import SwiftUI

/// `select-station.tsx` (`select-station-screen.tsx`): picks the planner's origin or destination by search, recents or
/// a favorite route, or (`selectionType: "via"`) another station to change trains at, from the ids route details passes.
struct SelectStationScreen: View {
    let params: SelectStationParams

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var searchTerm = ""
    /// Recents ranked by recency once, when the picker opens: a pick's new order shows next time (RN)
    @State private var recentRank: [String: Int]?
    @State private var replacingStationId: String?
    @State private var showsTrainStartInfo = false
    @State private var toasts = ToastPresenter()

    private enum Selection: String {
        case origin, destination, via
    }

    private var selection: Selection? { params.selectionType.flatMap(Selection.init) }

    var body: some View {
        let stations = environment.stations
        let allowed = allowedStations(stations)
        SelectStationContent(
            searchTerm: $searchTerm,
            results: allowed ?? StationSearch.bundled.search(searchTerm),
            isChangeStation: allowed != nil,
            recents: recents(stations),
            favorites: environment.favorites.routes.filter { stations[$0.originId] != nil && stations[$0.destinationId] != nil },
            showsFavorites: environment.recentSearches.entries.count > 1,
            showsThemeBackground: environment.settings.settings.showThemeBackground,
            autoFocus: environment.favorites.routes.count < 2,
            showsTrainStartInfo: hasTrainStart(allowed),
            replacingStationId: replacingStationId,
            badges: changeBadges,
            isSelected: { selection == .via && $0.id == params.currentStationId },
            onCancel: { dismiss() },
            onTrainStartInfo: { showsTrainStartInfo = true },
            onPickStation: pick,
            onPickRecent: pickRecent,
            onHideRecent: { try? environment.recentSearches.remove(stationId: $0.id) },
            onPickFavorite: pickFavorite,
            onRenameFavorite: { try? environment.favorites.rename(id: $0.id, label: $1) },
            onRemoveFavorite: { try? environment.favorites.remove(id: $0.id) },
            onReorderFavorites: {
                environment.telemetry.track("favorite_routes_reordered")
                try? environment.favorites.reorder($0)
            }
        )
        .measuresScreenHeight()
        .toolbar(.hidden, for: .navigationBar)
        .toastHost(toasts)
        .alert(Localized.string("routeDetails.trainStartsHereInfoTitle"), isPresented: $showsTrainStartInfo) {
            Button(Localized.string("common.ok")) {}
        } message: {
            Text(Localized.string("routeDetails.trainStartsHereInfo"))
        }
        .onAppear {
            if recentRank == nil { recentRank = Self.rank(environment.recentSearches.entries) }
        }
    }

    // MARK: Lists

    private func allowedStations(_ stations: Stations) -> [Station]? {
        guard let ids = params.stationIds else { return nil }
        return ids.split(separator: ",").compactMap { stations[String($0)] }
    }

    private func recents(_ stations: Stations) -> [Station] {
        let rank = recentRank ?? Self.rank(environment.recentSearches.entries)
        return environment.recentSearches.entries
            .sorted { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
            .prefix(6)
            // A station removed from the list can outlive its recent search
            .compactMap { stations[$0.id] }
    }

    private static func rank(_ entries: [RecentSearchEntry]) -> [String: Int] {
        let sorted = entries.sorted { $0.updatedAt > $1.updatedAt }
        return Dictionary(sorted.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func hasTrainStart(_ allowed: [Station]?) -> Bool {
        selection == .via && allowed?.contains { $0.id == params.trainStartId } == true
    }

    private func changeBadges(_ station: Station) -> [StationCard.Badge] {
        guard selection == .via else { return [] }
        var badges: [StationCard.Badge] = []
        if station.id == params.trainStartId {
            badges.append(
                .init(label: Localized.string("routeDetails.trainStartsHere"), systemImage: "star.fill", highlight: true))
        }
        let ids = { (text: String?) in Set((text ?? "").split(separator: ",").map(String.init)) }
        if ids(params.samePlatformIds).contains(station.id) {
            badges.append(.init(label: Localized.string("routeDetails.samePlatform"), systemImage: "checkmark"))
        } else if ids(params.acrossPlatformIds).contains(station.id) {
            badges.append(.init(label: Localized.string("routeDetails.acrossPlatform"), systemImage: "checkmark"))
        }
        return badges
    }

    // MARK: Picks

    private func pick(_ station: Station) {
        switch selection {
        case .origin, .destination:
            setStation(station.id)
            dismiss()
        case .via:
            Task { await pickChangeStation(station.id) }
        case nil:
            dismiss()
        }
    }

    private func pickRecent(_ station: Station) {
        environment.telemetry.track("recent_station_selected")
        setStation(station.id)
        dismiss()
    }

    private func pickFavorite(_ route: FavoriteRoute) {
        environment.telemetry.track("favorite_route_selected")
        try? environment.settings.setRoutePlan(RoutePlan(originId: route.originId, destinationId: route.destinationId))
        dismiss()
    }

    /// Saves the recent search and sets the planner's origin, or its destination for any other type (RN's recents)
    private func setStation(_ stationId: String) {
        try? environment.recentSearches.save(stationId: stationId)
        var plan = environment.settings.routePlan
        if selection == .origin { plan.originId = stationId } else { plan.destinationId = stationId }
        try? environment.settings.setRoutePlan(plan)
    }

    // MARK: Change station

    /// Re-plans route details' route through the station; stays open with a message when no route goes that way
    private func pickChangeStation(_ stationId: String) async {
        guard replacingStationId == nil else { return }
        guard stationId != params.currentStationId else {
            dismiss()
            return
        }
        replacingStationId = stationId
        let result = await ChangeStationSwap.swap(to: stationId, environment: environment)
        replacingStationId = nil
        // Closed or covered by another screen mid-search
        guard router.top == .selectStation(params) else { return }
        switch result {
        case .replaced: dismiss()
        case .noRoute: toasts.show(Localized.string("routeDetails.noRouteViaStation"), preset: .error)
        // A failed search isn't the same as no route: the station is worth trying again
        case .failed: toasts.show(Localized.string("routeDetails.changeStationSearchFailed"), preset: .error)
        }
    }
}
