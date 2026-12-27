package com.betterrail.ui.routelist

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.PerfTrace
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.prefs.Favorites
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.routes.RouteListItem
import com.betterrail.data.routes.RouteListWarning
import com.betterrail.data.routes.RouteRepository
import com.betterrail.data.routes.RouteSearchResult
import com.betterrail.data.routes.RoutesNotFoundException
import com.betterrail.data.routes.filterRouteData
import com.betterrail.data.routes.groupAlternativeRoutes
import com.betterrail.data.routes.organizeRouteResults
import com.betterrail.data.routes.routeListWarning
import com.betterrail.data.routes.showsFallbackRoutes
import com.betterrail.data.routes.upsertRouteResult
import com.betterrail.ui.navigation.RouteListKey
import dagger.assisted.Assisted
import dagger.assisted.AssistedFactory
import dagger.assisted.AssistedInject
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.Dispatchers
import androidx.lifecycle.SavedStateHandle
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import com.betterrail.data.routes.RouteItem
import kotlinx.coroutines.launch
import java.io.IOException
import java.time.LocalDateTime

enum class LoadStatus { Loading, Loaded, NotFound, NoInternet, RequestError }

data class RouteListUi(
    val data: List<RouteListItem> = emptyList(),
    /** Unfiltered rows, to tell "nothing found" apart from "the filters hid everything" */
    val allData: List<RouteListItem> = emptyList(),
    val status: LoadStatus = LoadStatus.Loading,
    val settings: AppSettings = AppSettings(),
    val isFavorite: Boolean = false,
    val nextDay: LocalDateTime? = null,
    val loadingNextDay: Boolean = false,
    val warning: RouteListWarning? = null,
    /** Some routes come from the Ministry of Transport, as Israel Railways' API didn't answer */
    val showsFallback: Boolean = false,
)

enum class NextDayAction { Add, Retry }

/** The footer asks for `next`: a new page, or another try at a page already there whose search failed. */
fun nextDayAction(pages: List<LocalDateTime>, next: LocalDateTime) = if (next in pages) NextDayAction.Retry else NextDayAction.Add

private class Organized(
    val results: List<RouteSearchResult>,
    val all: List<RouteListItem>,
    val first: QueryState<RouteSearchResult>,
    val last: QueryState<RouteSearchResult>,
    val pageCount: Int,
)

private fun results(states: List<QueryState<RouteSearchResult>>) =
    states.mapNotNull { it.data }.fold(emptyList<RouteSearchResult>(), ::upsertRouteResult)

private fun uiFor(key: RouteListKey, requestedTime: LocalDateTime, o: Organized, settings: AppSettings, favorites: Favorites) = RouteListUi(
    // Grouped after filtering, so a hidden train between two runs of another station's trains joins them
    data = groupAlternativeRoutes(filterRouteData(o.all, settings.hideSlowTrains, settings.maxChanges)),
    allData = o.all,
    status = status(o.results, o.first),
    settings = settings,
    isFavorite = favorites.routes.any { it.id == key.originId + key.destinationId },
    nextDay = (o.results.lastOrNull()?.resolvedTime ?: requestedTime).plusDays(1),
    loadingNextDay = o.pageCount > 1 && o.last.data == null && o.last.isFetching,
    warning = routeListWarning(o.results),
    showsFallback = showsFallbackRoutes(o.results),
)

private fun status(results: List<RouteSearchResult>, first: QueryState<RouteSearchResult>) = when {
    results.isNotEmpty() -> LoadStatus.Loaded
    // A retry shows the spinner, not the error it's retrying
    first.isFetching || first.error == null -> LoadStatus.Loading
    first.error is RoutesNotFoundException -> LoadStatus.NotFound
    first.error is IOException -> LoadStatus.NoInternet
    else -> LoadStatus.RequestError
}

/** Read the same prepared rows for the planner and the destination, without starting a search. */
internal fun cachedRouteList(
    key: RouteListKey,
    pages: List<LocalDateTime>,
    routes: RouteRepository,
    settings: AppSettings,
    favorites: Favorites,
): RouteListUi {
    val cached = pages.map { QueryState(routes.peekSearch(key.originId, key.destinationId, it)) }
    if (cached.first().data == null) return RouteListUi()
    val results = results(cached)
    val all = routes.organizedIfReady(results) ?: return RouteListUi()
    return uiFor(key, pages.first(), Organized(results, all, cached.first(), cached.last(), cached.size), settings, favorites)
}

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel(assistedFactory = RouteListViewModel.Factory::class)
class RouteListViewModel @AssistedInject constructor(
    @Assisted val key: RouteListKey,
    private val savedState: SavedStateHandle,
    private val routes: RouteRepository,
    private val userData: UserDataRepository,
) : ViewModel() {

    @AssistedFactory
    interface Factory {
        fun create(key: RouteListKey): RouteListViewModel
    }

    // A prepared entry can be discarded without ever appearing on screen.
    private var loadTrace: Int? = null

    fun listOpened() {
        if (loadTrace == null) loadTrace = PerfTrace.beginAsync(LOAD_TRACE)
    }

    override fun onCleared() {
        loadTrace?.let { PerfTrace.endAsync(LOAD_TRACE, it) }
    }

    fun firstRowsShown() {
        loadTrace?.let { PerfTrace.endAsync(LOAD_TRACE, it) }
        loadTrace = null
        PerfTrace.routeListShown()
        if (savedState.get<Boolean>(SEARCH_COUNTED) != true) {
            savedState[SEARCH_COUNTED] = true
            viewModelScope.launch {
                userData.updateSettings { it.copy(trainSearchCount = minOf(it.trainSearchCount + 1, 2)) }
            }
        }
    }

    val requestedTime: LocalDateTime = LocalDateTime.parse(key.time)
    private val favoriteId = key.originId + key.destinationId

    /** The searches on screen: the requested day, then each day "load next day" added. Saved across process death. */
    private val pages: StateFlow<List<LocalDateTime>> =
        savedState.getStateFlow(PAGES, listOf(key.time)).map { list -> list.map(LocalDateTime::parse) }
            .stateIn(viewModelScope, SharingStarted.Eagerly, listOf(requestedTime))

    private val searches = pages.flatMapLatest { times ->
        // Only the newest day polls; earlier days keep what they loaded instead of refetching on every new page
        combine(times.mapIndexed { i, time -> routes.search(key.originId, key.destinationId, time, newest = i == times.lastIndex) }) { it.toList() }
    }

    // The routes last handed to the repository, so a fetch-status change doesn't hand the same ones over again
    @Volatile private var remembered: List<RouteListItem>? = null

    // Off the main thread: computed once per set of results (usually already by the fetch that brought them)
    private fun organize(states: List<QueryState<RouteSearchResult>>): Organized {
        val results = results(states)
        val all = routes.organized(results)
        // List-relative flags (slow, better to wait) travel with the route into route details
        if (remembered !== all) {
            routes.remember(all.filterIsInstance<RouteListItem.Route>().map { it.route })
            remembered = all
        }
        return Organized(results, all, states.first(), states.last(), states.size)
    }

    // The all-pairs duration and overtaking checks run off the main thread, and only when the timetable changed.
    private val organized = searches.map { organize(it) }.flowOn(Dispatchers.Default)

    private val firstFrame = cachedRouteList(
        key, pages.value, routes, userData.lastSettings ?: AppSettings(), userData.lastFavorites ?: Favorites(),
    )

    /** The row being opened, with the flags the list shows, is what route details starts from. */
    fun opening(route: RouteItem) = routes.remember(listOf(route))

    // Released 5 s after the list leaves the screen (route details covers it on a phone), which stops the poll
    val ui: StateFlow<RouteListUi> = combine(organized, userData.settings, userData.favorites) { data, settings, favorites ->
        uiFor(key, requestedTime, data, settings, favorites)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), firstFrame)

    private val tripRoutes = Channel<RouteItem>(Channel.BUFFERED)
    /** The website link's trip, once found; opened once per list */
    val openTrip = tripRoutes.receiveAsFlow()

    init {
        val trip = key.trip
        if (trip != null && savedState.get<Boolean>(TRIP_HANDLED) != true) {
            viewModelScope.launch {
                // The day's first answer, however many failed tries (and retries from the list) it takes
                val source = if (key.viaStationId == null) {
                    routes.search(key.originId, key.destinationId, requestedTime, newest = false).map { it.data?.routes }
                } else {
                    routes.day(key.originId, key.destinationId, requestedTime, key.viaStationId).map { it.data }
                }
                val day = source.filterNotNull().first()
                // An unavailable trip is handled once too, so a later refresh doesn't open it
                savedState[TRIP_HANDLED] = true
                day.firstOrNull { it.departureTime.toLocalDate() == requestedTime.toLocalDate() && it.trainNumbers.joinToString("-") == trip }
                    ?.let { tripRoutes.send(it) }
            }
        }
    }

    fun markTrainInfoPromptSeen() = viewModelScope.launch { userData.updateSettings { it.copy(seenTrainInfoPrompt = true) } }

    fun setShowRouteCardHeader(value: Boolean) = viewModelScope.launch { userData.updateSettings { it.copy(showRouteCardHeader = value) } }

    /** Loads the day after the last one shown; a day that failed is fetched again instead of being skipped. */
    fun loadNextDay() {
        val next = ui.value.nextDay ?: return
        if (ui.value.loadingNextDay) return
        when (nextDayAction(pages.value, next)) {
            NextDayAction.Add -> savedState[PAGES] = (pages.value + next).map(LocalDateTime::toString)
            NextDayAction.Retry -> routes.retrySearch(key.originId, key.destinationId, next)
        }
    }

    fun retry() {
        routes.retrySearch(key.originId, key.destinationId)
    }

    private companion object {
        const val LOAD_TRACE = "BR:routeListLoad"
        const val PAGES = "pages"
        const val TRIP_HANDLED = "tripHandled"
        const val SEARCH_COUNTED = "searchCounted"
    }

    fun toggleFavorite(): Boolean {
        val adding = !ui.value.isFavorite
        viewModelScope.launch {
            if (adding) userData.addFavorite(FavoriteRoute(favoriteId, key.originId, key.destinationId))
            else userData.removeFavorite(favoriteId)
        }
        return adding
    }

    fun setHideSlowTrains(value: Boolean) = viewModelScope.launch { userData.updateSettings { it.copy(hideSlowTrains = value) } }

    fun setMaxChanges(value: Int?) = viewModelScope.launch { userData.updateSettings { it.copy(maxChanges = value) } }

    fun switchDirection(originId: String, destinationId: String) = viewModelScope.launch { userData.setRoute(destinationId, originId) }
}
