package com.betterrail.ui.routedetails

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.prefs.RecurringRide
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.recurring.RecurringRidesRepository
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.RouteRepository
import com.betterrail.data.routes.findSelectedRoute
import com.betterrail.data.routes.refreshRoute
import com.betterrail.data.trainpictures.TrainPictures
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
    private val rides: RideRepository,
    recurring: RecurringRidesRepository,
    private val userData: UserDataRepository,
    val trainPictures: TrainPictures,
) : ViewModel() {

    @AssistedFactory
    interface Factory {
        fun create(key: RouteDetailsKey): RouteDetailsViewModel
    }

    private val departure = LocalDateTime.parse(key.departureTime)
    // The list's route (RN initialData), or the ride's when the active ride opened this screen
    private val initial = routes.cached(key.originId, key.destinationId, departure, key.trainNumbers, key.viaStationId)
        ?: rides.value.route?.takeIf { it.departureTime == departure && it.trainNumbers == key.trainNumbers }

    /** Starts from the initial route, then follows the day's live data, refreshed every minute. */
    val state: StateFlow<RouteDetailsState> =
        routes.day(key.originId, key.destinationId, departure, key.viaStationId).map { query ->
            val day = query.data.orEmpty()
            val fresh = query.data?.let { findSelectedRoute(it, departure, key.trainNumbers) }
            // A ride on this route follows the same fresh data (RN useRideRoute's refetch)
            fresh?.let { rides.setRoute(it.copy(viaStationId = key.viaStationId)) }
            val route = refreshRoute(initial, fresh, day)
            RouteDetailsState(route, failed = route == null && !query.isFetching && (query.error != null || query.data != null))
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), RouteDetailsState(initial))

    val recurringRides: StateFlow<List<RecurringRide>> = recurring.rides.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    /** From the second open with a change station to pick. False until the settings load, so there's no flash of it */
    val showChangeStationTip: StateFlow<Boolean> =
        userData.settings.map { !it.seenChangeStationTip && it.changeStationRouteOpens >= 2 }
            .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)

    // Once per screen: coming back from the picker isn't another open
    private var countedChangeStationOpen = false

    fun countChangeStationOpen() {
        if (countedChangeStationOpen) return
        countedChangeStationOpen = true
        viewModelScope.launch { userData.updateSettings { it.copy(changeStationRouteOpens = minOf(it.changeStationRouteOpens + 1, 2)) } }
    }

    fun markChangeStationTipSeen() = viewModelScope.launch {
        if (userData.lastSettings?.seenChangeStationTip != true) userData.updateSettings { it.copy(seenChangeStationTip = true) }
    }

    /** The key for the faster train the screen recommends; the screen replaces itself with it. */
    fun overtakingRouteKey(): RouteDetailsKey? {
        val overtaking = state.value.route?.overtakenBy ?: return null
        return key.copy(departureTime = overtaking.departureTime.toString(), trainNumbers = overtaking.trainNumbers)
    }
}
