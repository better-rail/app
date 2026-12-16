package com.betterrail.data.push

import com.betterrail.BetterRailApplication
import com.betterrail.data.device.DeviceSync
import android.content.Context
import android.util.Log
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import javax.inject.Inject

/** Receives the server's data messages. Each is handled in well under FCM's window; starting a ride goes to WorkManager. */
@AndroidEntryPoint
class BetterRailMessagingService : FirebaseMessagingService() {
    @Inject lateinit var handler: PushHandler
    @Inject lateinit var tokens: PushTokens
    @Inject lateinit var deviceSync: DeviceSync
    @Inject lateinit var rides: com.betterrail.data.ride.RideRepository
    @Inject lateinit var alarms: com.betterrail.data.ride.ArrivalAlarms

    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data.toMutableMap()
        message.messageId?.let { data["messageId"] = it }
        val sentAt = message.sentTime.takeIf { it > 0 } ?: System.currentTimeMillis()
        // On disk before waiting for the startup: a slow import or reset can outlast this window, and an alarm move or
        // a start must not be lost with it (the startup replays what's left, through the usual ride and time checks)
        val inbox = PushInbox(this)
        val key = inbox.keep(data, sentAt)
        // Nothing escapes this callback: a failure stays in the inbox for the startup's replay
        runCatching {
            runBlocking {
                withTimeoutOrNull(HANDLE_TIMEOUT_MS) {
                    // A push can wake the process before the legacy import and the ride state are loaded
                    (application as BetterRailApplication).awaitReady()
                    if (key == null) handler.handle(data, sentAt) else inbox.consume(key) { handler.handle(data, sentAt) }
                }
            }
        }.onFailure { Log.w("Push", "Couldn't handle a push: ${it.javaClass.simpleName}") }
    }

    override fun onNewToken(token: String) {
        tokens.onNewToken(token)
        // The recurring rides' server copy gets the new token before this call returns: a process that a rotation
        // started may be gone before anything else would sync it
        runBlocking {
            withTimeoutOrNull(HANDLE_TIMEOUT_MS) {
                (application as BetterRailApplication).awaitReady()
                // The active ride and its alarm get it too, before the process can go
                coroutineScope {
                    launch { runCatching { rides.reconcileToken() } }
                    launch { runCatching { alarms.syncWithServer() } }
                    deviceSync.sync().join()
                }
            }
        }
    }

    private companion object {
        const val HANDLE_TIMEOUT_MS = 18_000L
    }
}

/**
 * The time-sensitive pushes (alarm moves, auto-starts, reminders) not handled yet, in plain SharedPreferences: kept before
 * the service waits for the startup, removed once a handler finished with them. One consumer at a time per entry (the
 * service, or the startup's replay); a failing entry is tried [MAX_TRIES] times, then dropped. Live ride updates aren't
 * kept: the next one comes within a minute.
 */
class PushInbox(context: Context) {
    private val prefs = context.getSharedPreferences("push_inbox", Context.MODE_PRIVATE)

    /** The entry's key, or null for a push that isn't kept */
    fun keep(data: Map<String, String>, sentAt: Long): String? {
        if (data["type"] !in KEPT_TYPES) return null
        val key = data["messageId"] ?: "${data["type"]}-$sentAt-${data.hashCode()}"
        val json = org.json.JSONObject().put("sentAt", sentAt).put("tries", 0).put("data", org.json.JSONObject(data.toMap()))
        synchronized(LOCK) {
            val editor = prefs.edit().putString(key, json.toString())
            // Bounded: the oldest go first
            entries().sortedBy { it.sentAt }.dropLast(MAX_ENTRIES - 1).forEach { editor.remove(it.key) }
            editor.commit()
        }
        return key
    }

    /**
     * Runs [handle] for the entry unless another consumer has it, and removes it only once [handle] finished; a failure
     * counts a try (the entry is dropped after [MAX_TRIES]).
     */
    suspend fun consume(key: String, handle: suspend () -> Unit) {
        synchronized(LOCK) { if (!inFlight.add(key)) return }
        try {
            handle()
            prefs.edit().remove(key).commit()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            countFailure(key)
            throw e
        } finally {
            synchronized(LOCK) { inFlight.remove(key) }
        }
    }

    /** The startup's replay of what's left, oldest first */
    suspend fun replay(handle: suspend (Map<String, String>, Long) -> Unit) {
        for (entry in entries().sortedBy { it.sentAt }) {
            runCatching { consume(entry.key) { handle(entry.data, entry.sentAt) } }
                .onFailure { Log.w("Push", "Couldn't replay a push: ${it.javaClass.simpleName}") }
        }
    }

    private class Entry(val key: String, val data: Map<String, String>, val sentAt: Long)

    private fun entries(now: Long = System.currentTimeMillis()): List<Entry> = prefs.all.mapNotNull { (key, value) ->
        val json = runCatching { org.json.JSONObject(value as String) }.getOrNull() ?: return@mapNotNull null.also { prefs.edit().remove(key).commit() }
        val sentAt = json.optLong("sentAt")
        if (now - sentAt > MAX_AGE_MS) return@mapNotNull null.also { prefs.edit().remove(key).commit() }
        val obj = json.getJSONObject("data")
        Entry(key, obj.keys().asSequence().associateWith { obj.getString(it) }, sentAt)
    }

    private fun countFailure(key: String): Unit = synchronized(LOCK) {
        val json = prefs.getString(key, null)?.let { runCatching { org.json.JSONObject(it) }.getOrNull() } ?: return
        val tries = json.optInt("tries") + 1
        if (tries >= MAX_TRIES) {
            Log.w("Push", "Dropped a push after $tries failed tries")
            prefs.edit().remove(key).commit()
        } else {
            prefs.edit().putString(key, json.put("tries", tries).toString()).commit()
        }
    }

    private companion object {
        val KEPT_TYPES = setOf("arrival-alarm", "auto-start-ride", "recurring-ride")
        const val MAX_AGE_MS = 6 * 60 * 60 * 1000L
        const val MAX_TRIES = 3
        const val MAX_ENTRIES = 50
        val LOCK = Any()
        // Process-wide: the service and the startup are both in this process
        val inFlight = mutableSetOf<String>()
    }
}
