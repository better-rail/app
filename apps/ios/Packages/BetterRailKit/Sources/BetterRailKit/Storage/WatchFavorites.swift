import Foundation

/// The favorites as WatchConnectivity carries them between the phone and the watch app (`favorites.ts`,
/// `targets/watch/Models/FavoritesModel.swift`).
public enum WatchFavorites {
    /// The user-info key the watch sends its reordered route ids under
    public static let favoritesOrderKey = "favoritesOrder"

    /// The application context (`syncFavoritesToAppleWatch`): each route's position as the key, and
    /// `originId:X,destinationId:Y` with `,label:L` when it has a label, which the watch splits on "," and ":".
    public static func applicationContext(_ routes: [FavoriteRoute]) -> [String: String] {
        var context: [String: String] = [:]
        for (index, route) in routes.enumerated() {
            let label = route.label.map { $0.isEmpty ? "" : ",label:\($0)" } ?? ""
            context[String(index)] = "originId:\(route.originId),destinationId:\(route.destinationId)\(label)"
        }
        return context
    }

    /// The latest order among the user infos the watch queued (`listenForWatchReorders`)
    public static func favoritesOrder(in userInfos: [[String: Any]]) -> [String]? {
        userInfos.reversed().lazy.compactMap { $0[favoritesOrderKey] as? [String] }.first
    }
}
