package com.betterrail.data.prefs

import com.betterrail.data.status.seenUpdates
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.retryWhen
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onEach
import java.io.IOException
import javax.inject.Inject
import javax.inject.Singleton

private const val PUBLISH_RETRY_MS = 1_000L

/** Reads and edits the persisted planner state, favorites, recent searches and settings. */
@Singleton
class UserDataRepository @Inject constructor(private val stores: AppStores) {

    // The settings and route plan as of the store's latest emission, each published in order by one collector that
    // starts after the startup gate (the legacy import and an interrupted reset), so no reader sees a pre-import value
    private val settingsSnapshot = MutableStateFlow<AppSettings?>(null)
    private val routePlanSnapshot = MutableStateFlow<RoutePlan?>(null)
    private val publishing = AtomicBoolean(false)

    /** The settings for a screen's first frame: null until [startPublishing] read them; then follows every change. */
    val currentSettings: StateFlow<AppSettings?> = settingsSnapshot.asStateFlow()
    val lastSettings: AppSettings? get() = settingsSnapshot.value
    /** The route plan for the planner's first frame, as [currentSettings]. */
    val lastRoutePlan: RoutePlan? get() = routePlanSnapshot.value
    @Volatile var lastFavorites: Favorites? = null
        private set

    val settings: Flow<AppSettings> = stores.settings.data.catch { emit(AppSettings()) }
    val routePlan: Flow<RoutePlan> = stores.routePlan.data.catch { emit(RoutePlan()) }
    val recentSearches: Flow<RecentSearches> = stores.recentSearches.data.catch { emit(RecentSearches()) }
    val favorites: Flow<Favorites> = stores.favorites.data.catch { emit(Favorites()) }.onEach { lastFavorites = it }
    /** The announced changes the list of them has shown before, by id */
    val seenServiceUpdateIds: Flow<List<String>> = stores.appFlags.data.map { it.seenServiceUpdateIds }.catch { emit(emptyList()) }

    /** Starts the snapshots' publishers (once per process). Call after the startup gate. */
    fun startPublishing(scope: CoroutineScope) {
        if (!publishing.compareAndSet(false, true)) return
        scope.launch { stores.settings.data.publishInto(settingsSnapshot, AppSettings()) }
        scope.launch { stores.routePlan.data.publishInto(routePlanSnapshot, RoutePlan()) }
        scope.launch { stores.favorites.data.catch { emit(Favorites()) }.collect { lastFavorites = it } }
    }

    // A read error publishes the defaults (as every other reader gets) if nothing was read yet, then reads again, so a
    // transient failure doesn't leave the snapshot behind later changes
    private suspend fun <T : Any> Flow<T>.publishInto(snapshot: MutableStateFlow<T?>, default: T) {
        retryWhen { error, _ ->
            if (error is kotlinx.coroutines.CancellationException) return@retryWhen false
            snapshot.compareAndSet(null, default)
            delay(PUBLISH_RETRY_MS)
            true
        }.collect { snapshot.value = it }
    }

    /** Suspends until both snapshots hold a value (callers bound the wait). */
    suspend fun awaitSnapshots() {
        settingsSnapshot.first { it != null }
        routePlanSnapshot.first { it != null }
    }

    /** A link, shortcut or widget tap is being opened; the planner doesn't prefetch its old plan meanwhile. */
    val linkInProgress = MutableStateFlow(false)

    /** A time for the planner from outside it (a website link); the planner takes it and clears it. Not persisted, as RN. */
    val planTime = kotlinx.coroutines.flow.MutableStateFlow<Pair<java.time.LocalDateTime, com.betterrail.data.routes.DateType>?>(null)

    suspend fun updateSettings(transform: (AppSettings) -> AppSettings) {
        stores.settings.updateData(transform)
    }

    /** The list of announced changes has shown these. A write that fails leaves them new, to be marked the next time. */
    suspend fun markServiceUpdatesSeen(ids: List<String>) {
        try {
            stores.appFlags.updateData { it.copy(seenServiceUpdateIds = seenUpdates(it.seenServiceUpdateIds, ids)) }
        } catch (_: IOException) {
        }
    }

    suspend fun setOrigin(id: String) = stores.routePlan.updateData { it.copy(origin = PlannedStation(id)) }

    suspend fun setDestination(id: String) = stores.routePlan.updateData { it.copy(destination = PlannedStation(id)) }

    suspend fun setRoute(originId: String, destinationId: String) =
        stores.routePlan.updateData { RoutePlan(PlannedStation(originId), PlannedStation(destinationId)) }

    suspend fun switchDirection() = stores.routePlan.updateData { RoutePlan(origin = it.destination, destination = it.origin) }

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
