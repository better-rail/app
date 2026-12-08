package com.betterrail.debug

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.betterrail.BetterRailApplication
import com.betterrail.data.push.PushHandler
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import javax.inject.Inject

/**
 * Debug builds only: feeds a push payload into the handler the messaging service uses, since debug packages have no
 * Firebase config. `adb shell am broadcast -a com.betterrail.debug.PUSH -n <pkg>/com.betterrail.debug.DebugPushReceiver
 * --es json '{"type":"live-ride",...}'`. Values are sent as FCM sends them: strings, with objects as JSON text.
 */
@AndroidEntryPoint
class DebugPushReceiver : BroadcastReceiver() {
    @Inject lateinit var handler: PushHandler

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_PUSH) return
        val json = intent.getStringExtra("json") ?: return
        val data = runCatching { Json.parseToJsonElement(json) as JsonObject }.getOrNull()?.mapValues { (_, value) ->
            (value as? JsonPrimitive)?.content ?: value.toString()
        }
        if (data == null) {
            Log.w(TAG, "Not a JSON object")
            return
        }
        val pending = goAsync()
        CoroutineScope(Dispatchers.Default).launch {
            try {
                (context.applicationContext as BetterRailApplication).awaitReady()
                // `sentTime` (ms) stands in for FCM's send time, to replay messages out of order
                handler.handle(data - "sentTime", data["sentTime"]?.toLongOrNull() ?: System.currentTimeMillis())
                Log.i(TAG, "Handled ${data["type"]}")
            } finally {
                pending.finish()
            }
        }
    }

    private companion object {
        const val TAG = "DebugPush"
        const val ACTION_PUSH = "com.betterrail.debug.PUSH"
    }
}
