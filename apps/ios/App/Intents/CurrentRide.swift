import AppIntents
import BetterRailKit
import Foundation

/// Where a tracked ride stands
@available(iOS 27.3, *)
enum RideStage: String, AppEnum {
    case waiting, onTrain, changing, arrived

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ride Stage"
    static let caseDisplayRepresentations: [RideStage: DisplayRepresentation] = [
        .waiting: DisplayRepresentation(title: "Waiting for the train", subtitle: "The person hasn't boarded yet"),
        .onTrain: DisplayRepresentation(title: "On the train", subtitle: "Riding toward the next stop"),
        .changing: DisplayRepresentation(title: "Changing trains", subtitle: "Waiting at a station for the next train"),
        .arrived: DisplayRepresentation(title: "Arrived", subtitle: "The ride reached its destination"),
    ]

    init(_ status: RideStatus) {
        switch status {
        case .waitForTrain, .loading, .stale: self = .waiting
        case .inTransit: self = .onTrain
        case .inExchange: self = .changing
        case .arrived: self = .arrived
        }
    }
}

/// The ride Better Rail is tracking, as it stands now
@available(iOS 27.3, *)
struct CurrentRideEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Current Ride"
    static let defaultQuery = CurrentRideQuery()

    let id: String

    @Property(title: "Stage", description: "Whether the person is waiting for the train, on it, changing trains, or has arrived")
    var stage: RideStage

    @Property(title: "From", description: "The station the ride started at")
    var origin: StationEntity

    @Property(title: "To", description: "The ride's destination")
    var destination: StationEntity

    @Property(
        title: "Next Stop",
        description: "The next station the train stops at; while waiting or changing, the station the person boards at"
    )
    var nextStop: StationEntity

    @Property(title: "Stops Left", description: "How many stops are left until the destination, change stations included")
    var stopsLeft: Int

    @Property(title: "Delay", description: "How many minutes late the ride is running at the next stop; 0 when on time")
    var delayMinutes: Int

    @Property(title: "Expected Arrival", description: "When the ride is expected to reach the destination, delays included")
    var expectedArrival: Date

    @Property(
        title: "Next Departure",
        description: "While waiting or changing trains, when the next train is expected to leave, delays included"
    )
    var nextDeparture: Date?

    @Property(
        title: "Next Platform",
        description: "While waiting or changing trains, the platform the next train leaves from; 0 when not known"
    )
    var nextPlatform: Int

    @Property(title: "Train", description: "The train ride being tracked")
    var trip: TrainTripEntity

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(origin.name) → \(destination.name)")
    }

    init?(route: RouteItem, stations: Stations, language: AppLanguage, now: Date = .now) {
        guard let first = route.trains.first, let last = route.trains.last,
            let origin = StationEntity(id: String(first.originStationId), stations: stations, language: language),
            let destination = StationEntity(
                id: String(last.destinationStationId), stations: stations, language: language)
        else { return nil }
        let state = route.rideProgress(at: now, enabled: true).state
        let nextTrain = route.train(atStation: state.nextStationId)
        id = route.id
        stage = RideStage(state.status)
        self.origin = origin
        self.destination = destination
        nextStop =
            StationEntity(id: String(state.nextStationId), stations: stations, language: language) ?? destination
        stopsLeft = route.stopsLeft(nextStationId: state.nextStationId, status: state.status)
        delayMinutes = state.delay
        expectedArrival = NextDepartures.expectedArrival(route)
        let boarding = stage == .waiting || stage == .changing
        nextDeparture = boarding ? nextTrain.map { $0.departureTime.addingTimeInterval(TimeInterval(state.delay) * 60) } : nil
        nextPlatform = boarding ? nextTrain?.originPlatform ?? 0 : 0
        trip = TrainTripEntity(route, origin: origin, destination: destination)
    }
}

@available(iOS 27.3, *)
struct CurrentRideQuery: EntityQuery {
    @Dependency private var environment: AppEnvironment

    func entities(for identifiers: [String]) async throws -> [CurrentRideEntity] {
        guard let ride = await CurrentRideLookup(environment: environment).current() else { return [] }
        return identifiers.contains(ride.id) ? [ride] : []
    }
}

/// The tracked ride, with fresh times when the timetable answers in time
@available(iOS 27.3, *)
struct CurrentRideLookup {
    let environment: AppEnvironment

    func current() async -> CurrentRideEntity? {
        await environment.liveRide.load()
        await environment.settings.load()
        guard var route = await environment.ride.route else { return nil }
        if let first = route.trains.first, let last = route.trains.last {
            let id = TripID(
                originId: String(first.originStationId), destinationId: String(last.destinationStationId), route: route)
            if let fresh = try? await TrainSchedule(environment: environment).trip(id)?.route {
                route = fresh
                await environment.ride.updateRoute(fresh)
            }
        }
        let (stations, language) = await MainActor.run { (environment.stations, environment.settings.language) }
        return CurrentRideEntity(route: route, stations: stations, language: language)
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetCurrentRideIntent {
    static let title: LocalizedStringResource = "Get Current Train Ride"
    static let description = IntentDescription(
        """
        Gets the train ride Better Rail is tracking: whether the person is waiting, on the train or changing trains, \
        the next stop, how many stops are left, the delay, and when they're expected to arrive.
        """,
        searchKeywords: ["where is my train", "am I late", "stops left", "arrival time", "ETA", "next stop"]
    )
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Dependency private var environment: AppEnvironment

    func perform() async throws -> some IntentResult & ReturnsValue<CurrentRideEntity> & ProvidesDialog {
        guard let ride = await CurrentRideLookup(environment: environment).current() else {
            throw TrainIntentError.noRide
        }
        return .result(value: ride, dialog: RideDialog.status(ride))
    }
}

@available(iOS 27.3, *)
enum RideDialog {
    static func status(_ ride: CurrentRideEntity) -> IntentDialog {
        let to = ride.destination.name
        let arrival = ClockFormat.time(ride.expectedArrival, use12Hour: false)
        let next = ride.nextStop.name
        let departure = ride.nextDeparture.map { ClockFormat.time($0, use12Hour: false) } ?? ""
        switch ride.stage {
        case .arrived:
            return "You've arrived at \(to)."
        case .onTrain where ride.delayMinutes > 0:
            return "You'll reach \(to) at \(arrival), \(ride.delayMinutes) min late. Next stop: \(next)."
        case .onTrain:
            return "You'll reach \(to) at \(arrival). Next stop: \(next)."
        case .changing where ride.nextPlatform > 0:
            return "Change trains at \(next). Your next train leaves at \(departure) from platform \(ride.nextPlatform)."
        case .changing:
            return "Change trains at \(next). Your next train leaves at \(departure)."
        case .waiting where ride.nextPlatform > 0:
            return "Your train to \(to) leaves at \(departure) from platform \(ride.nextPlatform). You'll arrive at \(arrival)."
        case .waiting:
            return "Your train to \(to) leaves at \(departure). You'll arrive at \(arrival)."
        }
    }
}
