package com.betterrail.data.prefs

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.onEach
import javax.inject.Inject
import javax.inject.Singleton

/** Reads and edits the persisted planner state, favorites, recent searches and settings. */
@Singleton
class UserDataRepository @Inject constructor(private val stores: AppStores) {

    /** The settings, route plan and favorites last read, for a screen's first frame; the flows stay the source of truth. */
    @Volatile var lastSettings: AppSettings? = null
        private set
    @Volatile var lastRoutePlan: RoutePlan? = null
        private set
    @Volatile var lastFavorites: Favorites? = null
        private set

    val settings: Flow<AppSettings> = stores.settings.data.catch { emit(AppSettings()) }.onEach { lastSettings = it }
    val routePlan: Flow<RoutePlan> = stores.routePlan.data.catch { emit(RoutePlan()) }.onEach { lastRoutePlan = it }
    val recentSearches: Flow<RecentSearches> = stores.recentSearches.data.catch { emit(RecentSearches()) }
    val favorites: Flow<Favorites> = stores.favorites.data.catch { emit(Favorites()) }.onEach { lastFavorites = it }

    /**
     * Reads the settings and route plan for the first frame (after the legacy import and an interrupted reset), then
     * keeps [lastSettings] and [lastRoutePlan] current for the rest of the process.
     */
    suspend fun warmUp(scope: CoroutineScope) {
        coroutineScope {
            launch { settings.first() }
            launch { routePlan.first() }
        }
        scope.launch { settings.collect { } }
        scope.launch { routePlan.collect { } }
    }

    /** A time for the planner from outside it (a website link); the planner takes it and clears it. Not persisted, as RN. */
    val planTime = kotlinx.coroutines.flow.MutableStateFlow<Pair<java.time.LocalDateTime, com.betterrail.data.routes.DateType>?>(null)

    suspend fun updateSettings(transform: (AppSettings) -> AppSettings) {
        lastSettings = stores.settings.updateData(transform)
    }

    suspend fun setOrigin(id: String) = stores.routePlan.updateData { it.copy(origin = PlannedStation(id)) }.also { lastRoutePlan = it }

    suspend fun setDestination(id: String) = stores.routePlan.updateData { it.copy(destination = PlannedStation(id)) }.also { lastRoutePlan = it }

    suspend fun setRoute(originId: String, destinationId: String) =
        stores.routePlan.updateData { RoutePlan(PlannedStation(originId), PlannedStation(destinationId)) }.also { lastRoutePlan = it }

    suspend fun switchDirection() = stores.routePlan.updateData { RoutePlan(origin = it.destination, destination = it.origin) }.also { lastRoutePlan = it }

    suspend fun saveRecentSearch(stationId: String, now: Long = System.currentTimeMillis()) =
        stores.recentSearches.updateData { current ->
            val existing = current.entries.indexOfFirst { it.id == stationId }
            if (existing == -1) {
                current.copy(entries = current.entries + RecentSearchEntry(stationId, now))
            } else {
                current.copy(entries = current.entries.toMutableList().also { it[existing] = RecentSearchEntry(stationId, now) })
            }
        }

    suspend fun removeRecentSearch(stationId: String) =
        stores.recentSearches.updateData { current -> current.copy(entries = current.entries.filter { it.id != stationId }) }

    suspend fun addFavorite(route: FavoriteRoute) =
        stores.favorites.updateData { it.copy(routes = it.routes.filter { r -> r.id != route.id } + route) }

    suspend fun removeFavorite(id: String) = stores.favorites.updateData { it.copy(routes = it.routes.filter { r -> r.id != id }) }

    suspend fun renameFavorite(id: String, label: String) = stores.favorites.updateData {
        it.copy(routes = it.routes.map { r -> if (r.id == id) r.copy(label = label.ifBlank { null }) else r })
    }

    suspend fun reorderFavorites(ids: List<String>) = stores.favorites.updateData { current ->
        val byId = current.routes.associateBy { it.id }
        val ordered = ids.mapNotNull(byId::get)
        current.copy(routes = ordered + current.routes.filter { it.id !in ids })
    }
}
