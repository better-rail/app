import BetterRailKit
import Foundation

/// `delay-guard-helpers.ts` `openDelayGuardSheet`: the Delay Notifications sheet for the train the rider boards first
/// on the route
@MainActor
enum DelayGuardSheet {
    static func open(_ route: RouteItem, source: String, environment: AppEnvironment, router: Router) {
        guard let train = route.trains.first else { return }
        environment.telemetry.track("delay_guard_sheet_opened", ["source": source, "trainNumber": train.trainNumber])
        environment.navigationParams.delayGuardDraft = DelayGuardDraft(
            trainNumber: train.trainNumber, originStationId: String(train.originStationId),
            destinationStationId: String(train.destinationStationId),
            departureTime: departureFormatter.string(from: train.departureTime))
        router.open(.delayGuard)
    }

    /// The server watches the train by its "HH:mm" departure on Israel's clock
    private static let departureFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = IsraelTime.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}
