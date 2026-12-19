import Foundation

/// A transit app a stop or a line can be opened in.
public enum TransitApp: String, Sendable, CaseIterable {
    case moovit, busNearby, googleMaps, egg, ravPass

    /// Custom URL scheme declared by the iOS app, listed in `LSApplicationQueriesSchemes` to detect whether it's
    /// installed.
    public var urlScheme: String {
        switch self {
        case .moovit: "moovit"
        case .busNearby: "busnearby"
        case .googleMaps: "comgooglemaps"
        case .egg: "egg"
        case .ravPass: "hopon"
        }
    }
}

/// How the "open in transit app" pill presents itself for the apps installed on the phone.
public enum TransitAppPicker: Equatable, Sendable {
    /// None of the supported apps are installed: hide the pill.
    case hidden
    /// Exactly one app is installed: a direct button with no dropdown menu.
    case direct(TransitApp)
    /// Multiple apps are installed, with the rider's preferred one (if still installed) ready on the button.
    case menu(preferred: TransitApp?, apps: [TransitApp])

    public static func resolve(installed: [TransitApp], preferred: TransitApp?) -> Self {
        switch installed.count {
        case 0: .hidden
        case 1: .direct(installed[0])
        default: .menu(preferred: preferred.flatMap { installed.contains($0) ? $0 : nil }, apps: installed)
        }
    }
}

/// Links that open a bus stop or a line in other apps, as far as each app allows (checked December 2026):
/// - Bus Nearby opens a line by the Ministry of Transport's route id. Its stop pages go by GTFS `stop_id`, which the
///   server doesn't have, so a stop opens its map there.
/// - Moovit and Google Maps have no link for a line or a stop: a stop opens its place, and a line a trip from the stop
///   to where the line ends.
/// - Egged's egg and HopOn Rav-Pass have no public link for either: their link opens the app, or its store page.
///
/// Each answer lists the links to try in order: an app's own scheme first, then its web link. The web links of every
/// app but Moovit are universal links, which open the app when it's installed and the website only otherwise. The
/// Android app builds the same links in `data/buses/BusLinks.kt`.
public enum BusLinks {
    /// What Moovit asks its partners to sign their links with
    static let moovitPartner = "betterrail"

    public static func stop(_ stop: BusStop, in app: TransitApp, language: AppLanguage) -> [URL] {
        guard stop.hasLocation else { return home(app) }
        let place = "\(stop.lat),\(stop.lon)"
        switch app {
        case .moovit:
            return [
                url("moovit://nearby", ["lat": "\(stop.lat)", "lon": "\(stop.lon)", "partner_id": moovitPartner]),
                moovitWeb(name: stop.name, lat: stop.lat, lon: stop.lon, language: language),
            ].compactMap { $0 }
        case .busNearby: return [URL(string: "https://busnearby.co.il/@\(place),18")].compactMap { $0 }
        case .googleMaps:
            return [
                url("comgooglemaps://", ["q": place, "center": place]),
                url("https://www.google.com/maps/search/", ["api": "1", "query": place]),
            ].compactMap { $0 }
        case .egg, .ravPass: return home(app)
        }
    }

    /// `stop` is where the line leaves from; nil for a saved line that isn't running.
    public static func line(_ line: BusLine, from stop: BusStop?, in app: TransitApp, language: AppLanguage) -> [URL] {
        let fallback = stop.map { self.stop($0, in: app, language: language) } ?? home(app)
        let end = line.departures.first.flatMap { departure -> (lat: Double, lon: Double)? in
            guard let lat = departure.destinationLat, let lon = departure.destinationLon else { return nil }
            return (lat, lon)
        }
        switch app {
        case .busNearby:
            guard let routeId = line.departures.first?.routeId, !routeId.isEmpty,
                let url = URL(string: "https://busnearby.co.il/route/1:\(routeId)")
            else { return fallback }
            return [url]
        case .moovit:
            guard let stop, stop.hasLocation, let end else { return fallback }
            return [
                url(
                    "moovit://directions",
                    [
                        "dest_lat": "\(end.lat)", "dest_lon": "\(end.lon)", "dest_name": line.destination,
                        "orig_lat": "\(stop.lat)", "orig_lon": "\(stop.lon)", "orig_name": stop.name,
                        "auto_run": "true", "partner_id": moovitPartner,
                    ]),
                moovitWeb(name: line.destination, lat: end.lat, lon: end.lon, language: language),
            ].compactMap { $0 }
        case .googleMaps:
            guard let stop, stop.hasLocation, let end else { return fallback }
            let from = "\(stop.lat),\(stop.lon)"
            let to = "\(end.lat),\(end.lon)"
            return [
                url("comgooglemaps://", ["saddr": from, "daddr": to, "directionsmode": "transit"]),
                url(
                    "https://www.google.com/maps/dir/",
                    ["api": "1", "origin": from, "destination": to, "travelmode": "transit"]),
            ].compactMap { $0 }
        case .egg, .ravPass: return home(app)
        }
    }

    /// The app itself, for one with nothing more specific to open
    private static func home(_ app: TransitApp) -> [URL] {
        let link =
            switch app {
            case .moovit: "https://moovit.com/"
            case .busNearby: "https://busnearby.co.il/"
            case .googleMaps: "https://www.google.com/maps/"
            case .egg: "https://egg.hopon.co/"
            case .ravPass: "https://app.ravpass.co.il/"
            }
        return [URL(string: link)].compactMap { $0 }
    }

    /// Moovit's website planning a trip to a place, for a phone without the app
    private static func moovitWeb(name: String, lat: Double, lon: Double, language: AppLanguage) -> URL? {
        url(
            "https://moovit.com/",
            ["to": name, "tll": "\(lat)_\(lon)", "metroId": "1", "lang": language == .hebrew ? "he" : "en"])
    }

    /// The link with its query, in the order written
    private static func url(_ base: String, _ query: KeyValuePairs<String, String>) -> URL? {
        var components = URLComponents(string: base)
        components?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components?.url
    }
}
