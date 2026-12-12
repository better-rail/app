import ActivityKit
import BetterRailActivity
import BetterRailKit
import SwiftUI
import WidgetKit

/// The Live Activity's pushed state read with the app's ride helpers (`RideHelpers.swift`, `RideProgress.swift`), so
/// its countdowns and progress match route details. The status, next station and delay are the server's, as pushed.
struct ActivityViewModel {
    let context: ActivityViewContext<BetterRailActivityAttributes>
    let route: RouteItem
    /// The train the state is about (the one ending at the station for `getOff`), or the route's first while that
    /// station isn't part of the route
    let train: Train
    private let now: Date

    init(context: ActivityViewContext<BetterRailActivityAttributes>, now: Date = .now) {
        self.context = context
        self.now = now
        route = context.attributes.route.routeItem(fallback: now)
        train =
            route.train(for: context.state) ?? route.trains.first
            ?? Train(
                trainNumber: 0, originStationId: 0, destinationStationId: 0, departureTime: now, departureTimeString: "",
                arrivalTime: now, arrivalTimeString: "", originPlatform: 0, destinationPlatform: 0)
    }

    var status: ActivityStatus { context.state.status }
    var isStale: Bool { context.isStale }
    var delay: Int { context.state.delay }
    var nextStationId: Int { context.state.nextStationId }

    var nextStop: String { WidgetEnvironment.stationName(nextStationId) }

    /// The platform to board from, preferring the server's over the one saved when the ride started (0 is unknown)
    var boardingPlatform: Int {
        if let platform = context.state.platform, platform > 0 { return platform }
        return train.originPlatform
    }

    /// Where the train ends its run (the activity keeps only each train's last route station)
    var lastTrainStop: String { WidgetEnvironment.stationName(train.routeStations.last?.stationId ?? train.destinationStationId) }

    /// The station the rider waits in during a change, else the train's destination
    var destination: String {
        WidgetEnvironment.stationName(status == .inExchange ? train.originStationId : train.destinationStationId)
    }

    var originStationName: String { WidgetEnvironment.stationName(train.originStationId) }
    var destinationStationName: String { WidgetEnvironment.stationName(train.destinationStationId) }
    var finalDestinationName: String {
        WidgetEnvironment.stationName(route.trains.last?.destinationStationId ?? train.destinationStationId)
    }

    /// The next stop's index on its train and the train's stop count; full once getting off
    var progress: (index: Int, total: Int) {
        let progress = route.stationProgress(nextStationId: nextStationId)
        if status == .getOff || status == .arrived { return (progress.total, progress.total) }
        return progress
    }

    var stopsLeft: Int { progress.total - progress.index }

    /// When the current state started, for the progress ring
    var statusStartDate: Date {
        route.statusStartDate(context.state, activityStartDate: context.attributes.activityStartDate, now: now)
            ?? context.attributes.activityStartDate
    }

    /// When the current state ends: the (delayed) departure while waiting, else the arrival
    var statusEndDate: Date { route.statusEndDate(context.state, now: now) ?? now }

    /// Minutes until `statusEndDate`, at least 1
    var minutesLeft: Int { max(1, RideProgress.minutesUntil(statusEndDate, now: now)) }

    /// When the arrival alarm rings next, while the rider isn't getting off already
    var alarmFireDate: Date? {
        guard status != .getOff, status != .arrived else { return nil }
        return ArrivalAlarmStore.appGroupStore.nextFireDate(after: now)
    }

    var tintColor: Color { delay >= 5 ? .purple : status.color }

    var isEnglish: Bool { WidgetEnvironment.language == .english }
    var isRTL: Bool { NSLocale.characterDirection(forLanguage: Locale.preferredLanguages.first ?? "") == .rightToLeft }
}

extension ActivityStatus {
    var color: Color {
        switch self {
        case .inTransit, .getOff, .arrived: Color(uiColor: .systemGreen)
        case .waitForTrain, .inExchange: Color(uiColor: .systemOrange)
        }
    }
}
