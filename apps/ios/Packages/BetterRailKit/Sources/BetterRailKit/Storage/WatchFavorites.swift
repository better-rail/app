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

// MARK: - The watch's side

extension WatchFavorites {
    /// The App Group defaults key the watch keeps its favorites under
    public static let storageKey = "favorites"

    /// The routes in the phone's application context, in its order (the watch's `FavoritesModel.updateRoutes`). A route
    /// whose stations aren't in `stations` is skipped.
    public static func routes(fromApplicationContext context: [String: Any], stations: Stations) -> [FavoriteRoute] {
        let ordered = context.sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }
        return ordered.compactMap { _, value in
            // Legacy split every "," and ":", cutting a label at either; here a label keeps them
            let fields = String(describing: value).split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
            func fieldValue(_ index: Int) -> String? {
                guard fields.indices.contains(index), let colon = fields[index].firstIndex(of: ":") else { return nil }
                return String(fields[index][fields[index].index(after: colon)...])
            }
            guard let originId = fieldValue(0), let destinationId = fieldValue(1),
                let originNumber = Int(originId), let destinationNumber = Int(destinationId),
                stations[originNumber] != nil, stations[destinationNumber] != nil
            else { return nil }
            let label = fieldValue(2).flatMap { $0.isEmpty ? nil : $0 }
            return FavoriteRoute(originId: originId, destinationId: destinationId, label: label)
        }
    }

    /// The watch's on-disk favorites, as its legacy `FavoritesModel` writes them: a JSON array of
    /// `{"label"?, "origin": {"id", "<language>": name}, "destination": …}`, the name in the watch's language under the
    /// language's English name ("hebrew"). Routes with unknown stations are left out.
    public static func storedData(_ routes: [FavoriteRoute], stations: Stations, language: AppLanguage) throws -> Data {
        let stored = routes.compactMap { route -> StoredRoute? in
            guard let origin = stations[route.originId], let destination = stations[route.destinationId] else {
                return nil
            }
            return StoredRoute(
                label: route.label,
                origin: StoredStation(id: origin.id, name: origin.name(in: language), language: language),
                destination: StoredStation(id: destination.id, name: destination.name(in: language), language: language))
        }
        // The legacy JSONEncoder's key order varies between runs; sorted keys are one of its orders, and stable
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(stored)
    }

    /// Reads `storedData`'s format. Only ids and labels are kept, so favorites saved in another language still load.
    public static func routes(fromStoredData data: Data) -> [FavoriteRoute]? {
        struct Route: Decodable {
            struct Station: Decodable { var id: String }
            var label: String?
            var origin: Station
            var destination: Station
        }
        guard let routes = try? JSONDecoder().decode([Route].self, from: data) else { return nil }
        return routes.map { FavoriteRoute(originId: $0.origin.id, destinationId: $0.destination.id, label: $0.label) }
    }

    // The legacy types' keys: label (left out when nil), origin, destination
    private struct StoredRoute: Encodable {
        var label: String?
        var origin: StoredStation
        var destination: StoredStation
    }

    private struct StoredStation: Encodable {
        var id: String
        var name: String
        var language: AppLanguage

        private struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(_ string: String) { stringValue = string }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(id, forKey: Key("id"))
            try container.encode(name, forKey: Key(language.legacyWatchKey))
        }
    }
}

extension AppLanguage {
    /// The legacy watch code's `SupportedLanguages` raw value
    fileprivate var legacyWatchKey: String {
        switch self {
        case .hebrew: "hebrew"
        case .english: "english"
        case .arabic: "arabic"
        case .russian: "russian"
        }
    }
}
