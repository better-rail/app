package com.betterrail.data.ride

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import androidx.datastore.core.DataStore
import com.betterrail.data.prefs.storeJson
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable

/**
 * Every live ride taken on this device. Nothing shows it yet: it's kept for the statistics screen, and it never leaves
 * the device (`RideHistoryStore.swift`).
 *
 * Recording never suspends, throws or fails for the caller, so the history can't hold up or cancel the live ride. The
 * store is written about twice per ride (its start and its end, see [RideRecord.isCoveredBy]) and first read when there's something to record.
 *
 * @param generation the "delete all data" generation a ride is recorded under; null while a reset runs, which drops it
 * @param mayWrite whether something recorded under a generation may still be written
 */
class RideHistory(
    private val store: DataStore<RideHistoryData>,
    private val scope: CoroutineScope,
    private val generation: () -> Int?,
    private val mayWrite: (Int) -> Boolean,
) {
    private class Pending(val taken: Int?, val rides: List<RideRecord>, val onSaved: () -> Unit)

    private val lock = Mutex()

    // What isn't on disk yet; a failed write is tried again with the next ride
    private val pending = mutableListOf<Pending>()

    /** For [record], taken before reading a ride that isn't read under the ride's lifecycle lock */
    fun authorize(): Int? = generation()

    /**
     * Adds the ride, or what these sightings of it know. [onSaved] runs once they're on disk, or a reset since [taken]
     * dropped them.
     */
    fun record(vararg rides: RideRecord, taken: Int? = generation(), onSaved: () -> Unit = {}) {
        val added = Pending(taken, rides.toList(), onSaved)
        scope.launch {
            lock.withLock {
                pending += added
                try {
                    // Checked inside the transaction: a reset that begins later clears the store after it
                    store.updateData { data -> pending.filter { it.taken != null && mayWrite(it.taken) }.flatMap { it.rides }.fold(data, RideHistoryData::record) }
                    val saved = pending.toList()
                    pending.clear()
                    saved.forEach { it.onSaved() }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // Only the error's type: the message may hold the ride
                    Log.w("RideHistory", "Couldn't save the ride history: ${e.javaClass.simpleName}")
                }
            }
        }
    }
}

/**
 * Rides the notification's Stop ended, kept from the moment the receiver clears the live ride until the history has them:
 * the app's process may not outlive the broadcast. In the live ride's own preferences, so keeping one is part of the
 * write that clears it.
 */
class StoppedRides(context: Context) {
    @Serializable
    data class Stop(val route: String, val routeUpdatedAt: Long? = null, val stoppedAt: Long)

    private val prefs = context.getSharedPreferences("${context.packageName}_preferences", Context.MODE_PRIVATE)

    fun recordIn(history: RideHistory) {
        val taken = history.authorize()
        for ((key, value) in prefs.all) {
            if (!key.startsWith(KEY_PREFIX)) continue
            val rideId = key.removePrefix(KEY_PREFIX)
            val stop = runCatching { storeJson.decodeFromString(Stop.serializer(), value as String) }.getOrNull()
            val route = StoredRoute.decode(stop?.route)
            if (stop == null || route == null) {
                remove(key)
                continue
            }
            val ride = RideRecord.of(rideId, route, stop.routeUpdatedAt, end = RideRecord.End.Stopped, stoppedAt = stop.stoppedAt)
            history.record(ride, taken = taken) { remove(key) }
        }
    }

    /** "Delete all data" */
    fun clear() {
        val edit = prefs.edit()
        prefs.all.keys.filter { it.startsWith(KEY_PREFIX) }.forEach { edit.remove(it) }
        check(edit.commit())
    }

    private fun remove(key: String) = prefs.edit().remove(key).apply()

    companion object {
        private const val KEY_PREFIX = "stoppedRide."

        /** Adds the ride to the write that clears it */
        fun SharedPreferences.Editor.keepStoppedRide(rideId: String, stop: Stop) =
            putString(KEY_PREFIX + rideId, storeJson.encodeToString(Stop.serializer(), stop))
    }
}
