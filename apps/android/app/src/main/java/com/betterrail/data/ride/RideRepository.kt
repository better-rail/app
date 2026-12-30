package com.betterrail.data.ride

import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationManagerCompat
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.liveride.EndRideWorker
import com.betterrail.liveride.LiveRideNotifier
import androidx.work.await
import com.betterrail.data.migration.LegacyMigration
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.ResetMarkers
import com.betterrail.data.prefs.RideData
import com.betterrail.data.push.PushTokens
import com.betterrail.data.routes.RouteApi
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.expectedArrival
import com.betterrail.data.stations.StationsRepository
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import javax.inject.Inject
import javax.inject.Singleton

/** Reads and changes the ride state; [ArrivalAlarms] works through it. */
interface RideStateHolder {
    val value: RideState
    fun update(transform: (RideState) -> RideState)
    /** Waits until the persisted part of the state is on disk */
    suspend fun persist()
    /** Runs `block` holding the ride lifecycle lock that starting, stopping and the alarm's changes share */
    suspend fun <T> locked(block: suspend () -> T): T
    /** The active ride's id as the notification's receivers see it, which can change outside the lock */
    fun persistedRideId(): String?
    /**
     * Whether the persisted ride state is the rider's (it loaded, and the RN ride was imported or replaced natively),
     * so an alarm it doesn't know of is really an orphan. Retries a failed read.
     */
    suspend fun canReconcile(): Boolean = true
}

/** Something the UI should tell the rider about. */
enum class RideMessage { StartFailed, RideExists, PermissionsNeeded }

/**
 * The single owner of the live ride (RN `useRideStore` plus notification-helpers' ride start and end). The ride's id
 * and route live in [RidePrefs], which the notification's receivers share; the rest persists in the `ride` store.
 * Starting, stopping and the alarm's changes run one at a time under [locked], re-checking the ride inside it.
 * Usable from a push or a receiver: nothing here needs an activity.
 */
@Singleton
class RideRepository @Inject constructor(
    @ApplicationContext private val context: Context,
    private val stores: AppStores,
    private val backend: RideBackend,
    private val pushTokens: PushTokens,
    private val routeApi: RouteApi,
    private val history: RideHistory,
    stations: StationsRepository,
) : RideStateHolder {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val prefs = RidePrefs(context)
    private val stoppedRides = StoppedRides(context)
    private val state = MutableStateFlow(RideState())
    private val initLock = Mutex()
    private val lifecycle = Mutex()
    private var initialized = false
    private var arrivalTimer: Job? = null
    private var startJob: Job? = null
    private val messages = MutableSharedFlow<RideMessage>(extraBufferCapacity = 2)

    val rides: StateFlow<RideState> = state.asStateFlow()
    val events: SharedFlow<RideMessage> = messages.asSharedFlow()

    val controller = LiveRideController(NotifierBridge(context), prefs, AndroidLiveRideTexts(context, stations))

    override val value: RideState get() = state.value

    // The stored ride state was read; until then nothing is written over it (a failed read left defaults in memory)
    @Volatile private var persistedLoaded = false

    init {
        // One writer, in order: each change to the persisted part is written after the one before it
        scope.launch {
            state.map { it.persisted() }.distinctUntilChanged().drop(1).collect { data -> if (persistedLoaded) stores.ride.updateData { data } }
        }
    }

    override fun update(transform: (RideState) -> RideState) {
        val before = state.value
        state.update(transform)
        val after = state.value
        if (before.id != after.id || before.route != after.route) armArrivalTimer(after)
    }

    override suspend fun persist() {
        if (persistedLoaded) stores.ride.updateData { state.value.persisted() }
    }

    /** "Delete all data" replaces the stored state whether or not it could be read */
    suspend fun persistReset() {
        persistedLoaded = true
        persist()
    }

    override suspend fun canReconcile(): Boolean {
        if (!persistedLoaded) loadPersisted()
        if (!persistedLoaded) return false
        // A ride file set aside as unreadable holds the rider's real alarm: its defaults decide nothing
        if (stores.ledger.isDamaged("ride")) return false
        val migration = runCatching { stores.migration.data.first() }.getOrNull() ?: return false
        return LegacyMigration.resolved(migration, stores.ledger, "ride")
    }

    /** Reads the stored ride state into memory; a failed read leaves [persistedLoaded] false for a later retry. */
    private suspend fun loadPersisted() {
        val data = runCatching { stores.ride.data.first() }.onFailure { Log.w(TAG, "Couldn't read the ride state: ${it.javaClass.simpleName}") }.getOrNull() ?: return
        update {
            it.copy(
                rideCount = data.rideCount,
                arrivalAlarm = data.arrivalAlarm,
                arrivalAlarmStops = data.arrivalAlarmStops,
                arrivalAlarmRangStops = data.arrivalAlarmRangStops,
                pendingArrivalAlarmRemoval = data.pendingArrivalAlarmRemoval,
                arrivalAlarmFullScreenPrompted = data.arrivalAlarmFullScreenPrompted,
            )
        }
        persistedLoaded = true
    }

    override suspend fun <T> locked(block: suspend () -> T): T = lifecycle.withLock { block() }

    override fun persistedRideId(): String? = prefs.rideId

    private fun RideState.persisted() = RideData(rideCount, arrivalAlarm, arrivalAlarmStops, arrivalAlarmRangStops, pendingArrivalAlarmRemoval, arrivalAlarmFullScreenPrompted)

    /** Loads the ride once per process, after the legacy import. Safe to call from any entry point. */
    suspend fun initialize() = initLock.withLock {
        if (initialized) return@withLock
        // Listening before the prefs are read, so a Stop from the notification during startup isn't missed. The stop
        // re-reads the ride under the lock, so a Stop landing between the read below and its publication still ends it.
        RideEvents.addStopListener {
            scope.launch {
                stoppedRides.recordIn(history)
                locked { stopIfStoppedOutside() }
            }
        }
        val taken = history.authorize()
        stoppedRides.recordIn(history)
        // Server ends a killed process wrote down but never handed to WorkManager; a Stop it was in the middle of finishes
        // locally too, so the ended ride doesn't come back as active
        val ended = EndRideWorker.recoverPending(context)
        prefs.rideId?.takeIf { it in ended }?.let { id ->
            // Stopped, but killed before the receiver kept its route
            prefs.route()?.let { history.record(RideRecord.of(id, it, prefs.routeUpdatedAt, end = RideRecord.End.Stopped), taken = taken) }
            synchronized(LiveRideLock) { prefs.clear() }
        }
        locked {
            val id = prefs.rideId
            val route = id?.let { prefs.route() }
            if (id != null && route == null) {
                // An id without its route can be neither shown nor stopped, so its server ride ends here
                prefs.clear()
                if (!RideEvents.isLocalRide(id)) EndRideWorker.enqueue(context, RidePrefs.API_BASE_URL, id)
            }
            update { it.copy(id = id.takeIf { route != null }, route = route) }
        }
        loadPersisted()
        refreshPermissions()
        scope.launch { pushTokens.refreshed.collect { reconcileToken() } }
        // A token that rotated offline reaches the ride's server record once there's a network again
        runCatching {
            context.getSystemService(android.net.ConnectivityManager::class.java).registerDefaultNetworkCallback(object : android.net.ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: android.net.Network) {
                    if (prefs.pendingToken != null) scope.launch { reconcileToken() }
                }
            })
        }
        initialized = true
        scope.launch { reconcileToken() }
    }

    /** The notification's Stop cleared the ride's prefs without the app: the app's copy follows. Holding the lock. */
    private suspend fun stopIfStoppedOutside() {
        val id = state.value.id ?: return
        if (prefs.rideId == null) stopLocked(id)
    }

    /**
     * Hands a rotated push token to the active ride's server record; kept until the server has it, and retried on every
     * foreground and token event until then.
     */
    suspend fun reconcileToken() = locked { reconcileTokenLocked() }

    // Under the lifecycle lock, so a rotation during a start is applied once the ride's id is installed
    private suspend fun reconcileTokenLocked() {
        prefs.pendingToken ?: return
        val id = state.value.id
        // Without a ride, the next ride starts with the current token anyway
        if (id == null || RideEvents.isLocalRide(id)) {
            prefs.pendingToken = null
            return
        }
        val token = prefs.pendingToken ?: return
        if (backend.updateToken(id, token) && prefs.pendingToken == token) prefs.pendingToken = null
    }

    /** The ride as the notification's receivers left it, e.g. after a push started one while the app was closed. */
    suspend fun reloadFromPrefs() {
        locked {
            val id = prefs.rideId
            val route = id?.let { prefs.route() }
            val current = state.value
            if (id == null && current.id != null) stopLocked(current.id)
            else if (id != null && route != null && id != current.id) update { it.copy(id = id, route = route) }
        }
    }

    // Checks run one at a time, so the last check to run is the last to publish (and reads the newest system state)
    private val permissionLock = Any()
    private val permissionRequests = java.util.concurrent.atomic.AtomicInteger()

    /** [refreshPermissions] off the caller's thread; requests that pile up while one runs collapse into the latest. */
    fun refreshPermissionsInBackground() {
        val request = permissionRequests.incrementAndGet()
        scope.launch(Dispatchers.IO) { if (request == permissionRequests.get()) refreshPermissions() }
    }

    fun refreshPermissions() = synchronized(permissionLock) {
        val notifications = NotificationManagerCompat.from(context)
        val promoted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            val allowed = runCatching { context.getSystemService(android.app.NotificationManager::class.java).canPostPromotedNotifications() }.getOrDefault(false)
            // Some Android 16 phones (e.g. TCL on 16.0) have no Live Updates page, so nothing the rider could turn on
            val hasPage = Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS).resolveActivity(context.packageManager) != null
            liveUpdatesState(allowed, hasPage)
        } else {
            null
        }
        update {
            it.copy(
                permissions = NotificationPermissionState(
                    // The live ride's own channel can be off while the app's other notifications are on
                    granted = notifications.areNotificationsEnabled() && !isLiveRideChannelBlocked(context),
                    canPromoteOngoing = promoted,
                    canScheduleExactAlarms = ArrivalAlarmScheduler.canScheduleExactAlarms(context),
                ),
            )
        }
    }

    /**
     * Checks the permissions again before a manual start: the screen's copy is refreshed off the main thread, so the
     * button can still show a state from before the rider changed a setting. Asks for them when they're missing.
     */
    private fun permissionsAllowStart(): Boolean {
        refreshPermissions()
        if (canStartRide(state.value.permissions)) return true
        messages.tryEmit(RideMessage.PermissionsNeeded)
        return false
    }

    /** A manual start; a ride that's already running (another tap, or an auto-start) makes it ask first. */
    fun startRide(route: RouteItem) {
        val taken = ResetMarkers.generation(context)
        startJob = scope.launch {
            if (!permissionsAllowStart()) return@launch
            locked {
                if (!ResetMarkers.mayWrite(context, taken)) return@locked
                if (state.value.id != null) messages.tryEmit(RideMessage.RideExists)
                else if (startLocked(route) == null) messages.tryEmit(RideMessage.StartFailed)
            }
        }
    }

    /** Stop while the ride is still starting: the start is abandoned, and a ride the server already made is ended. */
    fun cancelStart() {
        startJob?.cancel()
    }

    /** Stops the current ride, then starts this one (the "start a new ride" choice). */
    fun replaceRide(rideId: String, route: RouteItem) {
        val taken = ResetMarkers.generation(context)
        startJob = scope.launch {
            if (!permissionsAllowStart()) return@launch
            locked {
                if (!ResetMarkers.mayWrite(context, taken)) return@locked
                stopLocked(rideId)
                if (state.value.id == null && startLocked(route) == null) messages.tryEmit(RideMessage.StartFailed)
            }
        }
    }

    /** A ride a recurring ride's push started in the background (RN `startAutoStartedRide`). */
    suspend fun startInBackground(route: RouteItem, taken: Int = ResetMarkers.generation(context)): String? {
        initialize()
        return locked {
            // A reset since the push authorized this start
            if (!ResetMarkers.mayWrite(context, taken)) return@locked null
            // The notification's Stop may have ended it while nothing listened
            state.value.id?.takeIf { prefs.rideId == null }?.let { stopLocked(it) }
            val current = state.value
            // One ride at a time; one that's over is stopped, as an arrival while the app stays closed keeps its id
            if (current.id != null) {
                val over = current.route == null || isRideOver(current.route, System.currentTimeMillis())
                if (!over) return@locked null
                stopLocked(current.id, end = null)
            }
            startLocked(route, countRide = false).also { persist() }
        }
    }

    // Called holding the lifecycle lock
    private suspend fun startLocked(route: RouteItem, countRide: Boolean = true): String? {
        update { it.copy(loading = true, route = route, arrivalAlarmStops = null, arrivalAlarmRangStops = emptyList()) }
        val rideId = try {
            begin(route).also { rideId ->
                update { it.copy(id = rideId, loading = false, rideCount = it.rideCount + if (countRide) 1 else 0) }
            }
        } catch (e: CancellationException) {
            withContext(NonCancellable) { update { it.copy(route = null, id = null, loading = false) } }
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Couldn't start the ride: ${(e as? RideStartError)?.stage ?: e.javaClass.simpleName} ${e.message}")
            update { it.copy(route = null, id = null, loading = false) }
            controller.stop()
            return null
        }
        // Outside the start's own handling, which would take the ride down with it
        val source = if (countRide) RideRecord.Source.Manual else RideRecord.Source.Automatic
        history.record(RideRecord.of(rideId, route, delaysAt = prefs.startedAt(), source = source, startedAt = prefs.startedAt()))
        return rideId
    }

    /** Starts the ride on the server and shows its notification (RN `startRideNotifications`). */
    private suspend fun begin(route: RouteItem): String {
        val token = if (backend.needsPushToken) pushTokens.token() else null
        val requestedAt = System.currentTimeMillis()
        // Out of the caller's hands once sent: a Stop meanwhile ends whatever ride the server answers with
        val rideId = requestOutlivingCaller(scope, { backend.startRide(route, token, AppLanguages.current(context).code) }) { id ->
            if (!RideEvents.isLocalRide(id)) EndRideWorker.enqueue(context, RidePrefs.API_BASE_URL, id)
        }
        // Stopped while the request was out: the server's ride ends instead of being shown
        if (!currentCoroutineContext().isActive) {
            if (!RideEvents.isLocalRide(rideId)) EndRideWorker.enqueue(context, RidePrefs.API_BASE_URL, rideId)
            throw CancellationException("The start was cancelled")
        }
        try {
            prefs.saveRide(rideId, route, requestedAt)
            controller.start(route)
        } catch (e: Exception) {
            // The server already created the ride, so end it and drop what was kept for it
            controller.stop()
            if (!RideEvents.isLocalRide(rideId)) EndRideWorker.enqueue(context, RidePrefs.API_BASE_URL, rideId)
            throw RideStartError("notification", "Couldn't display the live ride notification", cause = e)
        }
        return rideId
    }

    suspend fun stopRide(rideId: String) = locked { stopLocked(rideId) }

    /**
     * "Delete all data": a start in flight is abandoned (a ride the server made is ended); then, holding the lifecycle
     * lock for the whole of [rest] (the reset's other steps), every trace of a ride goes. A start queued meanwhile
     * finds a new reset generation once it gets the lock, and doesn't start.
     */
    suspend fun resetAll(rest: suspend () -> Unit) {
        startJob?.cancel()
        locked {
            state.value.id?.let { stopLocked(it) }
            // A ride the receivers still hold without the app having it
            prefs.rideId?.let { id -> if (!RideEvents.isLocalRide(id)) EndRideWorker.enqueue(context, RidePrefs.API_BASE_URL, id) }
            controller.stop()
            prefs.pendingToken = null
            update {
                it.copy(
                    loading = false, id = null, route = null, rideCount = 0, arrivalAlarm = null, arrivalAlarmStops = null,
                    arrivalAlarmRangStops = emptyList(), pendingArrivalAlarmRemoval = null, arrivalAlarmFullScreenPrompted = false,
                )
            }
            persistReset()
            rest()
        }
    }

    fun stopRideAsync(rideId: String) {
        scope.launch { stopRide(rideId) }
    }

    private fun endRideAsync(rideId: String, end: RideRecord.End?, finalRoute: RouteItem?) {
        scope.launch { locked { stopLocked(rideId, end, finalRoute) } }
    }

    /**
     * Called holding the lifecycle lock.
     *
     * @param end how the ride ended, for the ride history; null when that isn't known
     * @param finalRoute the route as just read again, with the delays the ride ended with
     */
    private suspend fun stopLocked(rideId: String, end: RideRecord.End? = RideRecord.End.Stopped, finalRoute: RouteItem? = null) {
        // Several signals can end the same ride; only the first one ends it
        if (state.value.id != rideId) return
        // Before the ride's prefs are cleared
        recordEnd(rideId, end, finalRoute)
        // The ride's alarm goes with it, whatever the state says: its write can lag the device's
        ArrivalAlarmScheduler.cancel(context)
        // The server's end is handed to WorkManager before anything local is cleared, and retries on its own
        if (!prefs.consumeNativeStop(rideId) && !RideEvents.isLocalRide(rideId)) {
            EndRideWorker.enqueue(context, RidePrefs.API_BASE_URL, rideId).await()
        }
        controller.stop()
        update {
            it.copy(
                loading = false, id = null, route = null, arrivalAlarm = null, arrivalAlarmStops = null,
                arrivalAlarmRangStops = emptyList(), pendingArrivalAlarmRemoval = null,
            )
        }
        persist()
    }

    private fun recordEnd(rideId: String, end: RideRecord.End?, finalRoute: RouteItem?) {
        val now = System.currentTimeMillis()
        val route = state.value.route ?: return
        val ride = RideRecord.of(rideId, route, prefs.routeUpdatedAt, end = end, stoppedAt = now.takeIf { end == RideRecord.End.Stopped })
        val arrival = prefs.arrivalDelay
        val sightings = listOfNotNull(
            if (arrival != null) ride.arrived(arrival) else ride,
            // On top of the stored route's delays: the day's trains may no longer list any
            finalRoute?.let { RideRecord.of(rideId, it, now) },
        )
        history.record(*sightings.toTypedArray())
    }

    /** Fresher data for the ride's route, unless it's a different ride or transfer selection by now. */
    fun setRoute(route: RouteItem) {
        // Through the ride lock and the live lock: a Stop between the check and the write can't leave a route behind
        scope.launch {
            locked {
                val current = state.value.route ?: return@locked
                val id = state.value.id ?: return@locked
                if (!isSameRoute(current, route) || current.viaStationId != route.viaStationId || current.trainNumbers != route.trainNumbers) return@locked
                if (current == route) return@locked
                val seen = RideRecord.of(id, current, prefs.routeUpdatedAt)
                synchronized(LiveRideLock) {
                    if (prefs.rideId != id) return@locked
                    prefs.saveRoute(route)
                }
                if (!seen.isCoveredBy(RideRecord.of(id, route, System.currentTimeMillis()))) history.record(seen)
                update { it.copy(route = route) }
            }
        }
    }

    /** Checks for arrival while the process lives. Each route refresh re-arms it with the new delay. */
    private fun armArrivalTimer(ride: RideState) {
        arrivalTimer?.cancel()
        val id = ride.id ?: return
        val route = ride.route ?: return
        arrivalTimer = scope.launch {
            delay((arrivalOf(route) - System.currentTimeMillis()).coerceAtLeast(0))
            confirmArrival(id, route)
        }
    }

    private fun arrivalOf(route: RouteItem) = expectedArrival(route).epochMs()

    /** The stored route goes stale away from route details, so the ride ends only once fresh delays agree it arrived. */
    private suspend fun confirmArrival(id: String, route: RouteItem) {
        while (true) {
            val fresh = runCatching { refetch(route) }.getOrNull()
            val current = state.value
            if (current.id != id || current.route != route) return
            val now = System.currentTimeMillis()
            when {
                fresh != null && arrivalOf(fresh) > now -> return setRoute(fresh)
                // Its own job: stopping re-arms this timer, which would cancel the stop halfway
                // A cancelled train's times pass too, without the rider arriving
                fresh != null -> return endRideAsync(id, RideRecord.End.Arrived.takeUnless { fresh.isCancelled }, fresh)
                now > arrivalOf(route) + ARRIVAL_OVERDUE_MS -> return endRideAsync(id, end = null, finalRoute = null)
                else -> delay(ARRIVAL_RECHECK_MS)
            }
        }
    }

    /** RN `refetchRideRoute`: the ride's trains in a fresh search, with the rider's transfer selection. */
    suspend fun refetch(route: RouteItem): RouteItem? {
        val routes = routeApi.getRoutes(
            route.trains.first().originStationId.toString(),
            route.trains.last().destinationStationId.toString(),
            route.departureTime,
            route.viaStationId,
        )
        return getSelectedRide(routes, route.trainNumbers)?.copy(viaStationId = route.viaStationId)
    }

    private companion object {
        const val TAG = "Ride"
        const val ARRIVAL_RECHECK_MS = 60_000L
        // Without fresh data the ride still ends this long after arrival, like the server's overdue backstop
        const val ARRIVAL_OVERDUE_MS = 30 * MINUTE_MS
    }
}

/** The live ride's channel, turned off on its own in the system settings */
fun isLiveRideChannelBlocked(context: Context): Boolean =
    NotificationManagerCompat.from(context).getNotificationChannelCompat(LiveRideNotifier.CHANNEL_ID)?.importance == NotificationManagerCompat.IMPORTANCE_NONE
