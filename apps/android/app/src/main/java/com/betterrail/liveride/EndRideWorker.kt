package com.betterrail.liveride

import android.content.Context
import android.util.Log
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.Operation
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit

/** Ends a ride on the server after it was stopped from the notification, retrying until there's a network. */
class EndRideWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val rideId = inputData.getString(KEY_RIDE_ID) ?: return Result.failure()
        val baseUrl = inputData.getString(KEY_BASE_URL) ?: return Result.failure()

        val status = try {
            deleteRide(baseUrl, rideId)
        } catch (e: IOException) {
            null
        }
        // Status only: the ride id stays out of the log
        Log.i(TAG, "DELETE /ride ${status ?: "network error"} (attempt ${runAttemptCount + 1})")

        val shouldRetry = status == null || status == 429 || status >= 500
        return when {
            !shouldRetry -> Result.success()
            runAttemptCount + 1 < MAX_ATTEMPTS -> Result.retry()
            else -> {
                // Still owed: written down again for the next start
                journal(applicationContext, baseUrl, rideId)
                Result.failure()
            }
        }
    }

    private fun deleteRide(baseUrl: String, rideId: String): Int {
        val conn = (URL("$baseUrl/ride").openConnection() as HttpURLConnection).apply {
            requestMethod = "DELETE"
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            connectTimeout = 15_000
            readTimeout = 15_000
        }
        try {
            conn.outputStream.use { os ->
                os.write(JSONObject().put("rideId", rideId).toString().toByteArray(Charsets.UTF_8))
            }
            return conn.responseCode
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        private const val TAG = "EndRide"
        private const val KEY_RIDE_ID = "rideId"
        private const val KEY_BASE_URL = "baseUrl"
        private const val MAX_ATTEMPTS = 5

        private const val PENDING_PREFS = "end_ride_pending"

        /**
         * Ends the ride on the server, retrying until there's a network. The intent is written down before the work is
         * enqueued and cleared only once WorkManager confirmed it has it, so a failed enqueue or a process killed in
         * between enqueues it on the next start.
         */
        fun enqueue(context: Context, baseUrl: String, rideId: String): Operation {
            journal(context, baseUrl, rideId)
            return enqueueJournaled(context, baseUrl, rideId)
        }

        /** Writes the end down, for a caller that must have it on disk before it clears the ride */
        fun journal(context: Context, baseUrl: String, rideId: String): Boolean =
            context.getSharedPreferences(PENDING_PREFS, Context.MODE_PRIVATE).edit().putString(rideId, baseUrl).commit()

        fun enqueueJournaled(context: Context, baseUrl: String, rideId: String): Operation {
            val pending = context.getSharedPreferences(PENDING_PREFS, Context.MODE_PRIVATE)
            val request = OneTimeWorkRequestBuilder<EndRideWorker>()
                .setInputData(workDataOf(KEY_RIDE_ID to rideId, KEY_BASE_URL to baseUrl))
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build()
            val operation = WorkManager.getInstance(context).enqueueUniqueWork("end-ride-$rideId", ExistingWorkPolicy.KEEP, request)
            operation.result.addListener({
                // A failed enqueue keeps the journal entry for the next start
                if (runCatching { operation.result.get() }.isSuccess) pending.edit().remove(rideId).commit()
            }, Runnable::run)
            return operation
        }

        /** Enqueues the ends a killed process wrote down but never handed to WorkManager. */
        /** Returns the rides it found, which are over: a Stop wrote them down */
        fun recoverPending(context: Context): Set<String> {
            val pending = context.getSharedPreferences(PENDING_PREFS, Context.MODE_PRIVATE).all
            pending.forEach { (rideId, baseUrl) -> (baseUrl as? String)?.let { enqueue(context, it, rideId) } }
            return pending.keys
        }
    }
}
