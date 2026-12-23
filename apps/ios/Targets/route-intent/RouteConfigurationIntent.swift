import AppIntents
import BetterRailKit

/// The route a widget or complication shows. The app donates it too (`RouteIntentDonation`), so iOS can suggest the
/// widget with a route the rider searches often.
///
/// It takes over from the SiriKit `RouteIntent` of the RN app and the first native builds. The system moves a placed
/// widget's stored `RouteIntent` onto this type by `intentClassName` and by parameter name, so renaming either loses
/// the stations people chose (`WidgetTests`).
struct RouteConfigurationIntent: WidgetConfigurationIntent, CustomIntentMigratedAppIntent, PredictableIntent {
    static let intentClassName = "RouteIntent"
    static let title = LocalizedStringResource("Route", table: "RouteIntent")
    static let description = IntentDescription(LocalizedStringResource("Route Selection", table: "RouteIntent"))

    @Parameter(title: LocalizedStringResource("Origin", table: "RouteIntent"), query: OriginQuery())
    var origin: RouteStationEntity?

    @Parameter(title: LocalizedStringResource("Destination", table: "RouteIntent"), query: DestinationQuery())
    var destination: RouteStationEntity?

    @Parameter(title: LocalizedStringResource("Label", table: "RouteIntent"))
    var label: String?

    /// The widget's editor asks for the stations only. The label comes with a watch favorite (`recommendations()`).
    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$origin
            \.$destination
        }
    }

    init() {}

    init(origin: RouteStationEntity, destination: RouteStationEntity, label: String? = nil) {
        self.origin = origin
        self.destination = destination
        self.label = label
    }

    /// Whether a placed widget's own station failed to load, so the system filled in the default. A placed widget
    /// always has its stations stored, but right after an app update the system can briefly not know
    /// `RouteStationEntity` yet, and reads a stored station as nil. The next reload reads it again.
    var lostItsStation: Bool { origin?.isDefault == true || destination?.isDefault == true }

    static var predictionConfiguration: some IntentPredictionConfiguration {
        IntentPrediction(parameters: (\.$origin, \.$destination)) { origin, destination in
            DisplayRepresentation(
                title: LocalizedStringResource("Check train schedule", table: "RouteIntent"),
                subtitle: "\(origin?.name ?? "") → \(destination?.name ?? "")")
        }
    }
}

/// A station in the widget's configuration, stored by its id: the identifier `RouteIntent`'s `INStation` had. Siri and
/// Spotlight use the app's `StationEntity` instead, which needs iOS 27.3 and the app's environment.
struct RouteStationEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("Station", table: "RouteIntent"))
    static let defaultQuery = RouteStationQuery()

    let id: String
    let name: String
    /// Set on a query's `defaultResult()` only: a station that was picked, or stored, is loaded by its id
    private(set) var isDefault = false

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ station: Station, language: AppLanguage = .init(languageCode: Bundle.main.preferredLocalizations.first)) {
        id = station.id
        name = station.name(in: language)
    }

    /// Nil when the station isn't in the catalog
    init?(id: String) {
        guard let station = Self.stations[id] else { return nil }
        self.init(station)
    }

    static func defaultStation(id: String) -> RouteStationEntity? {
        var station = RouteStationEntity(id: id)
        station?.isDefault = true
        return station
    }

    private static var stations: Stations { (try? Stations.current.get()) ?? Stations([]) }

    /// Every station, by name
    static var all: [RouteStationEntity] { stations.all.map { RouteStationEntity($0) }.sorted { $0.name < $1.name } }

    /// The app's own station search
    static func search(_ text: String) -> [RouteStationEntity] {
        StationSearch.current.search(text).map { RouteStationEntity($0) }
    }
}

/// The stations to pick from. A string query, because the editor shows a plain `EntityQuery` as a menu without a search
/// field.
struct RouteStationQuery: EntityStringQuery {
    func entities(for identifiers: [String]) -> [RouteStationEntity] {
        identifiers.compactMap { RouteStationEntity(id: $0) }
    }

    func suggestedEntities() -> [RouteStationEntity] { RouteStationEntity.all }
    func entities(matching string: String) -> [RouteStationEntity] { RouteStationEntity.search(string) }
}

// The same stations, each with its own default: a new widget starts with the planner's last route
// (`SettingsStore.Key.defaultRoute`), else Tel Aviv HaShalom → Jerusalem Yitzhak Navon

struct OriginQuery: EntityStringQuery {
    func entities(for identifiers: [String]) -> [RouteStationEntity] {
        RouteStationQuery().entities(for: identifiers)
    }

    func suggestedEntities() -> [RouteStationEntity] { RouteStationEntity.all }
    func entities(matching string: String) -> [RouteStationEntity] { RouteStationEntity.search(string) }
    func defaultResult() -> RouteStationEntity? { .defaultStation(id: defaultRoute().origin) }
}

struct DestinationQuery: EntityStringQuery {
    func entities(for identifiers: [String]) -> [RouteStationEntity] {
        RouteStationQuery().entities(for: identifiers)
    }

    func suggestedEntities() -> [RouteStationEntity] { RouteStationEntity.all }
    func entities(matching string: String) -> [RouteStationEntity] { RouteStationEntity.search(string) }
    func defaultResult() -> RouteStationEntity? { .defaultStation(id: defaultRoute().destination) }
}

private func defaultRoute() -> (origin: String, destination: String) {
    let saved = AppGroup.defaults?.array(forKey: SettingsStore.Key.defaultRoute) as? [String]
    guard let saved, saved.count == 2 else { return ("4600", "680") }
    return (saved[0], saved[1])
}
