package com.betterrail.data.push

import com.betterrail.data.telemetry.Analytics
import android.content.Context
import android.os.Build
import android.util.Log
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.betterrail.BetterRailApplication
import com.betterrail.data.prefs.ResetMarkers
import com.betterrail.data.recurring.RecurringRidesRepository
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.ride.epochToIsrael
import com.betterrail.data.routes.RouteApi
import com.betterrail.data.routes.isRouteInThePast
import com.betterrail.data.time.IsraelTime
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.components.SingletonComponent
import java.io.IOException

/**
 * Starts the ride a recurring ride's `auto-start-ride` push asked for (RN `startAutoStartedRide`). It runs as unique,
 * network-bound work rather than inside the push's short window, and checks the train is still worth riding when it runs.
 */
class AutoStartWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    @EntryPoint
    @InstallIn(SingletonComponent::class)
    interface Dependencies {
        fun rides(): RideRepository
        fun routeApi(): RouteApi
        fun recurring(): RecurringRidesRepository
    }

    override suspend fun doWork(): Result {
        val data = inputData.keyValueMap.mapValues { it.value.toString() }
        val departure = data["departureAt"]?.toDoubleOrNull()?.toLong()?.let(::epochToIsrael) ?: return Result.failure()
        val trainNumbers = data["trainNumbers"].orEmpty().split(",").mapNotNull { it.trim().toIntOrNull() }
        val origin = data["originId"] ?: return Result.failure()
        val destination = data["destinationId"] ?: return Result.failure()
        val via = data["viaStationId"]?.takeIf { it.isNotEmpty() }

        (applicationContext as BetterRailApplication).awaitReady()
        val dependencies = EntryPointAccessors.fromApplication(applicationContext, Dependencies::class.java)
        val routes = try {
            dependencies.routeApi().getRoutes(origin, destination, departure, via)
        } catch (e: IOException) {
            return if (runAttemptCount < MAX_ATTEMPTS) Result.retry() else Result.failure()
        }
        val route = routes.find { it.trainNumbers == trainNumbers }?.copy(viaStationId = via) ?: return Result.success()
        // Work that waited out the ride (no network, a long backoff) has nothing left to start
        if (isRouteInThePast(route.arrivalTime, route.delay, IsraelTime.now())) return Result.success()
        // The rider may have removed, paused or edited the ride (or deleted all data) since the push. Read as saved: a
        // one-time ride whose train left a minute ago is this very ride, not an expired one
        val recurringId = data["recurringRideId"]
        if (ResetMarkers.isInProgress(applicationContext) || !dependencies.recurring().runsOn(recurringId, departure)) return Result.success()
        // One start per occurrence, also after this work finished: a redelivered push mustn't start a ride the rider stopped
        val occurrences = AutoStartOccurrences(applicationContext)
        if (!occurrences.claim("$recurringId-${data["departureAt"]}", until = route.arrivalTime)) return Result.success()
        val rideId = dependencies.rides().startInBackground(route)
        Log.i(TAG, if (rideId != null) "Auto-started the ride" else "A ride is already running, or the start failed")
        if (rideId != null) Analytics.track("recurring_ride_auto_started", mapOf("platform" to "android"))
        return Result.success()
    }

    companion object {
        private const val TAG = "AutoStart"
        private const val MAX_ATTEMPTS = 5
        const val WORK_TAG = "auto-start"

        fun enqueue(context: Context, data: Map<String, String>) {
            val request = OneTimeWorkRequestBuilder<AutoStartWorker>()
                .setInputData(Data.Builder().putAll(data.mapValues { it.value as Any }).build())
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .addTag(WORK_TAG)
                // Below Android 12 expedited work would need a foreground notification of its own
                .apply { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST) }
                .build()
            // FCM can deliver a push twice; one start per recurring ride and departure
            val name = "auto-start-${data["recurringRideId"]}-${data["departureAt"]}"
            WorkManager.getInstance(context).enqueueUniqueWork(name, ExistingWorkPolicy.KEEP, request)
        }
    }
}

/** The auto-start occurrences already handled, kept until a day past their train's arrival. */
class AutoStartOccurrences(context: Context) {
    private val prefs = context.getSharedPreferences("auto_start_occurrences", Context.MODE_PRIVATE)

    /** True for the first claim of an occurrence; later ones (a redelivered push) are refused. */
    @Synchronized
    fun claim(key: String, until: java.time.LocalDateTime): Boolean {
        val now = IsraelTime.now()
        val editor = prefs.edit()
        prefs.all.forEach { (k, v) -> if ((v as? String)?.let { runCatching { java.time.LocalDateTime.parse(it) }.getOrNull() }?.isBefore(now) != false) editor.remove(k) }
        val fresh = !prefs.contains(key) || prefs.getString(key, null)?.let { java.time.LocalDateTime.parse(it).isBefore(now) } == true
        if (fresh) editor.putString(key, until.plusDays(1).toString())
        editor.commit()
        return fresh
    }
}
