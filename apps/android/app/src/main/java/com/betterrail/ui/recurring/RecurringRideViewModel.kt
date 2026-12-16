package com.betterrail.ui.recurring

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.prefs.RecurringRide
import com.betterrail.data.recurring.RecurringRidesRepository
import com.betterrail.data.stations.StationsRepository
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import java.time.LocalDateTime
import javax.inject.Inject

@HiltViewModel
class RecurringRideViewModel @Inject constructor(
    private val recurring: RecurringRidesRepository,
    val stations: StationsRepository,
) : ViewModel() {
    /** Null until the saved rides load, so the sheet never starts from an empty list by mistake */
    val rides: StateFlow<List<RecurringRide>?> = recurring.rides.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    fun dayAvailability(originId: Int, destinationId: Int, departureTime: String, viaStationId: Int?): Flow<List<Boolean?>> =
        recurring.dayAvailability(originId.toString(), destinationId.toString(), departureTime, viaStationId).map { it.data.orEmpty() }

    fun dateHasTrain(originId: Int, destinationId: Int, departureAt: LocalDateTime, viaStationId: Int?, enabled: Boolean): Flow<Boolean?> =
        if (!enabled) flowOf(null) else recurring.dateHasTrain(originId.toString(), destinationId.toString(), departureAt, viaStationId).map { it.data }

    fun save(ride: RecurringRide) = viewModelScope.launch { recurring.save(ride) }

    fun remove(id: String) = viewModelScope.launch { recurring.remove(id) }

    fun setEnabled(id: String, enabled: Boolean) = viewModelScope.launch { recurring.setEnabled(id, enabled) }

    fun pruneExpired() = viewModelScope.launch { recurring.pruneExpired() }
}
