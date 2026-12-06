package com.betterrail.data.push

import com.betterrail.BetterRailApplication
import com.betterrail.data.device.DeviceSync
import android.content.Context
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
        runBlocking {
            withTimeoutOrNull(HANDLE_TIMEOUT_MS) {
                // A push can wake the process before the legacy import and the ride state are loaded
                (application as BetterRailApplication).awaitReady()
                handler.handle(data, sentAt)
                key?.let(inbox::remove)
            }
        }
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
 * the service waits for the startup, removed once handled, replayed by the startup when the window ran out. Live ride
 * updates aren't kept: the next one comes within a minute.
 */
class PushInbox(context: Context) {
    private val prefs = context.getSharedPreferences("push_inbox", Context.MODE_PRIVATE)

    /** The entry's key, or null for a push that isn't kept */
    fun keep(data: Map<String, String>, sentAt: Long): String? {
        if (data["type"] !in KEPT_TYPES) return null
        val key = data["messageId"] ?: "${data["type"]}-$sentAt-${data.hashCode()}"
        val json = org.json.JSONObject().put("sentAt", sentAt).put("data", org.json.JSONObject(data.toMap()))
        prefs.edit().putString(key, json.toString()).commit()
        return key
    }

    fun remove(key: String) {
        prefs.edit().remove(key).commit()
    }

    /** What's left, oldest first; entries past [MAX_AGE_MS] are dropped as useless by now */
    fun pending(now: Long = System.currentTimeMillis()): List<Triple<String, Map<String, String>, Long>> = prefs.all.mapNotNull { (key, value) ->
        val json = runCatching { org.json.JSONObject(value as String) }.getOrNull() ?: return@mapNotNull null.also { remove(key) }
        val sentAt = json.optLong("sentAt")
        if (now - sentAt > MAX_AGE_MS) return@mapNotNull null.also { remove(key) }
        val obj = json.getJSONObject("data")
        Triple(key, obj.keys().asSequence().associateWith { obj.getString(it) }, sentAt)
    }.sortedBy { it.third }

    private companion object {
        val KEPT_TYPES = setOf("arrival-alarm", "auto-start-ride", "recurring-ride")
        const val MAX_AGE_MS = 6 * 60 * 60 * 1000L
    }
}
