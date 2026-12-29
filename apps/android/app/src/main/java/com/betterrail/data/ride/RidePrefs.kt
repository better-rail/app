package com.betterrail.data.ride

import android.content.Context
import com.betterrail.data.api.SERVER_BASE_URL
import com.betterrail.data.routes.RouteItem
import com.betterrail.liveride.LiveRideContent
import com.betterrail.liveride.LiveRideNotifier

/**
 * The active ride's single source of truth: the default SharedPreferences (`<package>_preferences`) the RN app's
 * background storage used. The notification's receivers clear `rideId` / `rideRoute` and set `nativelyStoppedRideId`
 * here without the app, and a ride the RN app started is found here after the upgrade.
 */
class RidePrefs(context: Context) : RideRouteStore {
    private val prefs = context.getSharedPreferences("${context.packageName}_preferences", Context.MODE_PRIVATE)

    val rideId: String? get() = prefs.getString(KEY_RIDE_ID, null)

    override fun hasRide() = rideId != null

    override fun route(): RouteItem? = StoredRoute.decode(prefs.getString(KEY_ROUTE, null))

    override fun saveRoute(route: RouteItem) {
        prefs.edit().putString(KEY_ROUTE, StoredRoute.encode(route)).putLong(KEY_ROUTE_UPDATED_AT, System.currentTimeMillis()).commit()
    }

    /**
     * The new ride, in one commit: its id, its route, the server the notification's Stop ends it on, and when it
     * started, so a process death can't leave an id without its route.
     */
    fun saveRide(rideId: String, route: RouteItem, startedAt: Long) {
        prefs.edit()
            .putString(KEY_RIDE_ID, rideId)
            .putString(KEY_ROUTE, StoredRoute.encode(route))
            .putString(KEY_API_BASE_URL, API_BASE_URL)
            .putLong(KEY_STARTED_AT, startedAt)
            .putLong(KEY_ROUTE_UPDATED_AT, startedAt)
            .remove(KEY_LAST_UPDATE_AT)
            .remove(KEY_ARRIVAL_DELAY)
            .commit()
    }

    override fun clear() {
        prefs.edit().remove(KEY_ROUTE).remove(KEY_RIDE_ID).remove(KEY_STARTED_AT).remove(KEY_LAST_UPDATE_AT)
            .remove(KEY_ROUTE_UPDATED_AT).remove(KEY_ARRIVAL_DELAY).commit()
    }

    override fun startedAt(): Long? = prefs.getLong(KEY_STARTED_AT, 0).takeIf { it > 0 }

    override fun lastUpdateAt(): Long? = prefs.getLong(KEY_LAST_UPDATE_AT, 0).takeIf { it > 0 }

    override fun acceptUpdate(sentAt: Long, arrivalDelay: Int?) {
        prefs.edit().putLong(KEY_LAST_UPDATE_AT, sentAt).apply { if (arrivalDelay != null) putInt(KEY_ARRIVAL_DELAY, arrivalDelay) }.commit()
    }

    /** When the stored route's live data was read, for the ride history */
    val routeUpdatedAt: Long? get() = prefs.getLong(KEY_ROUTE_UPDATED_AT, 0).takeIf { it > 0 }

    /** The delay (minutes) the server reported the ride's arrival with; null until it arrives */
    val arrivalDelay: Int? get() = if (prefs.contains(KEY_ARRIVAL_DELAY)) prefs.getInt(KEY_ARRIVAL_DELAY, 0) else null

    /** A rotated push token the ride's server record doesn't have yet */
    var pendingToken: String?
        get() = prefs.getString(KEY_PENDING_TOKEN, null)
        set(value) {
            prefs.edit().apply { if (value == null) remove(KEY_PENDING_TOKEN) else putString(KEY_PENDING_TOKEN, value) }.commit()
        }

    /** True once for a ride the notification's Stop already ended on the server. */
    fun consumeNativeStop(rideId: String): Boolean {
        if (prefs.getString(KEY_NATIVELY_STOPPED, null) != rideId) return false
        prefs.edit().remove(KEY_NATIVELY_STOPPED).commit()
        return true
    }

    companion object {
        val API_BASE_URL = SERVER_BASE_URL.trimEnd('/')
        private const val KEY_ROUTE = "rideRoute"
        private const val KEY_RIDE_ID = "rideId"
        private const val KEY_API_BASE_URL = "apiBaseUrl"
        private const val KEY_NATIVELY_STOPPED = "nativelyStoppedRideId"
        private const val KEY_STARTED_AT = "rideStartedAt"
        private const val KEY_LAST_UPDATE_AT = "rideLastUpdateAt"
        private const val KEY_ROUTE_UPDATED_AT = "rideRouteUpdatedAt"
        private const val KEY_ARRIVAL_DELAY = "rideArrivalDelay"
        private const val KEY_PENDING_TOKEN = "pendingRideToken"
    }
}

/** Shows the controller's updates with the notifier the RN app used. */
class NotifierBridge(private val context: Context) : LiveRideBridge {
    override fun update(update: LiveRideUpdate) {
        val content = LiveRideContent(
            title = update.title,
            body = update.body,
            currentStop = update.currentStop,
            totalStops = update.totalStops,
            progress = update.progress,
            maxProgress = update.maxProgress,
            transferPoints = update.transferPoints,
            shortCriticalText = update.shortCriticalText,
            stopActionText = update.stopActionText,
            alertOnce = update.alertOnce,
            highlights = update.highlights,
            delayed = update.delayed,
            tracker = update.tracker.wire,
            trackerLabel = update.trackerLabel,
        )
        if (update.isArrived) {
            LiveRideNotifier.showArrived(context, content.title, content.body)
            return
        }
        LiveRideNotifier.showProgress(context, content)
        val stale = update.stale
        if (stale != null) {
            LiveRideNotifier.scheduleStale(
                context,
                LiveRideContent(
                    title = stale.title,
                    body = stale.body,
                    currentStop = update.currentStop,
                    totalStops = update.totalStops,
                    progress = stale.progress,
                    maxProgress = stale.maxProgress,
                    transferPoints = stale.transferPoints,
                    shortCriticalText = stale.shortCriticalText,
                    stopActionText = stale.stopActionText,
                    highlights = stale.highlights,
                    delayed = stale.delayed,
                    tracker = stale.tracker.wire,
                ),
                delayMs = update.staleAfterMs,
                staleUntil = stale.untilMs,
            )
        } else {
            LiveRideNotifier.cancelStale(context)
        }
    }

    override fun cancel() = LiveRideNotifier.cancel(context)
}
