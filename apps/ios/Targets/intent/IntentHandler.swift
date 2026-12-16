import BetterRailKit
import Foundation
import Intents

/// The widget's origin and destination options and defaults (`RouteIntent`), in the app's language
final class IntentHandler: INExtension, RouteIntentHandling {
    private static let stations: Stations = (try? Stations.bundled.get()) ?? Stations([])
    private static var language: AppLanguage { AppLanguage(languageCode: Bundle.main.preferredLocalizations.first) }

    /// Every station, by name
    private func stationItems() -> [INStation] {
        let language = Self.language
        return Self.stations.all
            .map { ($0.id, $0.name(in: language)) }
            .sorted { $0.1 < $1.1 }
            .map { INStation(identifier: $0.0, display: $0.1) }
    }

    private func station(_ id: String) -> INStation {
        INStation(identifier: id, display: Self.stations[id]?.name(in: Self.language) ?? "")
    }

    /// The planner's last route (`SettingsStore.Key.defaultRoute`), else Tel Aviv HaShalom → Jerusalem Yitzhak Navon
    private func defaultRoute() -> (origin: String, destination: String) {
        let saved = AppGroup.defaults?.array(forKey: SettingsStore.Key.defaultRoute) as? [String]
        guard let saved, saved.count == 2 else { return ("4600", "680") }
        return (saved[0], saved[1])
    }

    func provideOriginOptionsCollection(
        for intent: RouteIntent, with completion: @escaping (INObjectCollection<INStation>?, Error?) -> Void
    ) {
        completion(INObjectCollection(items: stationItems()), nil)
    }

    func provideDestinationOptionsCollection(
        for intent: RouteIntent, with completion: @escaping (INObjectCollection<INStation>?, Error?) -> Void
    ) {
        completion(INObjectCollection(items: stationItems()), nil)
    }

    func defaultOrigin(for intent: RouteIntent) -> INStation? {
        station(defaultRoute().origin)
    }

    func defaultDestination(for intent: RouteIntent) -> INStation? {
        station(defaultRoute().destination)
    }

    private func resolve(_ parameter: INStation?) -> INStationResolutionResult {
        parameter.map { INStationResolutionResult.success(with: $0) } ?? .needsValue()
    }

    func resolveOrigin(for intent: RouteIntent, with completion: @escaping (INStationResolutionResult) -> Void) {
        completion(resolve(intent.origin))
    }

    func resolveDestination(for intent: RouteIntent, with completion: @escaping (INStationResolutionResult) -> Void) {
        completion(resolve(intent.destination))
    }
}
