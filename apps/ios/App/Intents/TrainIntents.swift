import AppIntents
import BetterRailActivity
import BetterRailKit
import Foundation
import UIKit

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetTrainTimesIntent: PredictableIntent {
    static let title: LocalizedStringResource = "Get Train Times"
    static let description = IntentDescription(
        """
        Gets the next Israel Railways trains between two stations, with each train's departure and arrival times, \
        platform, delay and number of changes.
        """,
        searchKeywords: ["next train", "timetable", "schedule", "departures", "platform", "delay", "late", "rail"]
    )

    @Parameter(title: "From", description: "The station the person boards at")
    var origin: StationEntity

    @Parameter(title: "To", description: "The station the person is going to")
    var destination: StationEntity

    @Parameter(
        title: "Leaving After",
        description: "The earliest departure to include, such as 18:00 today. Leave empty for trains leaving from now on."
    )
    var after: Date?

    @Dependency private var environment: AppEnvironment

    static var parameterSummary: some ParameterSummary {
        Summary("Get trains from \(\.$origin) to \(\.$destination)") { \.$after }
    }

    /// How the system words the suggestions it makes from donated searches (`RouteIntentDonation`)
    static var predictionConfiguration: some IntentPredictionConfiguration {
        IntentPrediction(parameters: (\.$origin, \.$destination)) { origin, destination in
            DisplayRepresentation(title: "Trains from \(origin.name) to \(destination.name)")
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[TrainTripEntity]> & ProvidesDialog & ShowsSnippetView {
        let requested = after ?? .now
        let trips = try await TrainSchedule(environment: environment).next(
            from: origin, to: destination, after: requested
        )
        return .result(
            value: trips, dialog: TrainDialog.next(trips, from: origin, to: destination, requested: requested),
            view: TrainTimesSnippet(trips: trips)
        )
    }
}

/// The App Shortcut for saved routes, which also serves Siri languages without Siri AI (Hebrew). Not a tool: Siri AI
/// reads a saved route's stations and uses Get Train Times.
@available(iOS 27.3, *)
struct SavedRouteTrainTimesIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Train on Saved Route"
    static let description = IntentDescription("Gets the next trains on one of the person's saved routes.")

    @Parameter(title: "Route", requestValueDialog: "Which route?")
    var route: SavedRouteEntity

    @Dependency private var environment: AppEnvironment

    static var parameterSummary: some ParameterSummary {
        Summary("Get the next trains on \(\.$route)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[TrainTripEntity]> & ProvidesDialog & ShowsSnippetView {
        let trips = try await TrainSchedule(environment: environment).next(
            from: route.origin, to: route.destination, after: .now
        )
        return .result(
            value: trips, dialog: TrainDialog.next(trips, from: route.origin, to: route.destination, requested: .now),
            view: TrainTimesSnippet(trips: trips)
        )
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct StartRideIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Track Train Ride"
    static let description = IntentDescription(
        """
        Starts tracking a train ride in a Live Activity on the Lock Screen and in the Dynamic Island, with delays, \
        platform changes and the stops left until arrival. Only one ride is tracked at a time.
        """,
        searchKeywords: ["start ride", "live activity", "on the train", "catching a train", "follow my train"]
    )

    /// The ride lives in the app's process, and ActivityKit only starts activities for the app itself
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    /// Siri AI's runs can be refused a background start (ActivityKit "visibility"), so the app may need to open
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @Parameter(title: "Train", description: "The train to track, from the Get Train Times tool")
    var trip: TrainTripEntity

    @Dependency private var environment: AppEnvironment

    static var parameterSummary: some ParameterSummary {
        Summary("Track \(\.$trip)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<TrainTripEntity> & ProvidesDialog {
        do {
            try await start(trip.route)
        } catch TrainIntentError.needsForeground {
            guard systemContext.currentMode.canContinueInForeground else { throw TrainIntentError.needsForeground }
            try await continueInForeground("Open Better Rail to start tracking the ride?", alwaysConfirm: false)
            try await start(trip.route)
        }
        return .result(value: trip, dialog: TrainDialog.tracking(trip))
    }

    @MainActor private func start(_ route: RouteItem) async throws(TrainIntentError) {
        // A cold launch for Siri loads the stores in the background; the ride's state must be read first
        await environment.liveRide.load()
        await environment.settings.load()
        let ride = environment.ride
        guard ride.canRunLiveActivities else { throw .liveActivitiesUnavailable }
        guard environment.liveActivities.authorization.areActivitiesEnabled else { throw .liveActivitiesOff }
        guard !route.isCancelled else { throw .tripCancelled }
        guard NextDepartures.expectedArrival(route) > .now else { throw .tripOver }
        if let current = ride.route {
            if RouteItem.isSameRoute(current, route) { return }
            let name = current.trains.last.flatMap {
                environment.stations[$0.destinationStationId]?.shortName(in: environment.settings.language)
            }
            throw .rideInProgress(destination: name ?? "")
        }
        // iOS refuses a Live Activity the app requests from the background, so then the server starts it by push
        guard UIApplication.shared.applicationState == .active else {
            try await pushStart(route)
            return
        }
        do {
            try await ride.startAndWait(route)
        } catch {
            throw TrainIntentError(error)
        }
    }

    @MainActor private func pushStart(_ route: RouteItem) async throws(TrainIntentError) {
        guard let first = route.trains.first, let last = route.trains.last else { throw .tripOver }
        let generation = environment.liveRide.storage.generation
        let started: AutoStartedRide
        do {
            // Siri gives a background intent about 30 s; leave room to continue in the foreground after a failure
            started = try await environment.liveActivities.pushStartRide(
                departureDate: route.departureTimeString, originId: first.originStationId,
                destinationId: last.destinationStationId, trains: route.trainNumbers,
                viaStationId: route.viaStationId.flatMap { Int($0) }, locale: environment.settings.language.rawValue,
                budget: 18
            )
        } catch {
            switch error {
            case .noResponse: throw .offline
            case .activitiesDisabled: throw .liveActivitiesOff
            // No push-to-start token yet, or the server couldn't start it: open the app and start it there
            default: throw .needsForeground
            }
        }
        // The activity is on screen and registered; the ride only counts once the app stores it
        guard await environment.adoptPushStartedRide(rideId: started.rideId, route: route, generation: generation) else {
            throw .rideNotStarted(code: "adopt")
        }
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct EndRideIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Tracking Train Ride"
    static let description = IntentDescription(
        "Stops tracking the current train ride, ending its Live Activity and arrival alarm.",
        searchKeywords: ["end ride", "stop ride", "got off the train", "arrived"]
    )

    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Dependency private var environment: AppEnvironment

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await environment.liveRide.load()
        guard let id = environment.ride.id else { throw TrainIntentError.noRide }
        await environment.ride.stop(rideId: id)
        return .result(dialog: "Stopped tracking your ride.")
    }
}

enum TrainIntentError: Error, CustomLocalizedStringResourceConvertible {
    case liveActivitiesUnavailable
    case liveActivitiesOff
    /// iOS only starts the Live Activity with the app open
    case needsForeground
    case offline
    case tripOver
    case tripCancelled
    /// The timetable didn't answer
    case timetableUnavailable
    case rideInProgress(destination: String)
    /// `code`: why, shown in Debug builds only
    case rideNotStarted(code: String)
    case noRide

    init(_ error: LiveActivityStartError) {
        switch error {
        case .activitiesDisabled: self = .liveActivitiesOff
        case .activityRequest(let reason) where reason.contains("visibility"): self = .needsForeground
        case .noResponse: self = .offline
        default: self = .rideNotStarted(code: String(describing: error))
        }
    }

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .liveActivitiesUnavailable:
            "Live Activities aren't available on this device, so the ride can't be tracked."
        case .liveActivitiesOff:
            "Live Activities are off for Better Rail. Turn them on in Settings › Better Rail › Live Activities, then try again."
        case .needsForeground:
            "Open Better Rail to start tracking this ride."
        case .offline:
            "Better Rail couldn't reach its server to start tracking. Check your internet connection and try again."
        case .tripCancelled:
            "That train is cancelled. Get the train times again and choose another train."
        case .timetableUnavailable:
            "Israel Railways' timetable isn't answering right now. Try again in a minute."
        case .tripOver:
            "That train already arrived. Get the train times again and choose a later train."
        case .rideInProgress(let destination):
            "A ride to \(destination) is already being tracked. Stop tracking it before starting another."
        case .rideNotStarted(let code):
            #if DEBUG
                "Better Rail couldn't start tracking this ride. Try again, or start it from the train's page in the app. (\(code))"
            #else
                "Better Rail couldn't start tracking this ride. Try again, or start it from the train's page in the app."
            #endif
        case .noRide:
            "No train ride is being tracked."
        }
    }
}

/// iOS 27's error categories, so Siri presents each failure as what it is
@available(iOS 27.3, *)
extension TrainIntentError: CustomAppIntentErrorConvertible {
    var appIntentError: AppIntentError {
        switch self {
        case .liveActivitiesOff, .liveActivitiesUnavailable:
            AppIntentError(predefinedError: .Unrecoverable.featureCurrentlyRestricted, description: localizedStringResource)
        case .offline, .timetableUnavailable:
            AppIntentError(predefinedError: .Unrecoverable.networkFailure, description: localizedStringResource)
        default:
            AppIntentError(description: localizedStringResource)
        }
    }
}

enum TrainDialog {
    /// Names the stations, so the person can tell which route Siri picked (e.g. for "home")
    @available(iOS 27.3, *)
    static func next(
        _ trips: [TrainTripEntity], from origin: StationEntity, to destination: StationEntity, requested: Date
    ) -> IntentDialog {
        let from = origin.name
        let to = destination.name
        guard !trips.isEmpty else { return "There are no trains from \(from) to \(to) in the next few days." }
        guard let trip = trips.first(where: { !$0.isCancelled }) else {
            return "The next trains from \(from) to \(to) are cancelled."
        }
        let calendar = IsraelTime.calendar
        let time = ClockFormat.time(trip.departure, use12Hour: false)
        if !calendar.isDate(trip.departure, inSameDayAs: .now) {
            var weekday = Date.FormatStyle().weekday(.wide)
            weekday.timeZone = calendar.timeZone
            let day = trip.departure.formatted(weekday)
            // "No more today" only when today was asked about and its trains ran out
            return calendar.isDate(requested, inSameDayAs: .now)
                ? "There are no more trains today from \(from) to \(to). The next one leaves on \(day) at \(time)."
                : "The next train from \(from) to \(to) leaves on \(day) at \(time)."
        }
        switch (trip.platform, trip.delayMinutes) {
        case (0, 0):
            return "The next train from \(from) to \(to) leaves at \(time)."
        case (0, let delay):
            return "The next train from \(from) to \(to) leaves at \(time), running \(delay) min late."
        case (let platform, 0):
            return "The next train from \(from) to \(to) leaves at \(time) from platform \(platform)."
        case (let platform, let delay):
            return "The next train from \(from) to \(to) leaves at \(time) from platform \(platform), running \(delay) min late."
        }
    }

    /// No station names: Siri already said them when it got the train times
    @available(iOS 27.3, *)
    static func tracking(_ trip: TrainTripEntity) -> IntentDialog {
        let time = ClockFormat.time(trip.departure, use12Hour: false)
        return "Tracking your \(time) train."
    }
}
