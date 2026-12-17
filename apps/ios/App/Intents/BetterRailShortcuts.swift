import AppIntents
import BetterRailKit
import CoreSpotlight

/// Phrases for Siri without Siri AI, which matches only these (Hebrew, for now)
@available(iOS 27.3, *)
struct BetterRailShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SavedRouteTrainTimesIntent(),
            phrases: [
                "Next train in \(.applicationName)",
                "Next train \(\.$route) in \(.applicationName)",
                "When is the next train \(\.$route) in \(.applicationName)",
            ],
            shortTitle: "Next Train",
            systemImageName: "tram.fill"
        )
    }

    static let shortcutTileColor: ShortcutTileColor = .blue
}

/// Keeps Spotlight, which Siri searches, in step with the stations and saved routes. Updates run one after another,
/// so an older snapshot can't land after a newer one.
@available(iOS 27.3, *)
@MainActor
enum SiriIndex {
    private static var indexedLanguage: AppLanguage?
    private static var last: Task<Void, Never>?

    static func update(_ environment: AppEnvironment) {
        let language = environment.settings.language
        let stations = indexedLanguage == language
            ? [] : environment.stations.all.map { StationEntity($0, language: language) }
        let routes = SavedRouteQuery.all(environment)
        let previous = last
        last = Task {
            await previous?.value
            let index = CSSearchableIndex.default()
            do {
                if !stations.isEmpty {
                    try await index.indexAppEntities(stations)
                    indexedLanguage = language
                }
                try await index.deleteAppEntities(ofType: SavedRouteEntity.self)
                try await index.indexAppEntities(routes)
            } catch {
                print("Siri index update failed: \(error)")
            }
            BetterRailShortcuts.updateAppShortcutParameters()
        }
    }
}
