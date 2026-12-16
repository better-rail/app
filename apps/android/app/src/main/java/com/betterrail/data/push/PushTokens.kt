package com.betterrail.data.push

import android.content.Context
import android.util.Log
import com.betterrail.data.ride.RidePrefs
import com.betterrail.data.telemetry.Analytics
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.coroutines.resume

/** The device's FCM token. Firebase is optional at build time: without its config there's no token and no push. */
interface PushTokens {
    val isAvailable: Boolean
    /** The current token, or null when push isn't available or the token couldn't be read */
    suspend fun token(): String?
    /** New tokens, as Firebase rotates them */
    val refreshed: SharedFlow<String>
    fun onNewToken(token: String)
}

@Singleton
class FirebasePushTokens @Inject constructor(@ApplicationContext private val context: Context) : PushTokens {
    private val refreshes = MutableSharedFlow<String>(extraBufferCapacity = 4)
    override val refreshed: SharedFlow<String> = refreshes.asSharedFlow()

    override val isAvailable: Boolean get() = FirebaseApp.getApps(context).isNotEmpty()

    override suspend fun token(): String? {
        if (!isAvailable) return null
        val first = runCatching { read() }
        first.getOrNull()?.let { return it }
        logFailure(first.exceptionOrNull())
        // FIS_AUTH_ERROR can be transient, so it's tried once more (RN push-token-auth-retry.ts)
        if (first.exceptionOrNull()?.message?.contains("FIS_AUTH_ERROR") != true) return null
        val second = runCatching { read() }
        Analytics.track("push_token_auth_retry", mapOf("outcome" to if (second.isSuccess) "success" else "failed"))
        second.exceptionOrNull()?.let(::logFailure)
        return second.getOrNull()
    }

    private fun logFailure(error: Throwable?) = Log.w(TAG, "Couldn't get the push token (${error?.javaClass?.simpleName})")

    private suspend fun read(): String = suspendCancellableCoroutine { continuation ->
        FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
            if (task.isSuccessful) continuation.resume(task.result) else continuation.resumeWith(Result.failure(task.exception ?: IllegalStateException("No token")))
        }
    }

    // Written down first: a token that starts a killed process arrives before anything listens
    override fun onNewToken(token: String) {
        RidePrefs(context).pendingToken = token
        refreshes.tryEmit(token)
    }

    private companion object {
        const val TAG = "Push"
    }
}
