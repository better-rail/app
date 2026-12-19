import AppIntents
import BetterRailKit

/// One departure between two stations, maybe with changes. Its id carries everything to fetch it again.
@available(iOS 27.3, *)
struct TrainTripEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Train"
    static let defaultQuery = TrainTripQuery()

    let id: String
    let route: RouteItem

    @Property(title: "From", description: "The station the person boards at")
    var origin: StationEntity

    @Property(title: "To", description: "The station the person gets off at")
    var destination: StationEntity

    @Property(title: "Departure", description: "When the train is scheduled to leave the From station, before delays")
    var departure: Date

    @Property(title: "Arrival", description: "When the trip is scheduled to reach the To station, before delays")
    var arrival: Date

    @Property(title: "Delay", description: "How many minutes late the train is running; 0 when on time")
    var delayMinutes: Int

    @Property(title: "Platform", description: "The platform the train leaves from at the From station; 0 when not yet known")
    var platform: Int

    @Property(title: "Changes", description: "How many times the person changes trains on the way; 0 for a direct train")
    var changes: Int

    @Property(title: "Train Number", description: "The number of the first train, as shown on station boards")
    var trainNumber: Int

    @Property(title: "Cancelled", description: "Whether the train is cancelled")
    var isCancelled: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(ClockFormat.time(departure, use12Hour: false)) → \(ClockFormat.time(arrival, use12Hour: false))",
            subtitle: platform > 0 ? "Platform \(platform)" : "\(origin.name) → \(destination.name)"
        )
    }

    init(_ route: RouteItem, origin: StationEntity, destination: StationEntity) {
        id = TripID(originId: origin.id, destinationId: destination.id, route: route).rawValue
        self.route = route
        self.origin = origin
        self.destination = destination
        departure = route.departureTime
        arrival = route.arrivalTime
        delayMinutes = route.trains.first?.departureDelay ?? route.delay
        platform = route.trains.first?.originPlatform ?? 0
        changes = max(route.trains.count - 1, 0)
        trainNumber = route.trains.first?.trainNumber ?? 0
        isCancelled = route.isCancelled
    }
}

/// `origin|destination|departure epoch|train numbers|change station`
struct TripID: Hashable {
    var originId: String
    var destinationId: String
    var departure: Date
    var trainNumbers: [Int]
    var viaStationId: String?

    init(originId: String, destinationId: String, route: RouteItem) {
        self.originId = originId
        self.destinationId = destinationId
        departure = route.departureTime
        trainNumbers = route.trainNumbers
        viaStationId = route.viaStationId
    }

    init?(_ rawValue: String) {
        let parts = rawValue.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, let epoch = TimeInterval(parts[2]) else { return nil }
        originId = parts[0]
        destinationId = parts[1]
        departure = Date(timeIntervalSince1970: epoch)
        trainNumbers = parts[3].split(separator: ",").compactMap { Int($0) }
        viaStationId = parts[4].isEmpty ? nil : parts[4]
    }

    var rawValue: String {
        let trains = trainNumbers.map(String.init).joined(separator: ",")
        return [originId, destinationId, String(Int(departure.timeIntervalSince1970)), trains, viaStationId ?? ""]
            .joined(separator: "|")
    }
}

@available(iOS 27.3, *)
struct TrainTripQuery: EntityQuery {
    @Dependency private var environment: AppEnvironment

    func entities(for identifiers: [String]) async throws -> [TrainTripEntity] {
        var trips: [TrainTripEntity] = []
        for id in identifiers.compactMap(TripID.init) {
            if let trip = try await TrainSchedule(environment: environment).trip(id) { trips.append(trip) }
        }
        return trips
    }
}

/// The intents' timetable lookups
@available(iOS 27.3, *)
struct TrainSchedule {
    let environment: AppEnvironment

    func next(from origin: StationEntity, to destination: StationEntity, after time: Date) async throws
        -> [TrainTripEntity]
    {
        let api = environment.routeAPI
        let routes: [RouteItem]
        do {
            routes = try await NextDepartures.find(after: time) { date, hour in
                try await api.getRoutes(originId: origin.id, destinationId: destination.id, date: date, hour: hour)
            }
        } catch {
            throw TrainIntentError.timetableUnavailable
        }
        return routes.map { TrainTripEntity($0, origin: origin, destination: destination) }
    }

    /// The trip with fresh data, or nil when its day no longer has it
    func trip(_ id: TripID) async throws -> TrainTripEntity? {
        let (api, stations, language) = await MainActor.run {
            (environment.routeAPI, environment.stations, environment.settings.language)
        }
        guard let origin = StationEntity(id: id.originId, stations: stations, language: language),
            let destination = StationEntity(id: id.destinationId, stations: stations, language: language)
        else { return nil }
        let (date, hour) = RouteSearch.apiDateAndHour(id.departure)
        let routes = try await api.getRoutes(
            originId: id.originId, destinationId: id.destinationId, date: date, hour: hour, viaStation: id.viaStationId
        )
        guard var route = routes.selectedRide(trainNumbers: id.trainNumbers) else { return nil }
        route.viaStationId = id.viaStationId
        return TrainTripEntity(route, origin: origin, destination: destination)
    }
}
