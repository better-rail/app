import BetterRailKit
import Foundation
import WidgetKit

/// The watch app's and complications' language, stations and clock. The watch follows the system language.
enum WatchLocale {
    static let language = AppLanguage(languageCode: Bundle.main.preferredLocalizations.first)
    static let stations: Stations = (try? Stations.current.get()) ?? Stations([])
    static let use12HourClock = ClockFormat.uses12HourClock(
        appLanguage: language, deviceLanguageCode: Locale.current.language.languageCode?.identifier,
        deviceUses24HourClock: ClockFormat.deviceUses24HourClock())

    static func stationName(_ id: Int) -> String { stations.name(of: id, in: language) ?? "ERR" }

    /// A departure or arrival time, pushed by the delay
    static func time(_ date: Date, delay: Int = 0) -> String {
        ClockFormat.time(date.addingTimeInterval(TimeInterval(delay) * 60), use12Hour: use12HourClock)
    }
}

/// A favorite route with its stations.
struct WatchRoute: Hashable, Identifiable, Sendable {
    let label: String?
    let origin: Station
    let destination: Station

    var id: String { origin.id + destination.id }
    var originName: String { origin.name(in: WatchLocale.language) }
    var destinationName: String { destination.name(in: WatchLocale.language) }

    init(label: String?, origin: Station, destination: Station) {
        self.label = label
        self.origin = origin
        self.destination = destination
    }

    init?(_ route: FavoriteRoute) {
        guard let origin = WatchLocale.stations[route.originId],
            let destination = WatchLocale.stations[route.destinationId]
        else { return nil }
        self.init(label: route.label, origin: origin, destination: destination)
    }

    var favorite: FavoriteRoute {
        FavoriteRoute(originId: origin.id, destinationId: destination.id, label: label)
    }
}

/// The favorites the watch keeps in the App Group (`WatchFavorites.storageKey`), read by the complications too.
enum WatchFavoritesStorage {
    static func load() -> [WatchRoute] {
        guard let data = AppGroup.defaults?.data(forKey: WatchFavorites.storageKey),
            let routes = WatchFavorites.routes(fromStoredData: data)
        else { return [] }
        return routes.compactMap(WatchRoute.init)
    }

    static func save(_ routes: [WatchRoute]) {
        guard
            let data = try? WatchFavorites.storedData(
                routes.map(\.favorite), stations: WatchLocale.stations, language: WatchLocale.language)
        else { return }
        AppGroup.defaults?.set(data, forKey: WatchFavorites.storageKey)
        WidgetCenter.shared.invalidateConfigurationRecommendations()
    }
}

extension RouteItem {
    var isTomorrow: Bool { Calendar.current.isDateInTomorrow(departureTime) }
}

extension Train {
    var originName: String { WatchLocale.stationName(originStationId) }
    var destinationName: String { WatchLocale.stationName(destinationStationId) }
}

extension Date {
    var midnight: Date { Calendar.current.startOfDay(for: self) }
}
