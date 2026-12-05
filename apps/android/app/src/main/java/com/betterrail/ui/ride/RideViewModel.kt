package com.betterrail.ui.ride

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.ride.ArrivalAlarms
import com.betterrail.data.ride.EnableAlarmResult
import com.betterrail.data.ride.RideMessage
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.ride.RideState
import com.betterrail.data.routes.RouteItem
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import javax.inject.Inject

/** The live ride for any screen that shows or starts one. */
@HiltViewModel
class RideViewModel @Inject constructor(
    private val rides: RideRepository,
    private val alarms: ArrivalAlarms,
) : ViewModel() {
    val ride: StateFlow<RideState> = rides.rides
    val events: SharedFlow<RideMessage> = rides.events

    /** The permission checks are binder calls, so they run off the main thread (the screen opening doesn't wait for them). */
    fun refreshPermissions() {
        viewModelScope.launch(Dispatchers.IO) { rides.refreshPermissions() }
    }

    fun startRide(route: RouteItem) = rides.startRide(route)

    fun stopRide(rideId: String) = rides.stopRideAsync(rideId)

    fun cancelStart() = rides.cancelStart()

    /** Stops the current ride, then starts this one (the "start a new ride" choice). */
    fun replaceRide(rideId: String, route: RouteItem) = rides.replaceRide(rideId, route)

    fun enableAlarm(leadMinutes: Int, onResult: (EnableAlarmResult) -> Unit) = viewModelScope.launch { onResult(alarms.enable(leadMinutes)) }

    fun toggleAlarmStop(train: Int, onResult: (EnableAlarmResult?) -> Unit) = viewModelScope.launch { onResult(alarms.toggleStop(train)) }

    fun disableAlarm() = viewModelScope.launch { alarms.disable() }
}
