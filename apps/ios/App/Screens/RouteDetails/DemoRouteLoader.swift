#if DEBUG
import BetterRailKit
import BetterRailUI
import SwiftUI

/// Debug builds: route details opened without a route (the placeholder planner's link) loads a train from a real
/// search, read-only, so the screen can be checked before the route list lands. `-RouteDetailsDemo 680-2300-1` picks
/// the pair and how many upcoming routes to skip (Tel Aviv Savidor → Jerusalem by default). `-RouteDetailsDemoRide YES`
/// draws the train in progress as a live ride instead, without starting one.
struct DemoRouteLoader: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @State private var ride: (route: RouteItem, originId: String, destinationId: String)?

    var body: some View {
        if let ride {
            let progress = ride.route.rideProgress(at: .now, enabled: true)
            RouteDetailsView(
                route: ride.route, originId: ride.originId, destinationId: ride.destinationId, isRideOnThisRoute: true,
                stopStates: progress.stations
            ) {
                VStack(spacing: 0) {
                    // Sample cars on the ride's trains, since the API often has none yet
                    TrainInfoButton(hasWagonData: true) {
                        let trains = ride.route.trains.map { train in
                            var train = train
                            train.visaWagonData = VisaWagonData(
                                totalCars: 6, seats: 524,
                                wagons: (1...6).map { Wagon(id: $0, position: $0, handicapped: $0 == 4, bicycle: $0 == 2) })
                            return train
                        }
                        environment.navigationParams.setTrainInfo(trains, initialIndex: 0)
                        router.open(.trainInfo)
                    }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 18)
                        .padding(.bottom, Spacing[3])
                    LiveRidePanel(
                        progressText: Localized.string("ride.arrivingIn", progress.minutesLeft ?? 0),
                        alarmText: Localized.string("ride.alarmSetFor", "08:12"), isStarting: false, onStop: {}
                    ) {
                        ArrivalAlarmMenu(
                            alarm: ArrivalAlarm(rideId: "demo", alarmId: "demo", leadMinutes: 5, stops: []),
                            nextAlarmTime: "08:12",
                            stopOptions: ArrivalAlarmHelpers.stopOptions(
                                route: ride.route, chosen: nil, rang: [], now: .now),
                            stopTitle: { Stations.app.name(ride.route.trains[$0].destinationStationId, language) },
                            onLeadMinutes: { _ in }, onToggleStop: { _ in }, onTurnOff: {})
                    }
                }
            }
            .transparentOverPhotoBar()
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task { await load() }
        }
    }

    private func load() async {
        let defaults = UserDefaults.standard
        let parts = (defaults.string(forKey: "RouteDetailsDemo") ?? "3700-680").split(separator: "-")
        guard parts.count >= 2 else { return }
        let (originId, destinationId) = (String(parts[0]), String(parts[1]))
        let skip = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
        let riding = defaults.bool(forKey: "RouteDetailsDemoRide")
        let (date, hour) = RouteSearch.apiDateAndHour(.now.addingTimeInterval(riding ? -90 * 60 : -15 * 60))
        guard
            let routes = try? await environment.routeAPI.getRoutes(
                originId: originId, destinationId: destinationId, date: date, hour: hour, viaStation: nil)
        else { return }
        if riding {
            let current = routes.last { $0.departureTime < .now && $0.arrivalTime > .now } ?? routes.first
            if let current { ride = (current, originId, destinationId) }
            return
        }
        let upcoming = routes.filter { $0.arrivalTime > .now }
        guard let route = upcoming.dropFirst(skip).first ?? upcoming.first ?? routes.first else { return }
        environment.navigationParams.routeDetails = RouteDetailsParams(
            route: route, originId: originId, destinationId: destinationId)
    }
}
#endif
