import AppIntents
import BetterRailKit
import CoreSpotlight

/// A favorite route, indexed so "the next train home" finds it by its name
@available(iOS 27.3, *)
struct SavedRouteEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Saved Route"
    static let defaultQuery = SavedRouteQuery()

    let id: String

    @Property(
        title: "Name",
        description: "The name the person gave the route, such as Home or Work, or its two stations when unnamed",
        indexingKey: \.displayName
    )
    var name: String

    @Property(title: "From", description: "The station the route leaves from")
    var origin: StationEntity

    @Property(title: "To", description: "The station the route goes to")
    var destination: StationEntity

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(origin.name) → \(destination.name)")
    }

    init?(_ route: FavoriteRoute, stations: Stations, language: AppLanguage) {
        guard let origin = StationEntity(id: route.originId, stations: stations, language: language),
            let destination = StationEntity(id: route.destinationId, stations: stations, language: language)
        else { return nil }
        id = route.id
        let label = route.label?.trimmingCharacters(in: .whitespaces) ?? ""
        name = label.isEmpty ? "\(origin.name) → \(destination.name)" : label
        self.origin = origin
        self.destination = destination
    }
}

@available(iOS 27.3, *)
struct SavedRouteQuery: IndexedEntityQuery {
    @Dependency private var environment: AppEnvironment

    func entities(for identifiers: [String]) async throws -> [SavedRouteEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    /// Also the App Shortcut phrases' values, in the person's order
    func suggestedEntities() async throws -> [SavedRouteEntity] {
        // Siri can launch the app just for this, before the stores loaded
        await environment.settings.load()
        await environment.favorites.load()
        return await Self.all(environment)
    }

    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        try await CSSearchableIndex.default().indexAppEntities(entities(for: identifiers))
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await CSSearchableIndex.default().indexAppEntities(suggestedEntities())
    }

    @MainActor static func all(_ environment: AppEnvironment) -> [SavedRouteEntity] {
        environment.favorites.routes.compactMap {
            SavedRouteEntity($0, stations: environment.stations, language: environment.settings.language)
        }
    }
}
