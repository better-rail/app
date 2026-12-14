import BetterRailKit
import Foundation

/// Today's and tomorrow's trains between two stations, through the kit's timetable API.
@MainActor
final class RouteViewModel: ObservableObject {
  let origin: Station
  let destination: Station
  private var lastRequest: Date?

  @Published var trains: [RouteItem] = [] {
    didSet { nextTrain = getNextTrain() }
  }
  @Published var loading = false
  @Published var errorMessage: String?
  @Published var nextTrain: RouteItem?

  init(origin: Station, destination: Station) {
    self.origin = origin
    self.destination = destination
    fetchRoute()
  }

  private func fetchRoute(overrideIfError: Bool = true) {
    loading = true
    let originId = origin.id
    let destinationId = destination.id

    Task {
      let now = Date.now
      let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
      async let todayRoutes = Self.fetch(originId: originId, destinationId: destinationId, date: now)
      async let tomorrowRoutes = Self.fetch(originId: originId, destinationId: destinationId, date: tomorrow)
      let results = (today: await todayRoutes, tomorrow: await tomorrowRoutes)

      loading = false
      switch results {
      case (.success(let today), .success(let tomorrow)):
        errorMessage = nil
        lastRequest = Date()
        var seen = Set<String>()
        trains = RouteList.withoutSlowerAlternatives((today + tomorrow).filter { seen.insert($0.id).inserted })
      case (.failure(let error), _), (_, .failure(let error)):
        if overrideIfError { errorMessage = Self.message(for: error) }
      }
    }
  }

  private nonisolated static func fetch(originId: String, destinationId: String, date: Date) async -> Result<
    [RouteItem], APIError
  > {
    let api = RouteAPI(client: APIClient(), stations: WatchLocale.stations)
    let (day, hour) = RouteSearch.apiDateAndHour(date)
    do {
      return .success(try await api.getRoutes(originId: originId, destinationId: destinationId, date: day, hour: hour))
    } catch {
      return .failure(error)
    }
  }

  private static func message(for error: APIError) -> String {
    if case .transport(let underlying) = error { return underlying.localizedDescription }
    return String(localized: "Something went wrong.")
  }

  /// Check if enough time has passed since the last API call, and issue a new request if it did.
  ///
  /// Since the app can stay in memory for long periods, the schedule needs a refresh from time to time.
  func shouldRefetchRoutes(timeSinceLastRequest: Double = 30) {
    if let lastRequest {
      if errorMessage != nil || Date.now.timeIntervalSince(lastRequest) > timeSinceLastRequest {
        fetchRoute(overrideIfError: false)
      }
    } else {
      fetchRoute(overrideIfError: false)
    }
  }

  func refreshNextTrainState() {
    nextTrain = getNextTrain()
    if loading { return }
    shouldRefetchRoutes()
  }

  private func getNextTrain() -> RouteItem? {
    trains.first { $0.departureTime.addingTimeInterval(TimeInterval($0.delay + 1) * 60) >= Date.now }
  }
}
