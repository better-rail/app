package com.betterrail.data.ride

import com.betterrail.data.telemetry.Analytics

import android.app.NotificationManager
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationManagerCompat
import com.betterrail.R
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.alarm.ArrivalAlarmService
import com.betterrail.alarm.ArrivalAlarmSound
import com.betterrail.alarm.ArrivalAlarmState
import com.betterrail.alarm.ArrivalAlarmStop
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.UUID
import kotlin.math.abs

val ARRIVAL_ALARM_LEAD_MINUTES = listOf(3, 5, 7, 10, 15)

enum class EnableAlarmResult { Enabled, EnabledWithoutFullScreen, TooLate, Denied, Failed }

/** The alarm as the device keeps it ([ArrivalAlarmScheduler]), behind an interface the tests fake. */
interface AlarmDevice {
    /** Exact alarms and notifications (which carry the Stop button) are both allowed */
    fun isAuthorized(): Boolean
    fun canUseFullScreen(): Boolean
    /** Schedules every stop, replacing the current alarm; returns the dates it will ring at. Throws when it can't. */
    fun schedule(alarm: ArrivalAlarmState): ArrivalAlarmState
    fun updateSound(rideId: String, alarmId: String, sound: String): Boolean
    /** Fire dates in ms, by train */
    fun move(rideId: String, alarmId: String, fireDates: Map<Int, Long>): Boolean
    fun cancel()
    fun current(): ArrivalAlarmState?
    fun isRinging(): Boolean
    /** When the move the alarm last took was decided (push send time, or a sync's request time) */
    fun lastMoveAt(alarmId: String): Long?
    fun recordMove(alarmId: String, at: Long)
}

/** The stop titles the alarm rings with. */
interface AlarmTexts {
    fun stopText(): String
    fun stopTitle(route: RouteItem, train: Int): String
    /** The same texts in every app language, by code, so the alarm rings in the language of the moment */
    fun stopTexts(): Map<String, String> = emptyMap()
    fun stopTitles(route: RouteItem, train: Int): Map<String, String> = emptyMap()
}

/** Only a move decided after the one the alarm took applies: messages arrive out of order, and twice (a replay). */
fun shouldApplyAlarmMove(decidedAt: Long, lastMoveAt: Long?): Boolean = lastMoveAt == null || decidedAt > lastMoveAt

/**
 * Port of arrival-alarm.ts: rings before the rider's stops, follows delays the server pushes, and catches up with what
 * the device did while the app wasn't running. Every change runs under the ride lifecycle lock ([RideStateHolder.locked]),
 * so a stop can't interleave with it; requests to the server run one at a time and send what's wanted when they go.
 */
class ArrivalAlarms(
    private val rides: RideStateHolder,
    private val device: AlarmDevice,
    private val backend: RideBackend,
    private val texts: AlarmTexts,
    private val selectedSound: suspend () -> String,
    private val pushToken: suspend () -> String?,
    private val locale: () -> String,
    private val scope: CoroutineScope,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val server = Mutex()

    private fun state(alarm: ArrivalAlarm, route: RouteItem) = ArrivalAlarmState(
        rideId = alarm.rideId,
        alarmId = alarm.alarmId,
        stopText = texts.stopText(),
        stops = alarm.stops.map { ArrivalAlarmStop(it.train, texts.stopTitle(route, it.train), it.fireDate, isScheduled = true, titles = texts.stopTitles(route, it.train)) },
        sound = ArrivalAlarmSound.fromId(alarm.sound),
        stopTexts = texts.stopTexts(),
    )

    /** Rings `leadMinutes` before each of the `chosen` stops, or the ones the rider chose before. */
    suspend fun enable(leadMinutes: Int, chosen: List<Int>? = null): EnableAlarmResult = rides.locked { enableLocked(leadMinutes, chosen) }

    private suspend fun enableLocked(leadMinutes: Int, chosen: List<Int>?): EnableAlarmResult {
        // A ride state that can't be saved (unread, or set aside) would lose the alarm it's given: fail visibly instead
        if (!rides.canReconcile()) return EnableAlarmResult.Failed
        val start = rides.value
        val rideId = start.id ?: return EnableAlarmResult.Failed
        val route = start.route ?: return EnableAlarmResult.Failed
        // Only the device knows which stops rang: a push may have moved one past its time
        start.arrivalAlarm?.let { updateFromDevice(it) }
        val current = rides.value
        val time = now()
        val stops = arrivalAlarmStops(route, chosen ?: current.arrivalAlarmStops, time)
            .filter { it !in current.arrivalAlarmRangStops }
            .map { AlarmStop(it, arrivalAlarmFireDate(route, it, leadMinutes)) }
            // A stop too close to ring before still leaves the later ones
            .filter { it.fireDate > time }
        if (stops.isEmpty()) return EnableAlarmResult.TooLate
        if (!device.isAuthorized()) return EnableAlarmResult.Denied

        // A new id even when only the lead time or stops change, so a push for the old setting can't move it
        var alarm = ArrivalAlarm(rideId, UUID.randomUUID().toString(), leadMinutes, stops, selectedSound())
        val previous = current.arrivalAlarm
        // The ride's state goes to disk first: a process death before scheduling then leaves a state the next
        // refresh drops, rather than an alarm that rings while the app shows it off
        rides.update { it.copy(arrivalAlarm = alarm, arrivalAlarmStops = chosen ?: current.arrivalAlarmStops, pendingArrivalAlarmRemoval = null) }
        rides.persist()
        // The notification's Stop ends a ride outside the lock
        if (rides.persistedRideId() != rideId) return revert(previous)
        val scheduled = try {
            device.schedule(state(alarm, route))
        } catch (e: Exception) {
            return revert(previous)
        }
        if (rides.persistedRideId() != rideId) {
            device.cancel()
            return revert(null)
        }
        alarm = alarm.copy(stops = alarm.stops.map { stop -> stop.copy(fireDate = scheduled.stops.find { it.train == stop.train }?.fireDate ?: stop.fireDate) })
        rides.update { it.copy(arrivalAlarm = alarm) }
        Analytics.track(
            "arrival_alarm_enabled",
            mapOf(
                "lead_minutes" to leadMinutes,
                "stop_count" to alarm.stops.size,
                "sound" to alarm.sound,
                "has_transfer_stop" to alarm.stops.any { it.train < route.trains.size - 1 },
            ),
        )

        // Moves arrive as data messages, which reach the app without the notification permission
        scope.launch { syncWithServer() }
        return fullScreenResult()
    }

    private suspend fun revert(previous: ArrivalAlarm?): EnableAlarmResult {
        rides.update { it.copy(arrivalAlarm = previous?.takeIf { device.current()?.alarmId == it.alarmId }) }
        rides.persist()
        return EnableAlarmResult.Failed
    }

    /** Asks once to let the alarm take over the lock screen; without it, it still rings as a heads-up notification. */
    private fun fullScreenResult(): EnableAlarmResult {
        if (rides.value.arrivalAlarmFullScreenPrompted || device.canUseFullScreen()) return EnableAlarmResult.Enabled
        rides.update { it.copy(arrivalAlarmFullScreenPrompted = true) }
        return EnableAlarmResult.EnabledWithoutFullScreen
    }

    /** Checks or unchecks a stop, and moves the alarm to the new stops when it's on. */
    suspend fun toggleStop(train: Int): EnableAlarmResult? = rides.locked {
        val state = rides.value
        val route = state.route ?: return@locked null
        val current = arrivalAlarmStops(route, state.arrivalAlarmStops, now())
        val chosen = toggleArrivalAlarmStop(current, train)
        // The alarm keeps at least one stop that can still ring; turning it off is its own action
        if (chosen == null || chosen.none { it !in state.arrivalAlarmRangStops }) return@locked null

        val alarm = state.arrivalAlarm
        val adding = train !in current
        if (alarm != null && adding && arrivalAlarmFireDate(route, train, alarm.leadMinutes) <= now()) return@locked EnableAlarmResult.TooLate
        if (alarm == null) {
            rides.update { it.copy(arrivalAlarmStops = chosen) }
            return@locked null
        }
        enableLocked(alarm.leadMinutes, chosen)
    }

    /** Gives the alarm the sound picked in Settings, keeping its schedule. */
    suspend fun applySound(): EnableAlarmResult? = rides.locked { applySoundLocked() }

    private suspend fun applySoundLocked(): EnableAlarmResult? = runCatching {
        val alarm = rides.value.arrivalAlarm ?: return null
        val sound = selectedSound()
        if ((alarm.sound ?: "default") == sound) return null
        if (!device.updateSound(alarm.rideId, alarm.alarmId, sound)) return EnableAlarmResult.Failed
        rides.update { it.copy(arrivalAlarm = alarm.copy(sound = sound)) }
        EnableAlarmResult.Enabled
    }.getOrDefault(EnableAlarmResult.Failed)

    suspend fun disable() {
        val rideId = rides.locked {
            val state = rides.value
            val alarm = state.arrivalAlarm ?: return@locked null
            device.cancel()
            Analytics.track("arrival_alarm_disabled", mapOf("lead_minutes" to alarm.leadMinutes))
            // Written down before the request, which is retried on the next foreground until the server lets go
            val rideId = state.id?.takeUnless(RideEvents::isLocalRide)
            rides.update { it.copy(arrivalAlarm = null, pendingArrivalAlarmRemoval = rideId) }
            rides.persist()
            rideId
        } ?: return
        scope.launch { removeFromServer(rideId) }
    }

    /** DELETE the server's alarm; an ended ride took it with it already. */
    private suspend fun removeFromServer(pending: String) = server.withLock {
        // A newer alarm replaced the removal while this waited
        if (rides.value.pendingArrivalAlarmRemoval != pending) return@withLock
        if (pending == rides.value.id && !backend.removeAlarm(pending)) return@withLock
        rides.locked { if (rides.value.pendingArrivalAlarmRemoval == pending) rides.update { it.copy(pendingArrivalAlarmRemoval = null) } }
    }

    /**
     * Hands the alarm to the server, which pushes new times as the delay changes, and applies the times it answers
     * with. One request at a time, each sending the alarm as it is when the request goes.
     */
    suspend fun syncWithServer() = server.withLock {
        val state = rides.value
        val alarm = state.arrivalAlarm ?: return@withLock
        val rideId = state.id ?: return@withLock
        val rang = state.arrivalAlarmRangStops
        val pending = alarm.stops.filter { it.train !in rang && it.fireDate > now() }
        if (state.route == null || alarm.rideId != rideId || pending.isEmpty()) return@withLock

        val token = pushToken() ?: return@withLock
        val requestedAt = now()
        val stops = backend.setAlarm(rideId, token, alarm.alarmId, alarm.leadMinutes, pending.map { it.train }, locale()) ?: return@withLock
        rides.locked {
            // The rider changed or turned off the alarm while the request was in flight
            val current = rides.value.arrivalAlarm
            if (current?.alarmId != alarm.alarmId) return@locked
            // A push decided after this request already moved it
            if (!shouldApplyAlarmMove(requestedAt, device.lastMoveAt(alarm.alarmId))) return@locked
            val moved = stops.any { stop ->
                val own = current.stops.find { it.train == stop.train }
                own != null && stop.train !in rang && abs(stop.fireDate - own.fireDate) >= MIN_ALARM_MOVE_MS
            }
            if (moved && runCatching { device.move(rideId, current.alarmId, stops.associate { it.train to it.fireDate }) }.getOrDefault(false)) {
                device.recordMove(current.alarmId, requestedAt)
                updateFromDevice(current)
            }
        }
    }

    /** Updates the alarm with what the device has: stops a push moved, ones that rang, ones that won't. False without it. */
    private fun updateFromDevice(alarm: ArrivalAlarm): Boolean {
        val native = device.current()
        if (native == null || !native.alarmId.equals(alarm.alarmId, ignoreCase = true)) return false

        val rang = rides.value.arrivalAlarmRangStops.toMutableList()
        var missed = false
        var newlyRang = false
        val stops = alarm.stops.flatMap { stop ->
            val own = native.stops.find { it.train == stop.train }
            if (stop.train in rang || own == null) return@flatMap listOf(stop)
            when (own.status) {
                "rang" -> {
                    Analytics.track("arrival_alarm_rang", mapOf("lead_minutes" to alarm.leadMinutes))
                    rang += stop.train
                    newlyRang = true
                    listOf(stop.copy(fireDate = own.fireDate))
                }
                // It didn't ring, so it isn't counted as rang, but the alarm no longer has it
                "missed" -> {
                    Analytics.track("arrival_alarm_missed", mapOf("lead_minutes" to alarm.leadMinutes))
                    missed = true
                    emptyList()
                }
                else -> listOf(stop.copy(fireDate = own.fireDate))
            }
        }

        // The rider changed the alarm in the meantime, but what rang still did
        if (rides.value.arrivalAlarm?.alarmId != alarm.alarmId) {
            rides.update { it.copy(arrivalAlarmRangStops = rang) }
            return true
        }
        val done = stops.all { it.train in rang }
        // A stop gone without ringing stays in the device's alarm; clear it, unless one is ringing right now
        if (done && missed && !newlyRang) device.cancel()
        rides.update {
            it.copy(
                arrivalAlarm = if (done) null else alarm.copy(stops = stops, sound = native.sound.id),
                arrivalAlarmRangStops = rang,
            )
        }
        return true
    }

    /** Catches up with what happened to the alarm while the app wasn't running (RN `refreshArrivalAlarm`). */
    suspend fun refresh() {
        val pendingRemoval = rides.locked { refreshLocked() }
        pendingRemoval?.let { scope.launch { removeFromServer(it) } }
        if (rides.value.arrivalAlarm != null) scope.launch { syncWithServer() }
    }

    private suspend fun refreshLocked(): String? {
        // A ride state that failed to load (or whose RN copy isn't imported yet) can't tell an orphan from its own
        // alarm, so nothing is cancelled or cleared until it can
        if (!rides.canReconcile()) return null
        val state = rides.value
        val native = device.current()
        // A device alarm the ride doesn't know of (its state write was lost, or the ride ended without the app) can't
        // be seen or turned off, so it goes; one ringing right now is left to its Stop button
        val known = state.id != null && native?.rideId == state.id && state.arrivalAlarm?.alarmId.equals(native?.alarmId, ignoreCase = true)
        if (native != null && !known && native.stops.any { it.isScheduled } && !device.isRinging()) device.cancel()

        val alarm = state.arrivalAlarm ?: return state.pendingArrivalAlarmRemoval
        // The ride ended without the app noticing
        if (alarm.rideId != state.id) {
            device.cancel()
            rides.update { it.copy(arrivalAlarm = null) }
            return state.pendingArrivalAlarmRemoval
        }
        if (!updateFromDevice(alarm)) {
            rides.update { it.copy(arrivalAlarm = null) }
            return state.pendingArrivalAlarmRemoval
        }
        applySoundLocked()
        return state.pendingArrivalAlarmRemoval
    }

    /**
     * Applies an `arrival-alarm` push (fire dates in seconds) sent at `sentAt`: whether it moved the alarm, or null when
     * it's for no current alarm or older than the move the alarm already took.
     */
    suspend fun movePush(rideId: String, alarmId: String, fireDatesSeconds: Map<Int, Double>, sentAt: Long): Boolean? = rides.locked {
        val current = device.current()
        // A push for an alarm the rider turned off or changed, or whose stops all rang
        // Ids compared as the scheduler compares them
        if (current == null || !current.alarmId.equals(alarmId, ignoreCase = true) || current.rideId != rideId || current.stops.none { it.isScheduled }) return@locked null
        if (!shouldApplyAlarmMove(sentAt, device.lastMoveAt(alarmId))) return@locked null
        val moved = runCatching { device.move(rideId, alarmId, fireDatesSeconds.mapValues { (it.value * 1000).toLong() }) }.getOrDefault(false)
        if (moved) {
            Analytics.track("arrival_alarm_rescheduled", mapOf("source" to "push"))
            device.recordMove(alarmId, sentAt)
            // The screen shows the new time without waiting for the next refresh
            rides.value.arrivalAlarm?.takeIf { it.alarmId.equals(alarmId, ignoreCase = true) }?.let { updateFromDevice(it) }
        }
        moved
    }

    private companion object {
        // Smaller moves aren't worth rescheduling
        const val MIN_ALARM_MOVE_MS = 60_000L
    }
}

class AndroidAlarmDevice(private val context: Context) : AlarmDevice {
    override fun isAuthorized(): Boolean {
        val notifications = NotificationManagerCompat.from(context)
        // The alarm's own channel can be turned off on its own, which hides the Stop button
        val channelBlocked = notifications.getNotificationChannelCompat(ArrivalAlarmService.CHANNEL_ID)?.importance == NotificationManagerCompat.IMPORTANCE_NONE
        return ArrivalAlarmScheduler.canScheduleExactAlarms(context) && notifications.areNotificationsEnabled() && !channelBlocked
    }

    override fun canUseFullScreen(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE || context.getSystemService(NotificationManager::class.java).canUseFullScreenIntent()

    override fun schedule(alarm: ArrivalAlarmState): ArrivalAlarmState {
        // A new alarm replaces one that's ringing
        ArrivalAlarmService.stopRinging()
        return ArrivalAlarmScheduler.schedule(context, alarm)
    }

    override fun updateSound(rideId: String, alarmId: String, sound: String) =
        ArrivalAlarmScheduler.updateSound(context, rideId, alarmId, ArrivalAlarmSound.fromId(sound))

    override fun move(rideId: String, alarmId: String, fireDates: Map<Int, Long>) = ArrivalAlarmScheduler.move(context, rideId, alarmId, fireDates)

    override fun cancel() = ArrivalAlarmScheduler.cancel(context)

    override fun current(): ArrivalAlarmState? = ArrivalAlarmScheduler.current(context)

    override fun isRinging() = ArrivalAlarmService.isRinging

    private val moves get() = context.getSharedPreferences("arrival_alarm_moves", Context.MODE_PRIVATE)

    override fun lastMoveAt(alarmId: String): Long? = moves.getLong(alarmId, 0).takeIf { it > 0 }

    // Only the current alarm's entry is kept
    override fun recordMove(alarmId: String, at: Long) {
        moves.edit().clear().putLong(alarmId, at).commit()
    }
}

class AndroidAlarmTexts(private val context: Context, private val stations: StationsRepository) : AlarmTexts {
    private fun resources(language: AppLanguage): Context {
        val config = android.content.res.Configuration(context.resources.configuration).apply { setLocale(java.util.Locale.forLanguageTag(language.code)) }
        return context.createConfigurationContext(config)
    }

    override fun stopText(): String = stopTextIn(AppLanguages.current(context))

    override fun stopTitle(route: RouteItem, train: Int): String = stopTitleIn(route, train, AppLanguages.current(context))

    override fun stopTexts() = AppLanguage.entries.associate { it.code to stopTextIn(it) }

    override fun stopTitles(route: RouteItem, train: Int) = AppLanguage.entries.associate { it.code to stopTitleIn(route, train, it) }

    private fun stopTextIn(language: AppLanguage) = resources(language).getString(R.string.ride_alarmStop)

    private fun stopTitleIn(route: RouteItem, train: Int, language: AppLanguage): String {
        val station = stations[route.trains[train].destinationStationId.toString()]?.name(language).orEmpty()
        val isTransfer = train < route.trains.size - 1
        return resources(language).getString(if (isTransfer) R.string.ride_alarmTitleTransfer else R.string.ride_alarmTitle, station)
    }
}
