import AppIntents
import BetterRailKit
import CoreSpotlight

/// A railway station, indexed in Spotlight so Siri finds it by any of its names
@available(iOS 27.3, *)
struct StationEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Train Station"
    static let defaultQuery = StationQuery()

    let id: String

    /// The city alone where it has one station, e.g. "Jerusalem" for Jerusalem - Yitzhak Navon
    @Property(
        title: "Name", description: "The station's name, such as Tel Aviv - Savidor Center or Jerusalem",
        indexingKey: \.displayName
    )
    var name: String

    @Property(
        title: "Other Names",
        description: "The station's full names in Hebrew, English, Arabic and Russian, and the nicknames people use for it",
        indexingKey: \.alternateNames
    )
    var otherNames: [String]

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ station: Station, language: AppLanguage) {
        id = station.id
        name = station.shortName(in: language)
        let names = [station.hebrew, station.english, station.arabic, station.russian] + station.alias
        otherNames = Array(Set(names.filter { !$0.isEmpty && $0 != name })).sorted()
    }

    init?(id: String, stations: Stations, language: AppLanguage) {
        guard let station = stations[id] else { return nil }
        self.init(station, language: language)
    }
}

@available(iOS 27.3, *)
struct StationQuery: IndexedEntityQuery {
    @Dependency private var environment: AppEnvironment

    func entities(for identifiers: [String]) async throws -> [StationEntity] {
        let (stations, language) = await catalog()
        return identifiers.compactMap { StationEntity(id: $0, stations: stations, language: language) }
    }

    /// The Shortcuts editor's picker
    func suggestedEntities() async throws -> [StationEntity] {
        let (stations, language) = await catalog()
        return stations.all.map { StationEntity($0, language: language) }.sorted { $0.name < $1.name }
    }

    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        try await CSSearchableIndex.default().indexAppEntities(entities(for: identifiers))
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await CSSearchableIndex.default().indexAppEntities(suggestedEntities())
    }

    @MainActor private func catalog() async -> (Stations, AppLanguage) {
        await environment.settings.load()
        return (environment.stations, environment.settings.language)
    }
}
