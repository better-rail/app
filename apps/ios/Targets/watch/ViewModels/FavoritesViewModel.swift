import BetterRailKit
import Foundation
import Observation
import WatchConnectivity

/// The favorites the phone sends as the WatchConnectivity application context, kept in the App Group for the
/// complications. A reorder on the watch goes back to the phone as user info.
@MainActor
@Observable
final class FavoritesViewModel: NSObject {
  private(set) var routes: [WatchRoute]
  @ObservationIgnored private let session: WCSession

  init(session: WCSession = .default) {
    self.session = session
    routes = WatchFavoritesStorage.load()
    super.init()
    session.delegate = self
    session.activate()
  }

  func updateFavoriteRoutes(_ favorites: [FavoriteRoute]) {
    routes = favorites.compactMap(WatchRoute.init)
    WatchFavoritesStorage.save(routes)
  }

  /// Moves `ids` so they sit before `beforeId`, or at the end when nil, and queues the new order for the iPhone app.
  func moveRoutes(ids: [String], before beforeId: String?) {
    let moving = routes.filter { ids.contains($0.id) }
    var remaining = routes.filter { !ids.contains($0.id) }
    let index = beforeId.flatMap { id in remaining.firstIndex { $0.id == id } } ?? remaining.count
    remaining.insert(contentsOf: moving, at: index)
    routes = remaining
    WatchFavoritesStorage.save(routes)
    session.transferUserInfo([WatchFavorites.favoritesOrderKey: routes.map(\.id)])
  }
}

extension FavoritesViewModel: WCSessionDelegate {
  nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    received(session.receivedApplicationContext)
  }

  nonisolated func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?
  ) {
    received(session.receivedApplicationContext)
  }

  // The context isn't Sendable, so it's parsed before hopping to the main actor
  private nonisolated func received(_ context: [String: Any]) {
    let favorites = WatchFavorites.routes(fromApplicationContext: context, stations: WatchLocale.stations)
    Task { @MainActor in self.updateFavoriteRoutes(favorites) }
  }
}
