package com.betterrail.liveride

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.data.ride.LiveRideLock
import com.betterrail.data.ride.RideEvents
import com.betterrail.data.ride.RidePrefs
import com.betterrail.data.ride.StoppedRides
import com.betterrail.data.ride.StoppedRides.Companion.keepStoppedRide

class LiveRideActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_STOP) return

        val prefs = context.getSharedPreferences(context.packageName + "_preferences", Context.MODE_PRIVATE)
        // Under the lock a push posts under, so one being handled now can't bring the notification back
        val (rideId, baseUrl) = synchronized(LiveRideLock) {
            val rideId = prefs.getString("rideId", null)
            val baseUrl = prefs.getString("apiBaseUrl", null)?.trim()?.takeUnless { it.isEmpty() } ?: DEFAULT_API_BASE_URL
            // A debug build's local ride never reached the server. The end is written down before the ride is cleared,
            // so a process death in between still ends it on the next start; a failed write leaves the ride running
            if (!rideId.isNullOrBlank() && !RideEvents.isLocalRide(rideId) && !EndRideWorker.journal(context, baseUrl, rideId)) return
            LiveRideNotifier.cancel(context)
            ArrivalAlarmScheduler.cancel(context)
            val route = prefs.getString("rideRoute", null)
            prefs.edit()
                // For the ride history
                .apply { if (rideId != null && route != null) keepStoppedRide(rideId, StoppedRides.Stop(route, RidePrefs(context).routeUpdatedAt, System.currentTimeMillis())) }
                .remove("rideRoute")
                .remove("rideId")
                .putString("nativelyStoppedRideId", rideId)
                .commit()
            rideId to baseUrl
        }

        RideEvents.notifyStopRequested()

        if (!rideId.isNullOrBlank() && !RideEvents.isLocalRide(rideId)) {
            // The broadcast stays alive until WorkManager has the work, as a notification tap may have started the process
            val pending = goAsync()
            EndRideWorker.enqueueJournaled(context, baseUrl, rideId).result.addListener({ pending.finish() }, Runnable::run)
        }
    }

    companion object {
        const val ACTION_STOP = "com.betterrail.liveride.ACTION_STOP"
        private const val DEFAULT_API_BASE_URL = "https://api.better-rail.co.il/api/v1"
    }
}
