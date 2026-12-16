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
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import javax.inject.Inject

data class AlarmOutcome(val result: EnableAlarmResult, val leadMinutes: Int)

/** The live ride for any screen that shows or starts one. */
@HiltViewModel
class RideViewModel @Inject constructor(
    private val rides: RideRepository,
    private val alarms: ArrivalAlarms,
) : ViewModel() {
    val ride: StateFlow<RideState> = rides.rides
    val events: SharedFlow<RideMessage> = rides.events

    /** The permission checks are binder calls, so they run off the main thread (the screen opening doesn't wait for them). */
    fun refreshPermissions() = rides.refreshPermissionsInBackground()

    fun startRide(route: RouteItem) = rides.startRide(route)

    fun stopRide(rideId: String) = rides.stopRideAsync(rideId)

    fun cancelStart() = rides.cancelStart()

    /** Stops the current ride, then starts this one (the "start a new ride" choice). */
    fun replaceRide(rideId: String, route: RouteItem) = rides.replaceRide(rideId, route)

    private val _alarmResult = MutableStateFlow<AlarmOutcome?>(null)
    /** An alarm change that needs telling (too late, denied, …); kept here, so a screen recreated meanwhile still shows it */
    val alarmResult: StateFlow<AlarmOutcome?> = _alarmResult.asStateFlow()

    fun enableAlarm(leadMinutes: Int) = viewModelScope.launch { report(alarms.enable(leadMinutes), leadMinutes) }

    /** [leadMinutes] is the alarm's lead time when the stop was toggled, for the "too late" message */
    fun toggleAlarmStop(train: Int, leadMinutes: Int?) = viewModelScope.launch {
        val result = alarms.toggleStop(train) ?: return@launch
        if (leadMinutes != null) report(result, leadMinutes)
    }

    private fun report(result: EnableAlarmResult, leadMinutes: Int) {
        if (result != EnableAlarmResult.Enabled) _alarmResult.value = AlarmOutcome(result, leadMinutes)
    }

    fun dismissAlarmResult() {
        _alarmResult.value = null
    }

    fun disableAlarm() = viewModelScope.launch { alarms.disable() }
}
