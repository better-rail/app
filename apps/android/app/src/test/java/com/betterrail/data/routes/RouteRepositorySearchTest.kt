package com.betterrail.data.routes

import com.betterrail.data.api.ApiTrain
import com.betterrail.data.api.ApiTravel
import com.betterrail.data.api.RailApiService
import com.betterrail.data.api.SearchTrainsRequest
import com.betterrail.data.api.SearchTrainsResponse
import com.betterrail.data.api.SearchTrainsResult
import com.betterrail.data.cache.QueryClient
import com.betterrail.data.stations.StationsRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDateTime

/** The route list's newest day, observed again (back from route details). */
@OptIn(ExperimentalCoroutinesApi::class)
class RouteRepositorySearchTest {
    private val time = LocalDateTime.of(2026, 12, 13, 8, 0)
    private val departure = LocalDateTime.of(2026, 12, 13, 8, 15)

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

    private inner class CountingService : RailApiService {
        var calls = 0
        override suspend fun searchTrains(request: SearchTrainsRequest): SearchTrainsResponse {
            calls++
            return SearchTrainsResponse(SearchTrainsResult(listOf(travel)))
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
    fun aListObservedAgainRefetchesOnlyDataOlderThanAPoll() = runTest {
        val service = CountingService()
        val routes = repository(service)
        fun TestScope.observe() = launch { routes.search("3700", "2300", time, newest = true).collect { } }.also { runCurrent() }.cancel()

        observe()
        assertEquals(1, service.calls)
        // Back from route details within the minute: the cached day is drawn without a request
        advanceTimeBy(30_000)
        observe()
        assertEquals(1, service.calls)
        advanceTimeBy(30_000)
        observe()
        assertEquals(2, service.calls)
    }
}
