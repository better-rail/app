import BetterRailKit
import Foundation
import Observation

/// Today's and tomorrow's trains between two stations, through the kit's timetable API. The owning view starts the
/// fetches (`refreshWhileActive`), so creating one is free.
@MainActor
@Observable
final class RouteViewModel {
  let origin: Station
  let destination: Station
  @ObservationIgnored private var lastRequest: Date?
  @ObservationIgnored private var hasRequested = false
  @ObservationIgnored private var inFlight = false

  private(set) var trains: [RouteItem] = []
  /// True until the first response, so the views show the skeleton rather than "no trains" before the first fetch
  private(set) var loading = true
  private(set) var errorMessage: String?

  init(origin: Station, destination: Station) {
    self.origin = origin
    self.destination = destination
  }

  private func fetchRoute() {
    // Only the first request's error replaces the schedule; later ones keep what's shown
    let overrideIfError = !hasRequested
    hasRequested = true
    inFlight = true
    loading = true
    let originId = origin.id
    let destinationId = destination.id

    Task {
      let now = Date.now
      let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
      async let todayRoutes = Self.fetch(originId: originId, destinationId: destinationId, date: now)
      async let tomorrowRoutes = Self.fetch(originId: originId, destinationId: destinationId, date: tomorrow)
      let results = (today: await todayRoutes, tomorrow: await tomorrowRoutes)

      inFlight = false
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

  /// Check if enough time has passed since the last API call, and issue a new request if it did. A request in flight
  /// is never doubled.
  ///
  /// Since the app can stay in memory for long periods, the schedule needs a refresh from time to time.
  func shouldRefetchRoutes(timeSinceLastRequest: Double = 30) {
    if inFlight { return }
    if let lastRequest, errorMessage == nil, Date.now.timeIntervalSince(lastRequest) <= timeSinceLastRequest { return }
    fetchRoute()
  }

  /// Fetches when stale, then checks again every minute until the calling task is cancelled.
  func refreshWhileActive() async {
    while !Task.isCancelled {
      shouldRefetchRoutes()
      try? await Task.sleep(for: .seconds(60))
    }
  }

  /// The first train that hasn't left by `date`, counting its delay and a minute's grace.
  func nextTrain(at date: Date) -> RouteItem? {
    trains.first { $0.departureTime.addingTimeInterval(TimeInterval($0.delay + 1) * 60) >= date }
  }
}
