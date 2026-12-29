package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import kotlin.concurrent.thread

class RideRacesTest {
    // A push read the route, then the rider stopped the ride: the stop must not be followed by the push's post
    @Test
    fun aStopDuringAPushIsNotUndoneByIt() {
        val events = java.util.Collections.synchronizedList(mutableListOf<String>())
        val reading = CountDownLatch(1)
        val store = object : RideRouteStore {
            @Volatile var stored: RouteItem? = buildRoute(10 * MINUTE)
            override fun route(): RouteItem? {
                val route = stored
                reading.countDown()
                // The stop arrives while the push holds the route it read
                Thread.sleep(150)
                return route
            }
            override fun saveRoute(route: RouteItem) {
                stored = route
            }
            override fun clear() {
                stored = null
            }
            override fun startedAt(): Long? = null
            override fun lastUpdateAt(): Long? = null
            override fun acceptUpdate(sentAt: Long, arrivalDelay: Int?) = Unit
        }
        val bridge = object : LiveRideBridge {
            override fun update(update: LiveRideUpdate) {
                events += "posted"
            }
            override fun cancel() {
                events += "cancelled"
            }
        }
        val texts = object : LiveRideTexts {
            override fun text(key: String, vararg args: Any) = key
            override fun stationName(id: Int) = "$id"
            override fun formatTime(epochMs: Long) = "$epochMs"
        }
        val controller = LiveRideController(bridge, store, texts) { NOW }
        val push = thread { controller.processIncomingPush(mapOf("type" to "live-ride", "status" to "inTransit", "delay" to "0", "nextStationId" to "0"), NOW) }
        reading.await()
        controller.stop()
        push.join()
        assertEquals("cancelled", events.last())
    }

    // Stop while the start request is out: the server's ride must still be ended once it answers
    @Test
    fun anAnswerAfterTheCallerGaveUpIsHandedOn() = runTest {
        val scope = CoroutineScope(StandardTestDispatcher(testScheduler) + Job())
        val answer = CompletableDeferred<String>()
        val abandoned = mutableListOf<String>()
        val caller = launch {
            requestOutlivingCaller<String>(scope, { answer.await() }) { abandoned.add(it) }
        }
        advanceUntilIdle()
        caller.cancel(CancellationException("Stop"))
        advanceUntilIdle()
        answer.complete("ride-1")
        advanceUntilIdle()
        assertEquals(listOf("ride-1"), abandoned)
        assertTrue(caller.isCancelled)
    }

    @Test
    fun anAnswerTheCallerGotIsntHandedOn() = runTest {
        val scope = CoroutineScope(StandardTestDispatcher(testScheduler) + Job())
        val abandoned = mutableListOf<String>()
        var result: String? = null
        launch { result = requestOutlivingCaller(scope, { "ride-2" }) { abandoned.add(it) } }
        advanceUntilIdle()
        assertEquals("ride-2", result)
        assertTrue(abandoned.isEmpty())
    }
}
