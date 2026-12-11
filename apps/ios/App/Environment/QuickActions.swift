import BetterRailKit
import BetterRailUI
import UIKit

/// The home screen quick actions: the first four favorites with known stations (`syncFavoritesToHomeShortcuts`).
enum QuickActions {
    static let maxItems = 4

    @MainActor
    static func publish(_ routes: [FavoriteRoute], stations: Stations, language: AppLanguage) {
        UIApplication.shared.shortcutItems = routes
            .filter { stations[$0.originId] != nil && stations[$0.destinationId] != nil }
            .prefix(maxItems)
            .map { route in
                let origin = stations[route.originId]?.name(in: language) ?? ""
                let destination = stations[route.destinationId]?.name(in: language) ?? ""
                let label = route.label.flatMap { $0.isEmpty ? nil : $0 }
                return UIApplicationShortcutItem(
                    type: AppLink.shortcutType(favoriteId: route.id),
                    localizedTitle: label ?? Localized.string("favorites.fromStation", origin),
                    localizedSubtitle: label == nil ? Localized.string("favorites.toStation", destination) : nil,
                    icon: UIApplicationShortcutIcon(systemImageName: "star"),
                    userInfo: ["originId": route.originId as NSString, "destinationId": route.destinationId as NSString])
            }
    }
}
