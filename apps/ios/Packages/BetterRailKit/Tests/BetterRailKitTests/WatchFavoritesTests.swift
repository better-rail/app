import Foundation
import Testing

@testable import BetterRailKit

/// The watch must read what the phone sends and keep its `favorites` bytes as the legacy watch app
/// (`apps/mobile/targets/watch/Models`) wrote them, or an update loses or rewrites the stored favorites.
struct WatchFavoritesTests {
    let stations = try! Stations.current.get()

    /// The phone's favorites, as the native app's `WatchSync` publishes them
    let phoneRoutes = [
        FavoriteRoute(originId: "3700", destinationId: "680", label: "Work"),
        FavoriteRoute(originId: "680", destinationId: "3700", label: ""),
        FavoriteRoute(originId: "2300", destinationId: "4900", label: "הביתה 🏠"),
        FavoriteRoute(originId: "4600", destinationId: "8600"),
    ]

    @Test(arguments: AppLanguage.allCases)
    func matchesTheLegacyWatch(language: AppLanguage) throws {
        let context: [String: Any] = WatchFavorites.applicationContext(phoneRoutes)

        let routes = WatchFavorites.routes(fromApplicationContext: context, stations: stations)
        let stored = try WatchFavorites.storedData(routes, stations: stations, language: language)

        // The legacy encoder's key order varies between runs, so its sorted-keys output is the byte-for-byte reference
        let legacy = Legacy(stations: stations, language: language)
        let legacyRoutes = legacy.updateRoutes(context)
        let sortedEncoder = JSONEncoder()
        sortedEncoder.outputFormatting = .sortedKeys
        #expect(stored == (try sortedEncoder.encode(legacyRoutes)))
        #expect(routes.map(\.id) == phoneRoutes.map(\.id))

        // Each side reads the other's file
        #expect(WatchFavorites.routes(fromStoredData: try JSONEncoder().encode(legacyRoutes)) == routes)
        let legacyRead = try legacy.decoder().decode([Legacy.FavoriteRoute].self, from: stored)
        #expect(legacyRead.map { $0.origin.id + $0.destination.id } == routes.map(\.id))
        #expect(legacyRead.map(\.label) == routes.map(\.label))
    }

    @Test func storedBytes() throws {
        let routes = [
            FavoriteRoute(originId: "3700", destinationId: "680", label: "Work"),
            FavoriteRoute(originId: "680", destinationId: "3700"),
        ]
        let stored = try WatchFavorites.storedData(routes, stations: stations, language: .english)
        #expect(
            String(decoding: stored, as: UTF8.self)
                == #"[{"destination":{"english":"Jerusalem - Yitzhak Navon","id":"680"},"label":"Work","origin":{"english":"Tel Aviv - Savidor Center","id":"3700"}},{"destination":{"english":"Tel Aviv - Savidor Center","id":"3700"},"origin":{"english":"Jerusalem - Yitzhak Navon","id":"680"}}]"#
        )
    }

    @Test func skipsUnknownStations() {
        let context: [String: Any] = ["1": "originId:3700,destinationId:680", "0": "originId:1,destinationId:680"]
        #expect(WatchFavorites.routes(fromApplicationContext: context, stations: stations).map(\.id) == ["3700680"])
    }
}

/// A copy of the legacy watch app's favorites model, with the station lookup and language passed in.
private struct Legacy {
    static let languageKeyInfo = CodingUserInfoKey(rawValue: "languageKey")!

    struct Station: Codable {
        let id: String
        let name: String
        let languageKey: String

        enum CodingKeys: String, CodingKey {
            case id, image
            case hebrew, arabic, english, russian
        }

        init(id: String, name: String, languageKey: String) {
            self.id = id
            self.name = name
            self.languageKey = languageKey
        }

        // Legacy read the name under the current language's key (the global `userLocale`)
        init(from decoder: Decoder) throws {
            languageKey = decoder.userInfo[Legacy.languageKeyInfo] as! String
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            name = try values.decode(String.self, forKey: CodingKeys(rawValue: languageKey)!)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(name, forKey: CodingKeys(rawValue: languageKey)!)
        }
    }

    struct FavoriteRoute: Codable {
        let label: String?
        let origin: Station
        let destination: Station
    }

    let stations: Stations
    let language: AppLanguage

    var languageKey: String { ["he": "hebrew", "en": "english", "ar": "arabic", "ru": "russian"][language.rawValue]! }

    func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.userInfo[Legacy.languageKeyInfo] = languageKey
        return decoder
    }

    func getStationById(_ id: Int) -> Station? {
        stations[id].map { Station(id: $0.id, name: $0.name(in: language), languageKey: languageKey) }
    }

    func updateRoutes(_ routes: [String: Any]) -> [FavoriteRoute] {
        var favoriteRoutes: [FavoriteRoute] = []
        let orderedRoutes = routes.sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }
        for (_, value) in orderedRoutes {
            let route = String(describing: value).split(separator: ",")
            let originId = String(route[0].split(separator: ":")[1])
            let destinationId = String(route[1].split(separator: ":")[1])
            let label = route.count > 2 ? String(route[2].split(separator: ":")[1]) : nil
            if let originStation = getStationById(Int(originId)!),
                let destinationStation = getStationById(Int(destinationId)!)
            {
                favoriteRoutes.append(FavoriteRoute(label: label, origin: originStation, destination: destinationStation))
            }
        }
        return favoriteRoutes
    }
}
