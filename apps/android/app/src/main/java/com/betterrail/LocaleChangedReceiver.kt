package com.betterrail

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Android 13+ tells the app when its language changes in the system's per-app language settings (the app may not be
 * open): widgets, channels and the live ride follow without waiting for the app to come back.
 */
class LocaleChangedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_APPLICATION_LOCALE_CHANGED && intent.action != Intent.ACTION_LOCALE_CHANGED) return
        val app = context.applicationContext as BetterRailApplication
        val pending = goAsync()
        scope.launch {
            try {
                // Bounded: a broadcast's process mustn't outlive its window waiting for the startup
                kotlinx.coroutines.withTimeoutOrNull(9_000) {
                    app.awaitReady()
                    // The broadcast is the change itself: on a cold start there's no earlier language to compare with
                    app.onDisplayMaybeChanged(force = true)
                }
            } finally {
                pending.finish()
            }
        }
    }

    private companion object {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    }
}
