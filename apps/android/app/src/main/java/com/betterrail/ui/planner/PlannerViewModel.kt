package com.betterrail.ui.planner

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.routes.DateType
import com.betterrail.data.stations.Station
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.map.MapSearch
import com.betterrail.ui.navigation.RouteListKey
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import com.betterrail.data.routes.RouteRepository
import java.time.Duration
import java.time.LocalDateTime
import javax.inject.Inject

data class PlannerState(
    val origin: Station? = null,
    val destination: Station? = null,
    /** A time the rider picked, or null for "now", resolved when they tap Find */
    val date: LocalDateTime? = null,
    val dateType: DateType = DateType.Departure,
    val loaded: Boolean = false,
)

@HiltViewModel
class PlannerViewModel @Inject constructor(
    private val userData: UserDataRepository,
    private val stations: StationsRepository,
    private val routes: RouteRepository,
    private val savedState: SavedStateHandle,
) : ViewModel() {

    // The picked time and mode survive a process death, as the rider left them (a time since passed means "now")
    private val date = MutableStateFlow(
        savedState.get<String>(KEY_DATE)?.let { runCatching { LocalDateTime.parse(it) }.getOrNull() }?.takeIf { it.isAfter(IsraelTime.now()) },
    )
    // "Now" as the prefetch keyed it; Find reuses it while it's recent, so the list finds the prefetched search
    private val nowAnchor = MutableStateFlow(IsraelTime.now())
    private var prefetch: Job? = null
    // The search the prefetch last ran, kept while the planner is covered by another screen (the station picker, the
    // list) or the activity only paused (a dialog, a link arriving): coming back to an unchanged planner doesn't search
    // again. Leaving the app clears it.
    private val prefetched = MutableStateFlow<Triple<String, String, LocalDateTime>?>(null)
    // The searches run ahead for "now": once "now" has moved on and its search is in, the earlier ones are let go
    private var nowSearches = emptyList<Triple<String, String, LocalDateTime>>()
    private val dateType = MutableStateFlow(DateType.entries.find { it.value == savedState.get<String>(KEY_DATE_TYPE) } ?: DateType.Departure)
    // Saved too: a process death in the background still counts toward the hour that resets a picked time
    private var backgroundedAt: Long? = savedState.get<Long>(KEY_BACKGROUNDED_AT)

    val state: StateFlow<PlannerState> = combine(userData.routePlan, date, dateType) { plan, date, type ->
        PlannerState(stations[plan.origin?.id], stations[plan.destination?.id], date, type, loaded = true)
        // The plan the app's startup already read, so the first frame is the whole planner rather than its background
    }.stateIn(
        viewModelScope,
        SharingStarted.WhileSubscribed(5_000),
        userData.lastRoutePlan?.let { PlannerState(stations[it.origin?.id], stations[it.destination?.id], date.value, dateType.value, loaded = true) }
            ?: PlannerState(),
    )

    /** The search Find would run, which the map layout draws the next train of: the prefetch's own key */
    val plannedSearch: StateFlow<MapSearch?> = combine(userData.routePlan, date, nowAnchor, dateType) { plan, picked, now, type ->
        val origin = plan.origin?.id
        val destination = plan.destination?.id
        if (origin == null || destination == null || origin == destination) null else MapSearch(origin, destination, picked ?: now, type)
        // Kept current while another screen covers the planner, so coming back doesn't blank the map for a moment
    }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    // A date type change uses the same timetable but opens it at a different row.
    internal val preparedSearch = combine(plannedSearch, prefetched) { plan, ready ->
        if (plan == null || ready != Triple(plan.originId, plan.destinationId, plan.time)) null
        else RouteListKey(plan.originId, plan.destinationId, plan.time.toString(), plan.dateType.value)
    }.distinctUntilChanged()

    init {
        viewModelScope.launch { date.collect { savedState[KEY_DATE] = it?.toString() } }
        viewModelScope.launch { dateType.collect { savedState[KEY_DATE_TYPE] = it.value } }
        viewModelScope.launch {
            userData.planTime.collect { linked ->
                val (time, type) = linked ?: return@collect
                userData.planTime.value = null
                setDate(time, type)
            }
        }
    }

    fun switchDirection() = viewModelScope.launch { userData.switchDirection() }

    /** A past time is taken as "now", as the RN picker's minimum date */
    fun setDate(value: LocalDateTime, type: DateType) {
        date.value = value.takeIf { it.isAfter(IsraelTime.now()) }
        dateType.value = type
    }

    /** The picker dismissed with the date untouched: the picked time, or "now", stays as it is */
    fun setDateType(type: DateType) {
        dateType.value = type
    }

    fun resetDate() {
        date.value = null
    }

    /**
     * The search time for Find: the picked time, or for "now" the time the prefetch searched with, so the list
     * opens on that cached search. The prefetch timer keeps it recent; only a stale anchor moves here.
     */
    fun requestTime(): LocalDateTime {
        date.value?.let { return it }
        nowAnchor.value = refreshedAnchor(nowAnchor.value, IsraelTime.now(), MAX_ANCHOR_AGE)
        return nowAnchor.value
    }

    private fun refreshNow(now: LocalDateTime) {
        nowAnchor.value = refreshedAnchor(nowAnchor.value, now, NOW_TOLERANCE)
    }

    /**
     * While the planner is resumed with both stations set, runs the route list's search ahead of time under the
     * same key, re-keyed when the stations or date change. No retry and silent on failure, as the RN prefetch.
     */
    fun startPrefetch() {
        prefetch?.cancel()
        prefetch = viewModelScope.launch {
            // Keeps "now" current while the planner stays open
            launch {
                while (true) {
                    refreshNow(IsraelTime.now())
                    delay(30_000)
                }
            }
            combine(userData.routePlan, date, nowAnchor, userData.linkInProgress) { plan, picked, now, link ->
                (Triple(plan.origin?.id, plan.destination?.id, picked ?: now) to (picked == null)).takeUnless { link }
            }
                .distinctUntilChanged()
                .collectLatest { planned ->
                    // A link being opened replaces the plan and the screen: nothing to search for the old one
                    val (origin, destination, time) = planned?.first ?: return@collectLatest
                    if (origin == null || destination == null || origin == destination) return@collectLatest
                    val key = Triple(origin, destination, time)
                    if (key == prefetched.value) return@collectLatest
                    // A cancelled or failed attempt must not suppress the next prefetch.
                    prefetched.value = null
                    // Bounded: with no connection none of them comes in, and none is let go
                    if (planned.second && key !in nowSearches) nowSearches = (nowSearches + key).takeLast(MAX_NOW_SEARCHES)
                    if (!routes.prefetchSearch(origin, destination, time)) return@collectLatest
                    prefetched.value = key
                    // An idle planner's "now" moves every two minutes; Find only ever asks for the newest one
                    if (planned.second) {
                        val (current, passed) = nowSearches.partition { it.third == time }
                        nowSearches = current
                        passed.forEach { (o, d, t) -> routes.abandonSearch(o, d, t) }
                    }
                }
        }
    }

    internal companion object {
        private const val KEY_DATE = "date"
        private const val KEY_DATE_TYPE = "dateType"
        private const val KEY_BACKGROUNDED_AT = "backgroundedAt"
        /** An hour of an idle planner's searches for "now" */
        private const val MAX_NOW_SEARCHES = 30

        /** "Now" moves on once it's [maxAge] old, or at once when the clock went back past it. */
        fun refreshedAnchor(anchor: LocalDateTime, now: LocalDateTime, maxAge: Duration): LocalDateTime =
            if (now.isBefore(anchor) || Duration.between(anchor, now) >= maxAge) now else anchor

        private val NOW_TOLERANCE: Duration = Duration.ofMinutes(2)
        // Beyond what the 30 s timer allows while the planner is open
        private val MAX_ANCHOR_AGE: Duration = Duration.ofMinutes(5)
    }

    fun stopPrefetch() {
        prefetch?.cancel()
        prefetch = null
    }

    fun onBackground() {
        backgroundedAt = System.currentTimeMillis()
        savedState[KEY_BACKGROUNDED_AT] = backgroundedAt
    }

    /** The app left the foreground: back on the planner, it searches again (RN refetches on app focus). */
    fun onAppBackground() {
        prefetched.value = null
    }

    /** A date picked long ago is stale: after an hour in the background the planner returns to "now". */
    fun onForeground() {
        val since = backgroundedAt ?: return
        if (Duration.ofMillis(System.currentTimeMillis() - since).toHours() >= 1) date.value = null
        backgroundedAt = null
        savedState.remove<Long>(KEY_BACKGROUNDED_AT)
    }
}
