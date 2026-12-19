package com.betterrail.ui.map

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.ride.RideState
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.RouteListItem
import com.betterrail.data.routes.RouteRepository
import com.betterrail.data.routes.initialScrollIndex
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.tracks.RailwayNetwork
import com.betterrail.data.tracks.RouteMapJourney
import com.betterrail.ui.navigation.RouteDetailsKey
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.transformLatest
import kotlinx.coroutines.withContext
import java.time.LocalDateTime
import javax.inject.Inject

/** What the map draws when no route details are open: the next train of the planner's trip or of the open list. */
@HiltViewModel
class RouteMapViewModel @Inject constructor(
    private val routes: RouteRepository,
    private val stations: StationsRepository,
    rides: RideRepository,
    @ApplicationContext private val context: Context,
) : ViewModel() {
    val ride: StateFlow<RideState> = rides.rides

    private val search = MutableStateFlow<MapSearch?>(null)

    fun show(search: MapSearch?) {
        this.search.value = search
    }

    /** The train the route list would open on; the last one stays until the next search lands */
    @OptIn(ExperimentalCoroutinesApi::class)
    val plannedRoute: StateFlow<RouteItem?> = search.transformLatest { search ->
        if (search == null) emit(null) else emit(withContext(Dispatchers.Default) { nextTrain(search) })
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** The planner's search, shared with its prefetch and the list */
    private suspend fun nextTrain(search: MapSearch): RouteItem? {
        val (originId, destinationId, time, dateType) = search
        if (originId == destinationId) return null
        val result = routes.peekSearch(originId, destinationId, time)
            ?: routes.takeIf { it.prefetchSearch(originId, destinationId, time) }?.peekSearch(originId, destinationId, time)
            ?: return null
        // The map draws the picked stations' line, so an open station's night trains are dropped before picking: the
        // closest train may be one of them, with none of the asked ones after it
        val data = routes.organized(listOf(result)).filter { it !is RouteListItem.AlternativeHeader && (it as? RouteListItem.Route)?.route?.alternative == null }
        val start = initialScrollIndex(data, time, dateType) ?: 0
        return data.drop(start).firstNotNullOfOrNull { (it as? RouteListItem.Route)?.route }
    }

    /** The route as the list handed it to its details, for when the details are under another screen */
    fun cachedRoute(key: RouteDetailsKey): RouteItem? =
        runCatching { LocalDateTime.parse(key.departureTime) }.getOrNull()
            ?.let { routes.cached(key.originId, key.destinationId, it, key.trainNumbers, key.viaStationId) }

    // Half a megabyte of JSON, read once and only when a map has a route to draw
    private val network by lazy {
        runCatching { RailwayNetwork(context.assets.open("railway-network.json").use { it.readBytes().decodeToString() }) }.getOrNull()
    }

    /** Routing along the tracks takes a moment, so it stays off the main thread */
    suspend fun journey(key: RouteMapJourney.Key): RouteMapJourney =
        withContext(Dispatchers.Default) { RouteMapJourney(key, { stations[it.toString()] }, network) }
}
