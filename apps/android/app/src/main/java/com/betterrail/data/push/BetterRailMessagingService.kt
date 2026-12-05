package com.betterrail.data.push

import com.betterrail.BetterRailApplication
import com.betterrail.data.device.DeviceSync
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

    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data.toMutableMap()
        message.messageId?.let { data["messageId"] = it }
        runBlocking {
            withTimeoutOrNull(HANDLE_TIMEOUT_MS) {
                // A push can wake the process before the legacy import and the ride state are loaded
                (application as BetterRailApplication).awaitReady()
                handler.handle(data, message.sentTime.takeIf { it > 0 } ?: System.currentTimeMillis())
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
                deviceSync.sync().join()
            }
        }
    }

    private companion object {
        const val HANDLE_TIMEOUT_MS = 18_000L
    }
}
