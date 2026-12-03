package com.betterrail.ui.routelist

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.prefs.Favorites
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.routes.DateType
import com.betterrail.data.routes.RouteListItem
import com.betterrail.data.routes.RouteListWarning
import com.betterrail.data.routes.RouteRepository
import com.betterrail.data.routes.RouteSearchResult
import com.betterrail.data.routes.RoutesNotFoundException
import com.betterrail.data.routes.filterRouteData
import com.betterrail.data.routes.organizeRouteResults
import com.betterrail.data.routes.routeListWarning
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
)

enum class NextDayAction { Add, Retry }

/** The footer asks for `next`: a new page, or another try at a page already there whose search failed. */
fun nextDayAction(pages: List<LocalDateTime>, next: LocalDateTime) = if (next in pages) NextDayAction.Retry else NextDayAction.Add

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

    val requestedTime: LocalDateTime = LocalDateTime.parse(key.time)
    val dateType: DateType = DateType.entries.firstOrNull { it.value == key.dateType } ?: DateType.Departure
    private val favoriteId = key.originId + key.destinationId

    /** The searches on screen: the requested day, then each day "load next day" added. Saved across process death. */
    private val pages: StateFlow<List<LocalDateTime>> =
        savedState.getStateFlow(PAGES, listOf(key.time)).map { list -> list.map(LocalDateTime::parse) }
            .stateIn(viewModelScope, SharingStarted.Eagerly, listOf(requestedTime))

    private val searches = pages.flatMapLatest { times ->
        // Only the newest day polls; earlier days keep what they loaded instead of refetching on every new page
        combine(times.mapIndexed { i, time -> routes.search(key.originId, key.destinationId, time, newest = i == times.lastIndex) }) { it.toList() }
    }

    private class Organized(
        val results: List<RouteSearchResult>,
        val all: List<RouteListItem>,
        val first: QueryState<RouteSearchResult>,
        val last: QueryState<RouteSearchResult>,
        val pageCount: Int,
    )

    private fun organize(states: List<QueryState<RouteSearchResult>>): Organized {
        val results = states.mapNotNull { it.data }.fold(emptyList<RouteSearchResult>(), ::upsertRouteResult)
        val all = organizeRouteResults(results)
        // List-relative flags (slow, better to wait) travel with the route into route details
        routes.remember(all.filterIsInstance<RouteListItem.Route>().map { it.route })
        return Organized(results, all, states.first(), states.last(), states.size)
    }

    private fun uiFor(o: Organized, settings: AppSettings, favorites: Favorites) = RouteListUi(
        data = filterRouteData(o.all, settings.hideSlowTrains, settings.maxChanges),
        allData = o.all,
        status = status(o.results, o.first),
        settings = settings,
        isFavorite = favorites.routes.any { it.id == favoriteId },
        nextDay = (o.results.lastOrNull()?.resolvedTime ?: requestedTime).plusDays(1),
        loadingNextDay = o.pageCount > 1 && o.last.data == null && o.last.isFetching,
        warning = routeListWarning(o.results),
    )

    // The all-pairs duration and overtaking checks run off the main thread, and only when the timetable changed
    private val organized = searches.map(::organize).flowOn(Dispatchers.Default)

    // A search the planner prefetched is drawn in the first frame, before any collector runs
    private val firstFrame: RouteListUi = run {
        val cached = pages.value.map { QueryState(routes.peekSearch(key.originId, key.destinationId, it)) }
        if (cached.first().data == null) return@run RouteListUi()
        uiFor(organize(cached), userData.lastSettings ?: AppSettings(), userData.lastFavorites ?: Favorites())
    }

    val ui: StateFlow<RouteListUi> = combine(organized, userData.settings, userData.favorites, ::uiFor)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), firstFrame)

    init {
        viewModelScope.launch { userData.updateSettings { it.copy(trainSearchCount = minOf(it.trainSearchCount + 1, 2)) } }
    }

    private fun status(results: List<RouteSearchResult>, first: QueryState<RouteSearchResult>) = when {
        results.isNotEmpty() -> LoadStatus.Loaded
        // A retry shows the spinner, not the error it's retrying
        first.isFetching || first.error == null -> LoadStatus.Loading
        first.error is RoutesNotFoundException -> LoadStatus.NotFound
        first.error is IOException -> LoadStatus.NoInternet
        else -> LoadStatus.RequestError
    }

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
        const val PAGES = "pages"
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

    fun switchDirection() = viewModelScope.launch { userData.switchDirection() }

    /** The planner's stations, so the list follows a station picked from its header. */
    val plannedRoute = kotlinx.coroutines.flow.flow {
        userData.routePlan.collect { emit(it.origin?.id to it.destination?.id) }
    }
}
