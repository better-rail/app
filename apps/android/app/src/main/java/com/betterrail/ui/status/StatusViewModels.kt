package com.betterrail.ui.status

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.push.PushSubscriptions
import com.betterrail.data.push.PushSyncStatus
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.pictures.StationPictures
import com.betterrail.data.status.DayType
import com.betterrail.data.status.DeparturesLookup
import com.betterrail.data.status.DeparturesState
import com.betterrail.data.status.OpenState
import com.betterrail.data.status.LineTrainEntry
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.RailLinesRepository
import com.betterrail.data.status.ServiceStatusRepository
import com.betterrail.data.status.ServiceStatusSnapshot
import com.betterrail.data.status.ServiceUpdate
import com.betterrail.data.status.StationEntrance
import com.betterrail.data.status.StationInfo
import com.betterrail.data.status.StationInfoLookup
import com.betterrail.data.status.StationStatus
import com.betterrail.data.status.StationStatusKind
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.StatusMapLine
import com.betterrail.data.status.UserDisruption
import com.betterrail.data.status.UserRoute
import com.betterrail.data.status.alertLevel
import com.betterrail.data.status.closedPlaces
import com.betterrail.data.status.WallClock
import com.betterrail.data.status.currentDayType
import com.betterrail.data.status.dayTypeForStation
import com.betterrail.data.status.stationOpenState
import com.betterrail.data.status.stationStatus
import com.betterrail.data.status.stationStatusKind
import com.betterrail.data.status.statusMapLines
import com.betterrail.data.status.suggestedAlertLineIds
import com.betterrail.data.status.trainList
import com.betterrail.data.status.userDisruptions
import com.betterrail.data.status.userLineIds
import com.betterrail.data.status.userRoutes
import com.betterrail.data.status.wallClockOf
import com.betterrail.data.status.withAlertDays
import com.betterrail.data.status.withAlertLines
import com.betterrail.data.status.withRestoredStationAlert
import com.betterrail.data.status.withStationAlert
import com.betterrail.data.status.withoutStationAlert
import com.betterrail.data.time.IsraelTime
import com.betterrail.data.tracks.RailwayTracks
import com.betterrail.data.tracks.TrackCoordinate
import dagger.assisted.Assisted
import dagger.assisted.AssistedFactory
import dagger.assisted.AssistedInject
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import java.time.LocalDateTime
import javax.inject.Inject
import javax.inject.Singleton

/** The current minute on Israel's clock, re-read at the start of every minute (RN use-now.ts). */
fun israelMinutes(): Flow<LocalDateTime> = flow {
    while (true) {
        val now = IsraelTime.now()
        emit(now)
        delay(60_000L - (now.second * 1000L + now.nano / 1_000_000L))
    }
}

/** The timetable in force: Sunday–Thursday, Friday–Saturday or the night's. */
private fun dayTypes(): Flow<DayType> = israelMinutes().map { currentDayType(it) }.distinctUntilChanged()

private fun favoritePairs(routes: List<FavoriteRoute>) = routes.map { it.originId to it.destinationId }

/**
 * Keeps the last computed status map picture in memory so reopening Service Status draws on the first frame instead of
 * re-routing tracks on [Dispatchers.Default].
 */
@Singleton
class StatusMapPictureCache internal constructor(private val networkProvider: () -> com.betterrail.data.tracks.RailwayNetwork?) {
    @Inject constructor(tracks: RailwayTracks) : this({ tracks.network })

    private data class Key(val rail: RailLines, val snapshot: ServiceStatusSnapshot?, val lineIds: List<String>)
    private data class Entry(val key: Key, val picture: StatusMapPicture)

    private val lock = Any()
    private var last: Entry? = null

    /** Returns the cached picture synchronously when it matches [lineIds] on [rail], or null if it has to be routed. */
    fun peek(rail: RailLines, snapshot: ServiceStatusSnapshot?, lineIds: List<String>): StatusMapPicture? =
        synchronized(lock) {
            last?.takeIf { it.key.rail === rail && it.key.lineIds == lineIds }?.picture
        }

    /** Routes and caches the picture for [lineIds] (without a single-train focus). */
    fun getOrCompute(rail: RailLines, snapshot: ServiceStatusSnapshot?, lineIds: List<String>): StatusMapPicture? {
        val key = Key(rail, snapshot, lineIds)
        synchronized(lock) { last?.takeIf { it.key == key }?.let { return it.picture } }
        val network = networkProvider() ?: return null
        val ranks = rail.map?.ranks.orEmpty()
        val (front, back) = rail.lines.partition { lineIds.isEmpty() || it.id in lineIds }
        val picture = StatusMapPicture(
            lineIds,
            null,
            statusMapLines(front, ranks, snapshot, network, rail),
            statusMapLines(back, ranks, null, network, rail),
        )
        synchronized(lock) { last = Entry(key, picture) }
        return picture
    }

    /** Computes a single-train picture without replacing the cached line picture. */
    fun forTrain(rail: RailLines, snapshot: ServiceStatusSnapshot?, lineIds: List<String>, trainNumber: Int, train: LineTrainEntry?): StatusMapPicture? {
        val network = networkProvider() ?: return null
        val ranks = rail.map?.ranks.orEmpty()
        val (front, back) = rail.lines.partition { lineIds.isEmpty() || it.id in lineIds }
        return StatusMapPicture(
            lineIds,
            trainNumber.takeIf { train != null },
            statusMapLines(front, ranks, snapshot, network, rail, train),
            statusMapLines(back, ranks, null, network, rail),
        )
    }

    /** Computes the picture of an announced change on its [lineIds] without replacing the cached line picture. */
    fun forUpdate(rail: RailLines, lineIds: List<String>, update: ServiceUpdate): StatusMapPicture? {
        val network = networkProvider() ?: return null
        val ranks = rail.map?.ranks.orEmpty()
        val (front, back) = rail.lines.partition { it.id in lineIds }
        return StatusMapPicture(
            lineIds,
            null,
            statusMapLines(front, ranks, null, network, rail, update = update),
            statusMapLines(back, ranks, null, network, rail),
            updateId = update.id,
            closed = update.closedPlaces(front, network),
        )
    }
}

/** Warming the map must not start a second poller alongside the planner's glance. */
internal fun mapSnapshots(
    live: Boolean,
    cached: () -> ServiceStatusSnapshot?,
    updates: Flow<QueryState<ServiceStatusSnapshot>>,
): Flow<ServiceStatusSnapshot?> =
    if (live) updates.map { it.data }.distinctUntilChanged() else flow { emit(cached()) }

/** The Service Status list and a line's screen: the live status, and the rider's own lines. */
@HiltViewModel
class ServiceStatusViewModel @Inject constructor(
    private val repository: ServiceStatusRepository,
    railLines: RailLinesRepository,
    val stations: StationsRepository,
    private val userData: UserDataRepository,
    private val pictures: StatusMapPictureCache,
    val stationPictures: StationPictures,
) : ViewModel() {
    val rail: StateFlow<RailLines> = railLines.current

    private val initialStatus: QueryState<ServiceStatusSnapshot> =
        repository.cachedServiceStatus()?.let { QueryState(data = it) } ?: QueryState(isFetching = true)

    val status: StateFlow<QueryState<ServiceStatusSnapshot>> =
        repository.serviceStatus().stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), initialStatus)

    private val initialUserLineIds: List<String> = run {
        val plan = userData.lastRoutePlan
        val favorites = userData.lastFavorites
        if (plan == null && favorites == null) {
            emptyList()
        } else {
            rail.value.userLineIds(
                userRoutes(plan?.origin?.id, plan?.destination?.id, favoritePairs(favorites?.routes.orEmpty())),
                currentDayType(IsraelTime.now()),
            )
        }
    }

    /** The rider's lines (the route being planned, the favourites) on the timetable in force, in that order */
    val userLineIds: StateFlow<List<String>> = combine(rail, userData.routePlan, userData.favorites, dayTypes()) { rail, plan, favorites, dayType ->
        rail.userLineIds(userRoutes(plan.origin?.id, plan.destination?.id, favoritePairs(favorites.routes)), dayType)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), initialUserLineIds)

    /** The announced changes the list of them has shown before: any other puts a badge on its tab. Null until read. */
    val seenUpdateIds: StateFlow<List<String>?> = userData.seenServiceUpdateIds.map<List<String>, List<String>?> { it }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** The list of announced changes is showing these */
    fun markUpdatesSeen(ids: List<String>) {
        viewModelScope.launch { userData.markServiceUpdatesSeen(ids) }
    }

    fun refresh() = repository.refreshServiceStatus()

    /** Where the map goes for a station's card */
    fun stationOnMap(stationId: String): StatusMapLine.End? = stations[stationId]?.let { station ->
        station.lat?.let { lat -> station.lon?.let { lon -> StatusMapLine.End(stationId, TrackCoordinate(lat, lon), isRunning = true) } }
    }

    /** The ways into a station, from its page in [locale], and the time, which tells the ones that are open; empty without its page */
    fun entrances(stationId: String, locale: String): Flow<Pair<List<StationEntrance>, WallClock>> =
        combine(repository.stationInfo(stationId, locale), israelMinutes()) { info, now ->
            info.data?.info?.takeIf { it.closed == null }?.entrances.orEmpty() to wallClockOf(now)
        }

    /** Already-routed picture for [lineIds], if cached: lets the map draw on its first frame without waiting for IO/Default. */
    fun cachedMapPicture(lineIds: List<String>, trainNumber: Int? = null, update: ServiceUpdate? = null): StatusMapPicture? =
        if (trainNumber == null && update == null) pictures.peek(rail.value, status.value.data, lineIds) else null

    /** The announced change that is open, as it last was: here it outlives a turn of the phone. */
    var lastUpdate by mutableStateOf<ServiceUpdate?>(null)

    /** The announced change with this id, while there is one; null asks for none. */
    fun updateOnMap(updateId: String?): Flow<ServiceUpdate?> =
        if (updateId == null) {
            flowOf(null)
        } else {
            repository.serviceStatus().map { status -> status.data?.updates?.firstOrNull { it.id == updateId } }.distinctUntilChanged()
        }

    /**
     * These lines over the rest of the network, or all of it when there are none, drawn again as the status or the catalogue changes; with
     * a [trainNumber], that train of the one line. A train that is over drops out of the status and stays as it was. With an
     * [update], its lines as they run while it lasts.
     */
    fun mapPicture(lineIds: List<String>, trainNumber: Int?, live: Boolean, update: ServiceUpdate? = null): Flow<StatusMapPicture> {
        if (update != null) return rail.mapNotNull { pictures.forUpdate(it, lineIds, update) }.flowOn(Dispatchers.Default)
        var train: LineTrainEntry? = null
        val snapshots = mapSnapshots(live, repository::cachedServiceStatus, repository.serviceStatus())
        return combine(rail, snapshots, ::Pair).mapNotNull { (rail, snapshot) ->
            if (trainNumber != null) {
                snapshot?.lines?.firstOrNull { it.lineId in lineIds }?.trainList()?.entries?.firstOrNull { it.train.trainNumber == trainNumber }?.let { train = it }
                pictures.forTrain(rail, snapshot, lineIds, trainNumber, train)
            } else {
                pictures.getOrCompute(rail, snapshot, lineIds)
            }
        }.flowOn(Dispatchers.Default)
    }
}

/**
 * A glance at the status: the planner's icon, coloured by the worst trouble on the rider's own routes, and the route
 * list's disruption card, from the same snapshot.
 */
@HiltViewModel
class ServiceStatusBannerViewModel @Inject constructor(
    repository: ServiceStatusRepository,
    railLines: RailLinesRepository,
    val stations: StationsRepository,
    userData: UserDataRepository,
) : ViewModel() {
    val rail: StateFlow<RailLines> = railLines.current

    val snapshot: StateFlow<ServiceStatusSnapshot?> = repository.serviceStatus(background = true).map { it.data }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** The worst disruption in the rider's way as a traffic light (iOS `UserLines.alertLevel`); null while there is none */
    val alertLevel: StateFlow<ServiceStatusLevel?> = combine(
        rail, snapshot, userData.routePlan, userData.favorites, dayTypes(),
    ) { rail, snapshot, plan, favorites, dayType ->
        rail.alertLevel(snapshot?.lines, userRoutes(plan.origin?.id, plan.destination?.id, favoritePairs(favorites.routes)), dayType)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** The disruptions in the way between the two stations, worst first */
    fun disruptions(rail: RailLines, snapshot: ServiceStatusSnapshot?, originId: String, destinationId: String): List<UserDisruption> =
        rail.userDisruptions(snapshot?.lines, listOf(UserRoute(originId, destinationId)))
}

/** Everything a station's card shows about how the station is doing right now (RN use-station-card-status.ts). */
data class StationCardUi(
    val dayType: DayType,
    val snapshot: ServiceStatusSnapshot?,
    val info: StationInfo?,
    val infoLoading: Boolean,
    val infoError: Boolean,
    val departures: DeparturesState,
    val now: LocalDateTime,
    val status: StationStatus,
    val kind: StationStatusKind?,
    val clock: WallClock,
    /** Null while the station's page loads */
    val openState: OpenState?,
)

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel(assistedFactory = StationCardViewModel.Factory::class)
class StationCardViewModel @AssistedInject constructor(
    @Assisted val stationId: String,
    private val repository: ServiceStatusRepository,
    railLines: RailLinesRepository,
    val stations: StationsRepository,
) : ViewModel() {
    @AssistedFactory
    interface Factory {
        fun create(stationId: String): StationCardViewModel
    }

    val rail: StateFlow<RailLines> = railLines.current

    /** The app language, from the screen: the station's page comes in it */
    private val locale = MutableStateFlow<String?>(null)

    fun setLocale(code: String) {
        locale.value = code
    }

    private val info: Flow<QueryState<StationInfoLookup>> = locale.filterNotNull().flatMapLatest { repository.stationInfo(stationId, it) }

    private val departures: Flow<QueryState<DeparturesLookup>> = repository.departures(stationId)

    private fun departuresState(state: QueryState<DeparturesLookup>): DeparturesState = when {
        state.data != null -> state.data.departures?.let(DeparturesState::Loaded) ?: DeparturesState.Unavailable
        state.error != null && !state.isFetching -> DeparturesState.Unavailable
        else -> DeparturesState.Loading
    }

    val ui: StateFlow<StationCardUi> = combine(rail, repository.serviceStatus(), info, departures, israelMinutes()) { rail, status, info, departures, now ->
        val snapshot = status.data
        val departuresState = departuresState(departures)
        // The timetable the status is worked out from: today's, unless no line calls today. Every minute, so a card
        // left open across the service day's change (04:30) moves to the new day's timetable
        val dayType = rail.dayTypeForStation(stationId, now)
        val stationStatus = rail.stationStatus(snapshot, stationId, dayType, departuresState, now)
        val page = info.data?.info
        val infoLoading = info.data == null && info.error == null
        val clock = wallClockOf(now)
        StationCardUi(
            dayType = dayType,
            snapshot = snapshot,
            info = page,
            infoLoading = infoLoading,
            infoError = info.data == null && info.error != null,
            departures = departuresState,
            now = now,
            status = stationStatus,
            kind = stationStatusKind(stationStatus, page?.closed != null),
            clock = clock,
            openState = when {
                page != null -> stationOpenState(page.entrances, clock)
                infoLoading -> null
                else -> OpenState.Unknown
            },
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), initial())

    private fun initial(): StationCardUi {
        val now = IsraelTime.now()
        val rail = rail.value
        val dayType = rail.dayTypeForStation(stationId, now)
        val status = rail.stationStatus(null, stationId, dayType, DeparturesState.Loading, now)
        return StationCardUi(dayType, null, null, true, false, DeparturesState.Loading, now, status, null, wallClockOf(now), null)
    }

    fun retryInfo() = repository.retryStationInfo(stationId)
}

/** The station alerts list in the settings, and its sync with the server. */
@HiltViewModel
class NotificationsViewModel @Inject constructor(
    private val userData: UserDataRepository,
    private val subscriptions: PushSubscriptions,
    railLines: RailLinesRepository,
    val stations: StationsRepository,
) : ViewModel() {
    val rail: StateFlow<RailLines> = railLines.current

    /** Null until read, so a screen doesn't flash its empty state */
    val settings: StateFlow<AppSettings?> = userData.settings.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    val plannedStationIds: StateFlow<Pair<String?, String?>> = userData.routePlan
        .map { it.origin?.id to it.destination?.id }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null to null)

    val favorites: StateFlow<List<FavoriteRoute>> = userData.favorites.map { it.routes }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    val syncStatus: StateFlow<Map<String, PushSyncStatus>> = subscriptions.status

    private fun update(transform: (AppSettings) -> AppSettings) {
        viewModelScope.launch { userData.updateSettings(transform) }
    }

    fun followStation(stationId: String) {
        viewModelScope.launch {
            val plan = userData.routePlan.first()
            val routes = userRoutes(plan.origin?.id, plan.destination?.id, userData.favorites.first().routes.map { it.originId to it.destinationId })
            val lineIds = rail.value.suggestedAlertLineIds(stationId, routes)
            userData.updateSettings { it.copy(stationAlerts = it.stationAlerts.withStationAlert(stationId, lineIds)) }
        }
    }

    fun unfollowStation(stationId: String) = update { it.copy(stationAlerts = it.stationAlerts.withoutStationAlert(stationId)) }

    fun restoreStationAlert(alert: com.betterrail.data.prefs.StationAlert, atIndex: Int? = null) =
        update { it.copy(stationAlerts = it.stationAlerts.withRestoredStationAlert(alert, atIndex)) }

    fun setAlertLines(stationId: String, lineIds: List<String>?) = update { it.copy(stationAlerts = it.stationAlerts.withAlertLines(stationId, lineIds)) }

    fun setAlertDays(stationId: String, dayTypes: List<DayType>?) = update { it.copy(stationAlerts = it.stationAlerts.withAlertDays(stationId, dayTypes)) }

    /** Lists kept while notifications were off reach the server now, without waiting for a change. */
    fun syncAll() = subscriptions.syncAll()
}
