package com.betterrail.data.ride

import com.betterrail.alarm.ArrivalAlarmSound
import com.betterrail.alarm.ArrivalAlarmState
import com.betterrail.alarm.ArrivalAlarmStop
import com.betterrail.data.routes.RouteItem
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// arrival-alarm.test.ts, plus moves from pushes and the ride lifecycle around the alarm
class ArrivalAlarmsTest {
    private val original = ArrivalAlarm("ride", "same-alarm", 7, listOf(AlarmStop(1, NOW - MINUTE)))
    private val delayed = NOW + 600_000

    private class Holder(initial: RideState, var prefsRideId: String? = initial.id, var reconcilable: Boolean = true) : RideStateHolder {
        private val lock = Mutex()
        override var value = initial
        override fun update(transform: (RideState) -> RideState) {
            value = transform(value)
        }
        override suspend fun persist() = Unit
        override suspend fun <T> locked(block: suspend () -> T): T = lock.withLock { block() }
        override fun persistedRideId() = prefsRideId
        override suspend fun canReconcile() = reconcilable
    }

    private class FakeDevice(var alarm: ArrivalAlarmState?) : AlarmDevice {
        val soundUpdates = mutableListOf<Triple<String, String, String>>()
        val moves = mutableListOf<Map<Int, Long>>()
        var scheduled = 0
        var onSchedule: () -> Unit = {}
        private val lastMoves = mutableMapOf<String, Long>()
        override fun isAuthorized() = true
        override fun canUseFullScreen() = true
        override fun schedule(alarm: ArrivalAlarmState): ArrivalAlarmState {
            onSchedule()
            scheduled++
            this.alarm = alarm
            return alarm
        }
        override fun updateSound(rideId: String, alarmId: String, sound: String): Boolean {
            soundUpdates += Triple(rideId, alarmId, sound)
            alarm = alarm?.copy(sound = ArrivalAlarmSound.fromId(sound))
            return true
        }
        override fun move(rideId: String, alarmId: String, fireDates: Map<Int, Long>): Boolean {
            moves += fireDates
            alarm = alarm?.let { a -> a.copy(stops = a.stops.map { s -> fireDates[s.train]?.let { s.copy(fireDate = it) } ?: s }) }
            return true
        }
        override fun cancel() {
            alarm = null
        }
        override fun current() = alarm
        override fun isRinging() = false
        override fun lastMoveAt(alarmId: String) = lastMoves[alarmId]
        override fun recordMove(alarmId: String, at: Long) {
            lastMoves[alarmId] = at
        }
    }

    private object NoServer : RideBackend {
        override suspend fun startRide(route: RouteItem, token: String?, locale: String) = error("unused")
        override suspend fun endRide(rideId: String) = true
        override suspend fun updateToken(rideId: String, token: String) = true
        override suspend fun setAlarm(rideId: String, token: String, alarmId: String, leadMinutes: Int, stops: List<Int>, locale: String): List<AlarmStop>? = null
        override suspend fun removeAlarm(rideId: String) = true
    }

    private object Texts : AlarmTexts {
        override fun stopText() = "Stop"
        override fun stopTitle(route: RouteItem, train: Int) = "Approaching"
    }

    private fun deviceAlarm(sound: ArrivalAlarmSound = ArrivalAlarmSound.DEFAULT) =
        ArrivalAlarmState("ride", "same-alarm", "Stop", listOf(ArrivalAlarmStop(1, "Approaching", delayed, isScheduled = true)), sound)

    private fun alarms(holder: Holder, device: FakeDevice, sound: String, scope: TestScope) =
        ArrivalAlarms(holder, device, NoServer, Texts, { sound }, { null }, { "en" }, scope) { NOW }

    @Test
    fun changingTheSoundTargetsTheDevicesAlarmEvenWhenTheCachedFireDatePassed() = runTest {
        val holder = Holder(RideState(id = "ride", arrivalAlarm = original))
        val device = FakeDevice(deviceAlarm())
        assertEquals(EnableAlarmResult.Enabled, alarms(holder, device, "morning", this).applySound())
        assertEquals(listOf(Triple("ride", "same-alarm", "morning")), device.soundUpdates)
    }

    @Test
    fun launchReconcilesTheSoundAndKeepsADelayReceivedWhileClosed() = runTest {
        // The process may have exited after saving the choice but before the device's alarm took it
        val holder = Holder(RideState(id = "ride", arrivalAlarm = original.copy(sound = "morning")))
        val device = FakeDevice(deviceAlarm())
        alarms(holder, device, "morning", this).refresh()
        assertEquals(listOf(Triple("ride", "same-alarm", "morning")), device.soundUpdates)
        assertEquals(original.copy(sound = "morning", stops = listOf(AlarmStop(1, delayed))), holder.value.arrivalAlarm)
    }

    @Test
    fun aPushMovesOnlyTheCurrentAlarmAndTheScreenFollows() = runTest {
        val holder = Holder(RideState(id = "ride", arrivalAlarm = original))
        val device = FakeDevice(deviceAlarm())
        val alarms = alarms(holder, device, "default", this)
        assertNull(alarms.movePush("ride", "older-alarm", mapOf(1 to 1_800_000_000.0), sentAt = NOW))
        assertNull(alarms.movePush("other-ride", "same-alarm", mapOf(1 to 1_800_000_000.0), sentAt = NOW))
        assertEquals(true, alarms.movePush("ride", "same-alarm", mapOf(1 to 1_800_000_000.5), sentAt = NOW))
        assertEquals(listOf(mapOf(1 to 1_800_000_000_500L)), device.moves)
        assertEquals(1_800_000_000_500L, holder.value.arrivalAlarm!!.stops.single().fireDate)
    }

    // A newer move to 08:20 must survive an older message for 08:05 arriving after it
    @Test
    fun anOlderMoveArrivingLateIsIgnored() = runTest {
        val device = FakeDevice(deviceAlarm())
        val alarms = alarms(Holder(RideState(id = "ride", arrivalAlarm = original)), device, "default", this)
        assertEquals(true, alarms.movePush("ride", "same-alarm", mapOf(1 to 1_800_001_200.0), sentAt = NOW + 2 * MINUTE))
        assertNull(alarms.movePush("ride", "same-alarm", mapOf(1 to 1_800_000_300.0), sentAt = NOW + MINUTE))
        assertEquals(1_800_001_200_000L, device.alarm!!.stops.single().fireDate)
        assertTrue(shouldApplyAlarmMove(decidedAt = 5, lastMoveAt = null))
        assertFalse(shouldApplyAlarmMove(decidedAt = 4, lastMoveAt = 5))
        // A replayed push (same send time) doesn't apply twice
        assertFalse(shouldApplyAlarmMove(decidedAt = 5, lastMoveAt = 5))
    }

    // The notification's Stop ends the ride outside the lock; an alarm set meanwhile mustn't ring for it
    @Test
    fun anAlarmSetAsTheRideIsStoppedFromTheNotificationIsNotLeftBehind() = runTest {
        val holder = Holder(RideState(id = "ride", route = buildRoute(-10 * MINUTE)))
        val device = FakeDevice(null)
        device.onSchedule = { holder.prefsRideId = null }
        assertEquals(EnableAlarmResult.Failed, alarms(holder, device, "default", this).enable(5))
        assertNull(device.alarm)
        assertNull(holder.value.arrivalAlarm)
    }

    @Test
    fun anAlarmIsScheduledForTheStopsAhead() = runTest {
        val holder = Holder(RideState(id = "ride", route = buildRoute(-10 * MINUTE)))
        val device = FakeDevice(null)
        assertEquals(EnableAlarmResult.Enabled, alarms(holder, device, "road", this).enable(5))
        assertEquals(listOf(0), device.alarm!!.stops.map { it.train })
        assertEquals(device.alarm!!.alarmId, holder.value.arrivalAlarm!!.alarmId)
        assertEquals("road", holder.value.arrivalAlarm!!.sound)
    }

    @Test
    fun anAlarmWhoseRideEndedIsCancelled() = runTest {
        val holder = Holder(RideState(id = null, arrivalAlarm = original))
        val device = FakeDevice(deviceAlarm())
        alarms(holder, device, "default", this).refresh()
        assertNull(holder.value.arrivalAlarm)
        assertNull(device.alarm)
    }

    // The device scheduled it but the ride's write was lost: an alarm nobody can see or turn off goes
    @Test
    fun aDeviceAlarmTheRideDoesNotKnowIsCancelledOnRefresh() = runTest {
        val holder = Holder(RideState(id = "ride", arrivalAlarm = null))
        val device = FakeDevice(deviceAlarm())
        alarms(holder, device, "default", this).refresh()
        assertNull(device.alarm)
    }

    // The ride store failed to read (or the RN ride isn't imported yet): its defaults know no alarm, yet the device's is real
    @Test
    fun anUnloadedRideStateLeavesTheDevicesAlarmAlone() = runTest {
        val holder = Holder(RideState(id = "ride"), reconcilable = false)
        val device = FakeDevice(deviceAlarm())
        alarms(holder, device, "default", this).refresh()
        assertEquals(deviceAlarm(), device.alarm)
        // Once the state loads and still doesn't know it, it's an orphan
        holder.reconcilable = true
        alarms(holder, device, "default", this).refresh()
        assertNull(device.alarm)
    }
}
