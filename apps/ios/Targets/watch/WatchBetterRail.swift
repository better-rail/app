import BetterRailUI
import SwiftUI

@main
struct WatchBetterRail: App {
  @StateObject private var favorites = FavoritesViewModel()
  @State private var criticalAlerts = CriticalAlertsViewModel()

  init() {
    // Heebo, from BetterRailUI's bundle
    BetterRailFonts.register()
  }

  var body: some Scene {
    WindowGroup {
      MainView(favorites: favorites)
        .environment(\.criticalAlertsModel, criticalAlerts)
    }
  }
}
