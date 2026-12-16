import Foundation
import Observation

/// A favorite route (`FavoriteRoute` in `models/favorites/favorites.ts`). Station ids are strings, as RN, the watch
/// context and the quick actions keep them.
public struct FavoriteRoute: SyncRecordValue, Identifiable {
    public var id: String
    public var originId: String
    public var destinationId: String
    public var label: String?

    public init(id: String? = nil, originId: String, destinationId: String, label: String? = nil) {
        self.id = id ?? Self.routeId(originId: originId, destinationId: destinationId)
        self.originId = originId
        self.destinationId = destinationId
        self.label = label
    }

    /// RN's favorite id: the two station ids run together (`route-details-header.tsx`)
    public static func routeId(originId: String, destinationId: String) -> String { originId + destinationId }

    public var syncID: String { id }
}

/// The rider's favorite routes, in their order (`useFavoritesStore`). Publishing them to the watch and the quick
/// actions is the caller's, after each change.
@MainActor
@Observable
public final class FavoritesStore: PersistentStore {
    public static let fileName = "favorites.json"

    @ObservationIgnored public let storage: FileBackedStore<SyncedList<FavoriteRoute>>
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(directory: URL?, now: @escaping @Sendable () -> Date = Date.init) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: SyncedList())
        self.now = now
    }

    public static func appGroup() -> FavoritesStore { FavoritesStore(directory: AppGroup.containerURL) }

    public var routes: [FavoriteRoute] { storage.value.values }

    public func isFavorite(id: String) -> Bool { routes.contains { $0.id == id } }

    /// Adds the route at the end; a route already saved stays as it is.
    public func add(_ route: FavoriteRoute) throws {
        try set { routes in
            if !routes.contains(where: { $0.id == route.id }) { routes.append(route) }
        }
    }

    public func remove(id: String) throws {
        try set { $0.removeAll { $0.id == id } }
    }

    public func rename(id: String, label: String) throws {
        try set { routes in
            for index in routes.indices where routes[index].id == id { routes[index].label = label }
        }
    }

    /// Puts `ids` first in that order; routes not in it (e.g. added while the watch was offline) follow.
    public func reorder(_ ids: [String]) throws {
        try set { routes in
            let byId = Dictionary(routes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ordered = ids.compactMap { byId[$0] }
            routes = ordered + routes.filter { !ids.contains($0.id) }
        }
    }

    /// RN's `root.favoriteRoutes.routes`. After a native change it's merged by route id: only routes the rider never
    /// had here are added, after theirs.
    @discardableResult
    public func importLegacy(_ routes: [FavoriteRoute]) async throws -> ImportOutcome {
        let now = now()
        return try await storage.importLegacy(SyncedList(values: routes, at: now)) { native, imported in
            native.merging(imported.values, at: now)
        }
    }

    private func set(_ body: (inout [FavoriteRoute]) -> Void) throws {
        let now = now()
        try storage.update { list in
            var routes = list.values
            body(&routes)
            list.setValues(routes, at: now)
        }
    }
}
