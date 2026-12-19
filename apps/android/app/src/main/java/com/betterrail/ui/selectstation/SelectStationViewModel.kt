package com.betterrail.ui.selectstation

import com.betterrail.PerfTrace
import com.betterrail.data.telemetry.Analytics

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.routes.RouteRepository
import com.betterrail.data.stations.Station
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.navigation.RouteDetailsKey
import com.betterrail.ui.navigation.SelectStationKey
import com.betterrail.ui.navigation.SelectionType
import com.betterrail.ui.navigation.withPick
import dagger.assisted.Assisted
import dagger.assisted.AssistedFactory
import dagger.assisted.AssistedInject
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import java.time.LocalDateTime

data class RecentStation(val station: Station, val updatedAt: Long)

@HiltViewModel(assistedFactory = SelectStationViewModel.Factory::class)
class SelectStationViewModel @AssistedInject constructor(
    @Assisted val key: SelectStationKey,
    private val stations: StationsRepository,
    private val userData: UserDataRepository,
    private val routes: RouteRepository,
    savedState: SavedStateHandle,
) : ViewModel() {

    @AssistedFactory
    interface Factory {
        fun create(key: SelectStationKey): SelectStationViewModel
    }

    // Kept across a process death, as the search field shows it
    val query: MutableStateFlow<String> = savedState.getMutableStateFlow("query", "")

    /** The query [results] were last computed for (read by the keystroke trace) */
    @Volatile var searchedQuery: String? = null
        private set

    /** Via mode lists only the change stations; otherwise the search results (empty until the rider types). */
    val results: StateFlow<List<Station>> = query.map { q ->
        if (key.selection == SelectionType.Via) key.stationIds.mapNotNull { stations[it] } else PerfTrace.section("BR:stationSearch") { stations.search(q) }
            .also { searchedQuery = q }
    }.stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    /** Most recent first, live; stations no longer in the list are skipped. */
    val recents: StateFlow<List<RecentStation>> = userData.recentSearches.map { recent ->
        recent.entries.sortedByDescending { it.updatedAt }.mapNotNull { e -> stations[e.id]?.let { RecentStation(it, e.updatedAt) } }.take(6)
    }.stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    /** Null until the store loads, so the keyboard decision waits for the real count. */
    val favorites: StateFlow<List<FavoriteRoute>?> = userData.favorites.map { f ->
        f.routes.filter { stations[it.originId] != null && stations[it.destinationId] != null }
    }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    val recentCount: StateFlow<Int> = userData.recentSearches.map { it.entries.size }.stateIn(viewModelScope, SharingStarted.Eagerly, 0)

    private val _replacing = MutableStateFlow<String?>(null)
    /** The change station whose route is being fetched */
    val replacing: StateFlow<String?> = _replacing.asStateFlow()

    init {
        // Warm the change-station options so a pick doesn't wait on the multi-leg search (RN prefetchChangeStations)
        key.replacing?.let { current ->
            routes.prefetchVia(
                current.originId,
                current.destinationId,
                LocalDateTime.parse(current.departureTime),
                key.stationIds.filter { it != key.currentStationId },
            )
        }
    }

    fun station(id: String) = stations[id]

    /**
     * Picks an origin or destination; returns when it's saved, so the screen can close. From a route list, the planner
     * takes that list's stations with the pick; returns the stations picked.
     */
    suspend fun pick(station: Station): Pair<String, String>? = coroutineScope {
        // Recent history is best-effort so a secondary store error can't cancel picking the station
        val saveRecent = async {
            try {
                userData.saveRecentSearch(station.id)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Leave recent history unchanged on a recoverable storage error
            }
        }
        val list = key.list
        val picked = if (list == null) {
            if (key.selection == SelectionType.Origin) userData.setOrigin(station.id) else userData.setDestination(station.id)
            null
        } else {
            list.withPick(key.selection, station.id).also { (o, d) -> userData.setRoute(o, d) }
        }
        saveRecent.await()
        picked
    }

    suspend fun pickFavorite(route: FavoriteRoute): Pair<String, String> {
        Analytics.track("favorite_route_selected")
        userData.setRoute(route.originId, route.destinationId)
        return route.originId to route.destinationId
    }

    fun removeRecent(id: String) = viewModelScope.launch { userData.removeRecentSearch(id) }
    fun renameFavorite(id: String, label: String) = viewModelScope.launch { userData.renameFavorite(id, label) }
    fun deleteFavorite(id: String) = viewModelScope.launch { userData.removeFavorite(id) }
    fun reorderFavorites(ids: List<String>) = viewModelScope.launch {
        Analytics.track("favorite_routes_reordered")
        userData.reorderFavorites(ids)
    }

    /** The route re-planned through `stationId`, as a key for route details; null when no train goes that way. */
    suspend fun routeVia(stationId: String): RouteDetailsKey? {
        val current = key.replacing ?: return null
        _replacing.value = stationId
        return try {
            routes.routeVia(current.originId, current.destinationId, LocalDateTime.parse(current.departureTime), stationId)?.let {
                current.copy(departureTime = it.departureTime.toString(), trainNumbers = it.trainNumbers, viaStationId = stationId)
            }
        } catch (e: Exception) {
            if (e is kotlinx.coroutines.CancellationException) throw e
            null
        } finally {
            _replacing.value = null
        }
    }
}
