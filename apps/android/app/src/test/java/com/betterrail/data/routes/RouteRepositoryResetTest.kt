package com.betterrail.data.routes

import com.betterrail.data.api.ApiTrain
import com.betterrail.data.api.ApiTravel
import com.betterrail.data.api.RailApiService
import com.betterrail.data.api.SearchTrainsRequest
import com.betterrail.data.api.SearchTrainsResponse
import com.betterrail.data.api.SearchTrainsResult
import com.betterrail.data.cache.QueryClient
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.prefs.Favorites
import com.betterrail.ui.navigation.RouteListKey
import com.betterrail.ui.routelist.LoadStatus
import com.betterrail.ui.routelist.cachedRouteList
import com.betterrail.data.stations.StationsRepository
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime

/** "Delete all data" while a search is in flight: its answer must not land in any of the repository's caches. */
@OptIn(ExperimentalCoroutinesApi::class)
class RouteRepositoryResetTest {
    private val time = LocalDateTime.of(2026, 12, 6, 8, 0)
    private val departure = LocalDateTime.of(2026, 12, 6, 8, 15)

    private val travel = ApiTravel(
        departureTime = departure.toString(),
        arrivalTime = departure.plusMinutes(56).toString(),
        trains = listOf(
            ApiTrain(
                trainNumber = 24, orignStation = 3700, destinationStation = 2300,
                arrivalTime = departure.plusMinutes(56).toString(), departureTime = departure.toString(),
            ),
        ),
    )

    private class GatedService : RailApiService {
        val response = CompletableDeferred<SearchTrainsResponse>()
        var calls = 0
        override suspend fun searchTrains(request: SearchTrainsRequest): SearchTrainsResponse {
            calls++
            return response.await()
        }
    }

    // The route mapper only asks the station list about a train's live last stop, which these trains don't have
    private fun stations(): StationsRepository {
        val unsafe = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe").apply { isAccessible = true }.get(null)
        return unsafe.javaClass.getMethod("allocateInstance", Class::class.java).invoke(unsafe, StationsRepository::class.java) as StationsRepository
    }

    private fun TestScope.repository(service: RailApiService) =
        RouteRepository(RouteApi(service, stations()), QueryClient(CoroutineScope(backgroundScope.coroutineContext + SupervisorJob()), clock = { testScheduler.currentTime }))

    @Test
    fun aPrefetchAnsweredAfterDeleteAllDataLeavesNothingBehind() = runTest {
        val service = GatedService()
        val routes = repository(service)
        val prefetch = async { routes.prefetchSearch("3700", "2300", time) }
        runCurrent()
        assertEquals(1, service.calls)
        routes.forget()
        service.response.complete(SearchTrainsResponse(SearchTrainsResult(listOf(travel))))
        prefetch.await()
        runCurrent()
        assertNull(routes.cached("3700", "2300", departure, listOf(24), null))
        assertNull(routes.peekSearch("3700", "2300", time))
        assertEquals(0, routes.preparedListCount())
    }

    @Test
    fun aPrefetchWithoutAResetIsKeptAndOrganizedAhead() = runTest {
        val service = GatedService()
        val routes = repository(service)
        val prefetch = async { routes.prefetchSearch("3700", "2300", time) }
        runCurrent()
        service.response.complete(SearchTrainsResponse(SearchTrainsResult(listOf(travel))))
        assertTrue(prefetch.await())
        assertNotNull(routes.cached("3700", "2300", departure, listOf(24), null))
        val result = routes.peekSearch("3700", "2300", time)!!
        // The list's first frame finds the rows without organizing them itself
        assertNotNull(routes.organizedIfReady(listOf(result)))
    }

    @Test
    fun plannerAndListReuseTheSamePreparedSearchWithoutAnotherRequest() = runTest {
        val service = GatedService()
        val routes = repository(service)
        val key = RouteListKey("3700", "2300", time.toString(), "departure")
        val favorites = Favorites(listOf(FavoriteRoute("37002300", "3700", "2300")))
        fun read(search: RouteListKey) = cachedRouteList(
            search, listOf(LocalDateTime.parse(search.time)), routes, AppSettings(), favorites,
        )
        assertEquals(LoadStatus.Loading, read(key).status)
        service.response.complete(SearchTrainsResponse(SearchTrainsResult(listOf(travel))))
        assertTrue(routes.prefetchSearch("3700", "2300", time))
        val calls = service.calls
        val preview = read(key)
        assertTrue(preview.isFavorite)
        assertEquals(LoadStatus.Loaded, preview.status)
        assertTrue(preview.data.any { it is RouteListItem.Route })
        assertEquals(preview, read(key))
        assertTrue(read(key.copy(originId = "2300", destinationId = "3700")).data.isEmpty())
        assertTrue(read(key.copy(time = time.plusMinutes(5).toString())).data.isEmpty())
        assertEquals(calls, service.calls)
    }
}
