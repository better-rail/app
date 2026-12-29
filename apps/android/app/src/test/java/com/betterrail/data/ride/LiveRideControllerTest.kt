package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import com.betterrail.liveride.TextHighlight
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

// live-ride-controller.test.ts; the permission checks moved to RideRepository and the FCM unwrapping isn't needed natively
class LiveRideControllerTest {
    private class FakeBridge : LiveRideBridge {
        val updates = mutableListOf<LiveRideUpdate>()
        var cancelled = false
        override fun update(update: LiveRideUpdate) {
            updates += update
        }
        override fun cancel() {
            cancelled = true
        }
    }

    private class FakeStore : RideRouteStore {
        var stored: RouteItem? = null
        var started: Long? = null
        var lastUpdate: Long? = null
        var arrivalDelay: Int? = null
        override fun route() = stored
        override fun saveRoute(route: RouteItem) {
            stored = route
        }
        override fun clear() {
            stored = null
            lastUpdate = null
        }
        override fun startedAt() = started
        override fun lastUpdateAt() = lastUpdate
        override fun acceptUpdate(sentAt: Long, arrivalDelay: Int?) {
            lastUpdate = sentAt
            if (arrivalDelay != null) this.arrivalDelay = arrivalDelay
        }
    }

    /** Like the RN tests' translate mock: the key, marked */
    private object Texts : LiveRideTexts {
        override fun text(key: String, vararg args: Any) = "$key.test"
        override fun stationName(id: Int) = "station $id"
        override fun formatTime(epochMs: Long) = DateFormattingStub.format(epochMs)
    }

    private object DateFormattingStub {
        fun format(ms: Long) = epochToIsrael(ms).toLocalTime().toString()
    }

    private lateinit var bridge: FakeBridge
    private lateinit var store: FakeStore
    private lateinit var controller: LiveRideController

    @Before
    fun setUp() {
        bridge = FakeBridge()
        store = FakeStore()
        controller = LiveRideController(bridge, store, Texts) { NOW }
    }

    private var sentAt = NOW

    private fun push(status: String, delay: Int, next: Int, alert: String? = null, sent: Long = ++sentAt) = controller.processIncomingPush(
        buildMap {
            put("type", "live-ride")
            put("status", status)
            put("delay", delay.toString())
            put("nextStationId", next.toString())
            alert?.let { put("alert", it) }
        },
        sent,
    )

    @Test
    fun startsARideWithItsInitialProgressAndAStaleFallback() {
        val route = buildRoute(10 * MINUTE)
        controller.start(route)
        assertEquals(route, store.stored)
        assertEquals(1, bridge.updates.size)
        val initial = bridge.updates[0]
        assertFalse(initial.isArrived)
        assertEquals(0, initial.currentStop)
        assertTrue(initial.totalStops >= 1)
        assertEquals(STALE_AFTER_MS, initial.staleAfterMs)
        assertTrue(initial.stale!!.body.contains("ride.connectionIssues"))
        assertTrue(initial.body.contains("ride.trainInfo"))
        assertTrue(initial.title.contains("ride.departsIn"))
        assertTrue(initial.stopActionText!!.contains("ride.stopRide"))
        assertTrue(initial.stale!!.stopActionText!!.contains("ride.stopRide"))
    }

    @Test
    fun loadingShowsTheTrainAndTheDepartureCountdown() {
        controller.start(buildRoute(10 * MINUTE))
        push("loading", 0, 10)
        assertTrue(bridge.updates[1].body.contains("ride.trainInfo"))
        assertTrue(bridge.updates[1].title.contains("ride.departsIn"))
    }

    @Test
    fun aPushAdvancesTheProgressAndTheStaleDeadline() {
        controller.start(buildRoute(10 * MINUTE))
        push("inTransit", 3, 11)
        assertEquals(2, bridge.updates.size)
        assertEquals(1, bridge.updates[1].currentStop)
        assertTrue(bridge.updates[1].stale!!.untilMs > NOW)
    }

    @Test
    fun theChipPrefersTheCountdownOverTheDelay() {
        controller.start(buildRoute(10 * MINUTE))
        assertTrue(bridge.updates[0].shortCriticalText.contains("ride.chipInMinutes"))
        assertTrue(bridge.updates[0].stale!!.shortCriticalText.contains("ride.chipNoSignal"))
        push("inTransit", 3, 11)
        assertTrue(bridge.updates[1].shortCriticalText.contains("ride.chipInMinutes"))
        controller.start(buildRoute(90 * MINUTE))
        assertTrue(bridge.updates[2].shortCriticalText.contains("ride.chipInHoursAndMinutes"))
    }

    @Test
    fun foldsMilestoneAlertsIntoTheNotification() {
        controller.start(buildRoute(10 * MINUTE))
        push("inTransit", 0, 20, """{"id": "live-ride-alert-123", "title": "Hop on board!", "body": "Take the train from Platform 3"}""")
        val alert = bridge.updates[1]
        assertEquals("Hop on board!", alert.title)
        assertEquals("Take the train from Platform 3", alert.body)
        assertFalse(alert.alertOnce)

        push("inTransit", 0, 20)
        assertTrue(bridge.updates[2].title.contains("ride.arrivingIn"))
        assertTrue(bridge.updates[2].alertOnce)
    }

    @Test
    fun arrivalHasNoStaleFallbackNorStop() {
        controller.start(buildRoute(10 * MINUTE))
        push("arrived", 0, 3)
        val arrived = bridge.updates[1]
        assertTrue(arrived.isArrived)
        assertNull(arrived.stale)
        assertNull(arrived.stopActionText)
    }

    @Test
    fun stoppingCancelsTheNotificationAndForgetsTheRoute() {
        controller.start(buildRoute(10 * MINUTE))
        controller.stop()
        assertTrue(bridge.cancelled)
        assertNull(store.stored)
    }

    @Test
    fun ignoresPushesOnceTheRideStopped() {
        controller.start(buildRoute(10 * MINUTE))
        controller.stop()
        push("inTransit", 0, 20, """{"title": "Get off soon", "body": "Tel Aviv Savidor Center is next"}""")
        assertEquals(1, bridge.updates.size)
    }

    @Test
    fun aDirectRouteFillsItsBarAndCompletesAtTheEnd() {
        val direct = route(listOf(train(500, 100, 200, NOW - 5 * MINUTE, NOW + 5 * MINUTE, emptyList())))
        controller.start(direct)
        val initial = bridge.updates[0]
        assertEquals(1, initial.totalStops)
        assertEquals(100, initial.maxProgress)
        assertTrue(initial.progress in 45..55)

        push("getOff", 0, 200)
        val getOff = bridge.updates[1]
        assertEquals("ride.getOff.test", getOff.body)
        assertEquals(1, getOff.currentStop)
        assertEquals(100, getOff.progress)
        // The server re-sends the state every minute; only the push carrying an alert should buzz
        assertTrue(getOff.alertOnce)

        push("arrived", 0, 200)
        assertEquals(1, bridge.updates[2].currentStop)
        assertEquals(100, bridge.updates[2].progress)
    }

    @Test
    fun formatsHoursAndMinutesFromAnHour() {
        assertEquals("ride.arrivingInHoursAndMinutes.test", controller.formatArrivingIn(98))
        assertEquals("ride.arrivingInHours.test", controller.formatArrivingIn(60))
        assertEquals("ride.arrivingIn.test", controller.formatArrivingIn(30))
        assertEquals("ride.departsInHoursAndMinutes.test", controller.formatDepartsIn(98))
        assertEquals("ride.departsInHours.test", controller.formatDepartsIn(60))
        assertEquals("ride.departsIn.test", controller.formatDepartsIn(30))
    }

    @Test
    fun colorsOnlySignificantDelaysAndConnectionIssues() {
        controller.start(buildRoute(10 * MINUTE))
        assertEquals(emptyList<TextHighlight>(), bridge.updates[0].highlights)
        assertFalse(bridge.updates[0].delayed)
        assertEquals(listOf(TextHighlight("ride.connectionIssues.test", SemanticColor.CAUTION)), bridge.updates[0].stale!!.highlights)

        // A routine delay is mentioned but not colored
        push("inTransit", 3, 11)
        assertTrue(bridge.updates[1].body.contains("3 routes.delayTime.test"))
        assertEquals(emptyList<TextHighlight>(), bridge.updates[1].highlights)
        assertFalse(bridge.updates[1].delayed)

        // A significant delay colors its own fragment, and the track ahead
        push("inTransit", 7, 11)
        val delayed = bridge.updates[2]
        assertEquals(listOf(TextHighlight("7 routes.delayTime.test", SemanticColor.DANGER)), delayed.highlights)
        assertFalse(delayed.title.contains("routes.delayTime"))
        assertTrue(delayed.delayed)
        assertTrue(delayed.stale!!.delayed)
    }

    @Test
    fun showsTheTripPlanWithTheTrackerAtTheStartBeforeBoarding() {
        controller.start(buildRoute(10 * MINUTE))
        val waiting = bridge.updates[0]
        assertEquals(5, waiting.totalStops)
        assertEquals(0, waiting.progress)
        assertEquals(500, waiting.maxProgress)
        assertEquals(listOf(300), waiting.transferPoints)
    }

    @Test
    fun keepsTheProgressMadeWhileWaitingAtATransfer() {
        controller.start(buildRoute(-35 * MINUTE))
        push("inExchange", 0, 2)
        assertEquals(5, bridge.updates[1].totalStops)
        assertEquals(300, bridge.updates[1].progress)
        assertEquals(listOf(300), bridge.updates[1].transferPoints)
    }

    @Test
    fun fillsTheBarOnlyUpToTheTransferWhenGettingOffTheFirstTrain() {
        controller.start(buildRoute(-29 * MINUTE))
        push("getOff", 0, 2)
        assertEquals(300, bridge.updates[1].progress)
    }

    @Test
    fun showsThePlatformWhileWaitingATransferIconAndADotWhileRiding() {
        controller.start(buildRoute(10 * MINUTE).withTrain(0) { it.copy(originPlatform = 3) })
        assertEquals(TrackerIcon.Platform, bridge.updates[0].tracker)
        assertEquals("3", bridge.updates[0].trackerLabel)
        assertEquals(TrackerIcon.Dot, bridge.updates[0].stale!!.tracker)

        controller.start(buildRoute(-35 * MINUTE))
        push("inExchange", 0, 2)
        assertEquals(TrackerIcon.Transfer, bridge.updates[2].tracker)
        push("inTransit", 0, 20)
        assertEquals(TrackerIcon.Dot, bridge.updates[3].tracker)
    }

    @Test
    fun placesTheTrackerOnTheRightTrainAroundATransfer() {
        // 25 minutes in: on train 100's last leg (11 -> 2)
        controller.start(buildRoute(-25 * MINUTE))
        push("inTransit", 0, 2)
        assertTrue(bridge.updates[1].progress in 201..299)

        // 45 minutes in: on train 200's first leg (2 -> 20)
        controller.start(buildRoute(-45 * MINUTE))
        push("inTransit", 0, 20)
        assertTrue(bridge.updates[3].progress in 301..399)
    }

    // A push for an earlier ride, or one that arrives after a newer one, doesn't overwrite what the notification shows
    @Test
    fun dropsPushesFromAnEarlierRideOrOlderThanTheOneShown() {
        store.started = NOW
        controller.start(buildRoute(10 * MINUTE))
        push("arrived", 0, 3, sent = NOW - 5 * MINUTE)
        assertEquals(1, bridge.updates.size)

        push("arrived", 0, 3, sent = NOW + 2 * MINUTE)
        push("inTransit", 0, 11, sent = NOW + MINUTE)
        assertEquals(2, bridge.updates.size)
        assertTrue(bridge.updates.last().isArrived)
    }

    // The ride history's final delay: the arrival's own, not one from the way there or from another ride
    @Test
    fun keepsTheDelayTheRideArrivedWith() {
        store.started = NOW
        controller.start(buildRoute(10 * MINUTE))
        push("arrived", 9, 3, sent = NOW - 5 * MINUTE)
        push("inTransit", 2, 3, sent = NOW + MINUTE)
        assertEquals(null, store.arrivalDelay)
        push("arrived", 6, 3, sent = NOW + 2 * MINUTE)
        assertEquals(6, store.arrivalDelay)
    }

    @Test
    fun acceptsLiveUpdatesByTheirSendTime() {
        assertTrue(shouldAcceptLiveUpdate(sentAt = 1_000, startedAt = null, lastAcceptedAt = null))
        // The push server's clock may trail the device's a little
        assertTrue(shouldAcceptLiveUpdate(sentAt = 80_000, startedAt = 100_000, lastAcceptedAt = null))
        assertFalse(shouldAcceptLiveUpdate(sentAt = 60_000, startedAt = 100_000, lastAcceptedAt = null))
        assertTrue(shouldAcceptLiveUpdate(sentAt = 200_000, startedAt = 100_000, lastAcceptedAt = 200_000))
        assertFalse(shouldAcceptLiveUpdate(sentAt = 199_999, startedAt = 100_000, lastAcceptedAt = 200_000))
    }
}
