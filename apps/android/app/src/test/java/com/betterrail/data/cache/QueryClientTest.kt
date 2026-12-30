package com.betterrail.data.cache

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class QueryClientTest {
    private data class Key(val id: String) : QueryKey {
        override val queryName get() = "test"
    }

    // A supervisor scope like the app's, so a failed fetch only reaches whoever awaits it
    private fun TestScope.client() = QueryClient(CoroutineScope(backgroundScope.coroutineContext + SupervisorJob()), clock = { testScheduler.currentTime })

    @Test
    fun concurrentFetchesOfAKeyShareOneRequest() = runTest {
        val client = client()
        var calls = 0
        val fetcher: suspend () -> String = { calls++; delay(100); "routes" }
        val a = async { client.fetch(Key("a"), QueryOptions(), fetcher) }
        val b = async { client.fetch(Key("a"), QueryOptions(), fetcher) }
        assertEquals(listOf("routes", "routes"), listOf(a.await(), b.await()))
        assertEquals(1, calls)
    }

    @Test
    fun servesCachedDataThenTheRefetch() = runTest {
        val client = client()
        var version = 0
        client.fetch(Key("a"), QueryOptions()) { "v${++version}" }
        val seen = mutableListOf<String?>()
        val job = launch { client.observe(Key("a"), QueryOptions()) { delay(50); "v${++version}" }.collect { seen += it.data } }
        runCurrent()
        assertEquals("v1", seen.first())
        advanceTimeBy(100)
        assertEquals("v2", seen.last())
        job.cancel()
    }

    @Test
    fun freshDataWithinStaleTimeIsNotRefetched() = runTest {
        val client = client()
        var calls = 0
        val options = QueryOptions(staleTime = 60_000)
        client.fetch(Key("a"), options) { ++calls }
        advanceTimeBy(30_000)
        assertEquals(1, client.fetch(Key("a"), options) { ++calls })
        advanceTimeBy(31_000)
        assertEquals(2, client.fetch(Key("a"), options) { ++calls })
    }

    @Test
    fun pollsOnlyWhileCollected() = runTest {
        val client = client()
        var calls = 0
        val options = QueryOptions(refetchInterval = 60_000)
        val job = launch { client.observe(Key("a"), options) { ++calls }.collect { } }
        advanceTimeBy(150_000)
        assertEquals(3, calls) // on subscribe, then at 60 s and 120 s
        job.cancel()
        advanceTimeBy(300_000)
        assertEquals(3, calls)
    }

    @Test
    fun aReturningCollectorPollsOnTheDatasSchedule() = runTest {
        val client = client()
        var calls = 0
        val options = QueryOptions(staleTime = 60_000, refetchInterval = 60_000)
        launch { client.observe(Key("a"), options) { ++calls }.collect { } }.also { runCurrent() }.cancel()
        assertEquals(1, calls)
        advanceTimeBy(59_000)
        // Still fresh, so no fetch; the poll is due a second later, not a minute later
        val job = launch { client.observe(Key("a"), options) { ++calls }.collect { } }
        runCurrent()
        assertEquals(1, calls)
        advanceTimeBy(1_001)
        assertEquals(2, calls)
        job.cancel()
    }

    @Test
    fun dropsEntriesCacheTimeAfterTheLastCollectorLeaves() = runTest {
        val client = client()
        val options = QueryOptions(cacheTime = 120_000)
        val job = launch { client.observe(Key("a"), options) { "routes" }.collect { } }
        runCurrent()
        job.cancel()
        advanceTimeBy(119_000)
        assertEquals("routes", client.getData<String>(Key("a")))
        advanceTimeBy(2_000)
        assertNull(client.getData<String>(Key("a")))
    }

    @Test
    fun aFailedRefetchKeepsTheCachedDataAndIsNotCached() = runTest {
        val client = client()
        client.fetch(Key("a"), QueryOptions()) { "routes" }
        val states = mutableListOf<QueryState<String>>()
        val job = launch { client.observe<String>(Key("a"), QueryOptions()) { throw IOException("offline") }.collect { states += it } }
        runCurrent()
        val last = states.last()
        assertEquals("routes", last.data)
        assertTrue(last.error is IOException)
        job.cancel()
        // A failure never becomes the cached value
        assertEquals("fresh", client.fetch(Key("a"), QueryOptions()) { "fresh" })
    }

    @Test
    fun retriesAsTheOptionsSay() = runTest {
        val client = client()
        var calls = 0
        val result = client.fetch(Key("a"), QueryOptions(retry = { failures, _ -> failures < 2 })) {
            if (++calls == 1) throw IOException("dropped") else "routes"
        }
        assertEquals("routes", result)
        assertEquals(2, calls)
    }

    @Test
    fun setDataAndInvalidateReachCollectors() = runTest {
        val client = client()
        var version = 0
        val seen = mutableListOf<String?>()
        val job = launch { client.observe(Key("a"), QueryOptions()) { "v${++version}" }.collect { seen += it.data } }
        runCurrent()
        client.setData(Key("a"), "patched")
        runCurrent()
        assertEquals("patched", seen.last())
        client.invalidate { it == Key("a") }
        runCurrent()
        assertEquals("v2", seen.last())
        job.cancel()
    }

    @Test
    fun invalidatingDuringAFetchTriggersOneMoreFetch() = runTest {
        val client = client()
        var calls = 0
        val seen = mutableListOf<Int?>()
        val job = launch { client.observe(Key("a"), QueryOptions()) { delay(100); ++calls }.collect { seen += it.data } }
        advanceTimeBy(50)
        client.invalidate { true } // the answer of the running fetch predates this
        advanceTimeBy(300)
        assertEquals(2, calls)
        assertEquals(2, seen.last())
        job.cancel()
    }

    @Test
    fun twoCollectorsShareOnePoller() = runTest {
        val client = client()
        var calls = 0
        val options = QueryOptions(refetchInterval = 60_000)
        val first = launch { client.observe(Key("a"), options) { ++calls }.collect { } }
        advanceTimeBy(30_000)
        val second = launch { client.observe(Key("a"), options) { ++calls }.collect { } }
        // To 130 s: on the first subscribe, on the second (its data was stale), then one poll 60 s after that refresh
        advanceTimeBy(100_000)
        assertEquals(3, calls)
        first.cancel()
        advanceTimeBy(60_000)
        assertEquals(4, calls) // still polling for the remaining collector
        second.cancel()
        advanceTimeBy(120_000)
        assertEquals(4, calls)
    }

    @Test
    fun anEntryWithAFetchInFlightOutlivesItsCacheTime() = runTest {
        val client = client()
        val options = QueryOptions(cacheTime = 1_000)
        val waiter = launch { runCatching { client.fetch(Key("a"), options) { delay(5_000); "slow" } } }
        advanceTimeBy(100)
        waiter.cancel() // the caller leaves, the client-owned request keeps going
        advanceTimeBy(2_000)
        var calls = 0
        // Joins the running request instead of starting a duplicate on a fresh entry
        val joined = async { client.fetch(Key("a"), options) { calls++; "duplicate" } }
        advanceTimeBy(5_000)
        assertEquals("slow", joined.await())
        assertEquals(0, calls)
    }

    @Test
    fun fetchReturnsDataFromTheSnapshotItJudgedFresh() = runTest {
        val client = client()
        val options = QueryOptions(staleTime = 60_000)
        client.prefetch(Key("a"), options) { delay(10); "route" }
        advanceTimeBy(5) // prefetch in flight
        val result = async { client.fetch<String?>(Key("a"), options) { null } }
        advanceTimeBy(100)
        assertEquals("route", result.await())
    }

    @Test
    fun dataDatedBeforeItsFetchIsAsOldAsItSays() = runTest {
        val client = client()
        var calls = 0
        val options = QueryOptions(staleTime = 60_000, refetchInterval = 60_000)
        advanceTimeBy(100_000)
        // Built from data fetched 50 s ago
        val fetch: suspend () -> Dated<Int> = { Dated(++calls, testScheduler.currentTime - 50_000) }
        val states = ArrayList<QueryState<Int>>()
        val job = launch { client.observeDated(Key("a"), options, fetch).collect { states += it } }
        runCurrent()
        assertEquals(1, states.last().data)
        assertEquals(50_000L, states.last().dataUpdatedAt)
        // Stale, and polled, a minute after its data's time rather than after its fetch
        advanceTimeBy(9_999)
        assertEquals(1, calls)
        advanceTimeBy(2)
        assertEquals(2, calls)
        advanceTimeBy(9_000)
        assertEquals(2, client.fetchDated(Key("a"), options, fetch))
        advanceTimeBy(1_000)
        assertEquals(3, calls)
        job.cancel()
    }

    @Test
    fun dataOlderThanAPollIsNotPolledRightAfterItLanded() = runTest {
        val client = client()
        var calls = 0
        val options = QueryOptions(refetchInterval = 60_000)
        advanceTimeBy(500_000)
        val job = launch { client.observeDated(Key("a"), options) { Dated(++calls, 0) }.collect { } }
        runCurrent()
        advanceTimeBy(999)
        assertEquals(1, calls)
        advanceTimeBy(2)
        assertEquals(2, calls)
        job.cancel()
    }

    @Test
    fun anAbandonedEntryGoesOnceNoOneNeedsIt() = runTest {
        val client = client()
        val options = QueryOptions(cacheTime = 2 * 60 * 60_000L)
        client.fetch(Key("idle"), options) { "routes" }
        assertTrue(client.abandon(Key("idle")))
        assertNull(client.getData<String>(Key("idle")))

        // An observed entry is left alone, with its cacheTime
        val job = launch { client.observe(Key("shown"), options) { "routes" }.collect { } }
        runCurrent()
        assertEquals(false, client.abandon(Key("shown")))
        job.cancel()
        advanceTimeBy(60 * 60_000L)
        assertEquals("routes", client.getData<String>(Key("shown")))

        // A fetch still running lands, and its entry goes with it
        val waiter = launch { runCatching { client.fetch(Key("slow"), options) { delay(5_000); "late" } } }
        advanceTimeBy(100)
        waiter.cancel()
        assertEquals(false, client.abandon(Key("slow")))
        advanceTimeBy(5_000)
        runCurrent()
        assertNull(client.getData<String>(Key("slow")))
        assertTrue(client.abandon(Key("slow")))
    }
}
