package com.betterrail.ui.routedetails

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.RouteRepository
import com.betterrail.data.routes.findSelectedRoute
import com.betterrail.data.routes.refreshRoute
import com.betterrail.ui.navigation.RouteDetailsKey
import dagger.assisted.Assisted
import dagger.assisted.AssistedFactory
import dagger.assisted.AssistedInject
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import java.time.LocalDateTime

data class RouteDetailsState(val route: RouteItem? = null, val failed: Boolean = false)

@HiltViewModel(assistedFactory = RouteDetailsViewModel.Factory::class)
class RouteDetailsViewModel @AssistedInject constructor(
    @Assisted val key: RouteDetailsKey,
    private val routes: RouteRepository,
    private val userData: UserDataRepository,
) : ViewModel() {

    @AssistedFactory
    interface Factory {
        fun create(key: RouteDetailsKey): RouteDetailsViewModel
    }

    private val favoriteId = key.originId + key.destinationId
    private val departure = LocalDateTime.parse(key.departureTime)
    private val initial = routes.cached(key.originId, key.destinationId, departure, key.trainNumbers, key.viaStationId)

    /** Starts from the list's route (RN initialData), then follows the day's live data, refreshed every minute. */
    val state: StateFlow<RouteDetailsState> =
        routes.day(key.originId, key.destinationId, departure, key.viaStationId).map { query ->
            val day = query.data.orEmpty()
            val route = refreshRoute(initial, query.data?.let { findSelectedRoute(it, departure, key.trainNumbers) }, day)
            RouteDetailsState(route, failed = route == null && !query.isFetching && (query.error != null || query.data != null))
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), RouteDetailsState(initial))

    val isFavorite: StateFlow<Boolean> = userData.favorites.map { f -> f.routes.any { it.id == favoriteId } }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)

    val settings: StateFlow<AppSettings> = userData.settings.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), AppSettings())

    /** The key for the faster train the screen recommends; the screen replaces itself with it. */
    fun overtakingRouteKey(): RouteDetailsKey? {
        val overtaking = state.value.route?.overtakenBy ?: return null
        return key.copy(departureTime = overtaking.departureTime.toString(), trainNumbers = overtaking.trainNumbers)
    }

    fun toggleFavorite(): Boolean {
        val adding = !isFavorite.value
        viewModelScope.launch {
            if (adding) userData.addFavorite(FavoriteRoute(favoriteId, key.originId, key.destinationId))
            else userData.removeFavorite(favoriteId)
        }
        return adding
    }
}
