package com.betterrail.data.push

import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import com.betterrail.data.api.SERVER_BASE_URL
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.DelayGuard
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.status.knownDayTypes
import com.betterrail.notifications.Channels
import dagger.hilt.android.qualifiers.ApplicationContext
import io.sentry.Sentry
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import javax.inject.Inject
import javax.inject.Singleton

// The server-side push subscriptions for lists the rider keeps in the settings: the station alerts and the Delay
// Notifications trains (RN utils/push-subscription-sync.ts, station-alerts.ts, delay-guards.ts).
//
// The server needs this device's push token, language and the full list, and a PUT replaces the subscription. So
// whenever the list changes, the app starts, the token rotates, the language changes or the notification permission
// changes, the full list is sent again. An emptied list is a DELETE, and so is a permission taken away (or the
// feature's channel muted): the server stops pushing to a device that can't show them, and is told again once it can.
// The token the server holds the subscription under is kept, so the DELETE names it even after the token changed.
//
// A sync that fails (offline, server down) is retried with a backoff while the app is in the foreground, as soon as
// the network comes back, and when the app next comes to the foreground. Its outcome is kept for the settings screen.

/** What PUT /api/v1/station-alerts takes per station: the lines (null: every line) and days (null: always). */
@Serializable
data class StationAlertChoice(val stationId: String, val lineIds: List<String>?, val dayTypes: List<String>?)

@Serializable
data class StationAlertSubscription(val token: String, val provider: String, val locale: String, val stations: List<StationAlertChoice>)

@Serializable
data class DelayGuardSubscription(val token: String, val provider: String, val locale: String, val guards: List<DelayGuard>)

@Serializable
private data class UnsubscribeBody(val token: String)

@Serializable
private data class SubscriptionAnswer(val success: Boolean = false)

/** A failed PUT or DELETE: [status] is null when the server couldn't be reached. */
class PushSubscriptionError(message: String, val status: Int?) : Exception(message) {
    val isOffline: Boolean get() = status == null

    /** A passing trouble of the server's (down, overloaded, rate-limited): retried quietly, not reported */
    val isServerTrouble: Boolean get() = status != null && (status >= 500 || status == 429)
}

/** Nulls are sent: the server's schema has `lineIds` nullable, not optional. */
private val subscriptionJson = Json {
    encodeDefaults = true
    explicitNulls = true
    ignoreUnknownKeys = true
}

/** A PUT / DELETE endpoint keeping a device's push subscription (RN push-subscription-api.ts). */
class PushSubscriptionApi(private val client: OkHttpClient, baseUrl: String, path: String, private val name: String) {
    private val url = baseUrl.trimEnd('/') + "/" + path

    /** PUTs the device's whole subscription; the server replaces what it held. */
    suspend fun subscribe(body: String) = send(Request.Builder().url(url).put(body.toRequestBody(JSON)).build(), "subscription")

    /** DELETEs the device's subscription. */
    suspend fun unsubscribe(token: String) =
        send(Request.Builder().url(url).delete(subscriptionJson.encodeToString(UnsubscribeBody.serializer(), UnsubscribeBody(token)).toRequestBody(JSON)).build(), "unsubscribe")

    private suspend fun send(request: Request, what: String) = withContext(Dispatchers.IO) {
        val (code, body) = try {
            client.newCall(request.newBuilder().header("Accept", "application/json").build()).execute().use { it.code to it.body.string() }
        } catch (e: IOException) {
            throw PushSubscriptionError("$name $what: network error", null)
        }
        val accepted = code in 200..299 && runCatching { subscriptionJson.decodeFromString(SubscriptionAnswer.serializer(), body).success }.getOrDefault(false)
        if (!accepted) throw PushSubscriptionError("$name $what was not accepted: HTTP $code", code)
    }

    private companion object {
        val JSON = "application/json".toMediaType()
    }
}

/**
 * - Ok: the server holds what the rider asked for (or nothing was asked for);
 * - NoPermission: not sent, as nothing could be shown (the screens say so already);
 * - Offline: the server couldn't be reached; it's retried;
 * - Failed: this device couldn't be registered (no push token, the server refused); it's retried.
 */
enum class PushSyncStatus { Ok, NoPermission, Offline, Failed }

/** Whether pushes on [channelId] can be shown: the app's notifications are on and the feature's channel isn't muted. */
object PushPermission {
    fun granted(context: Context, channelId: String?): Boolean {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
        if (channelId == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val channel = context.getSystemService(NotificationManager::class.java)?.getNotificationChannel(channelId) ?: return true
        return channel.importance != NotificationManager.IMPORTANCE_NONE
    }
}

/** One subscription kept in step with its list in the settings (RN `createSubscriptionSync`). */
class SubscriptionSync<T>(
    /** Names the subscription in error reports and the status map */
    val name: String,
    /** The channel its pushes are shown on */
    private val channelId: String,
    private val items: (AppSettings) -> List<T>,
    /** The push token the server holds this device's subscription under (null: none, "": unknown) */
    private val registeredToken: (AppSettings) -> String?,
    private val setRegisteredToken: suspend (String?) -> Unit,
    private val subscribe: suspend (token: String, locale: String, items: List<T>) -> Unit,
    private val unsubscribe: suspend (token: String) -> Unit,
    /** The settings as stored, from a read that throws rather than reading as empty */
    private val settings: suspend () -> AppSettings,
    private val permission: (channelId: String) -> Boolean,
    private val tokens: PushTokens,
    private val locale: () -> String,
    private val foreground: () -> Boolean,
    private val scope: CoroutineScope,
    private val onStatus: (PushSyncStatus) -> Unit,
) {
    private val requests = Channel<Unit>(Channel.CONFLATED)
    private var retryDelayMs = RETRY_FIRST_MS
    private var retryJob: Job? = null
    @Volatile var needsRetry = false
        private set
    /** What the last sync saw, so a change in the device settings or the language is noticed on return */
    @Volatile private var lastPermission: Boolean? = null
    @Volatile private var lastLocale: String? = null

    suspend fun wanted(): Boolean = settings().let { items(it).isNotEmpty() || registeredToken(it) != null }

    /** Asks for a sync; requests made while one runs are served by one more run after it. */
    fun sync() {
        requests.trySend(Unit)
    }

    /** Starts serving sync requests, for the life of the process. */
    fun start() {
        scope.launch {
            for (request in requests) {
                retryJob?.cancel()
                val ok = syncOnce()
                needsRetry = !ok
                if (ok) retryDelayMs = RETRY_FIRST_MS else scheduleRetry()
            }
        }
    }

    // No retries in the background: the return to the foreground retries
    private fun scheduleRetry() {
        val wait = retryDelayMs
        retryDelayMs = minOf(retryDelayMs * 2, RETRY_MAX_MS)
        retryJob = scope.launch {
            delay(wait)
            if (foreground()) sync()
        }
    }

    /** The app came to the foreground: a failed sync, or a permission or language changed meanwhile, syncs now. */
    suspend fun onForeground() {
        if (!wanted()) return
        if (needsRetry || permission(channelId) != lastPermission || (lastLocale != null && locale() != lastLocale)) sync()
    }

    private suspend fun syncOnce(): Boolean {
        try {
            val state = settings()
            val list = items(state)
            val held = registeredToken(state)
            if (list.isEmpty()) {
                if (held != null) dropFromServer(held)
                onStatus(PushSyncStatus.Ok)
                return true
            }
            val allowed = permission(channelId)
            lastPermission = allowed
            if (!allowed) {
                // Nothing could be shown: the server stops pushing until the permission is back
                if (held != null) dropFromServer(held)
                onStatus(PushSyncStatus.NoPermission)
                return true
            }
            val token = tokens.token()
            if (token == null) {
                // No token (no Play services, no Firebase in this build): retried, and reported when push should work
                if (tokens.isAvailable) report(IllegalStateException("No push token"), "push_token")
                onStatus(PushSyncStatus.Failed)
                return false
            }
            val language = locale()
            subscribe(token, language, list)
            lastLocale = language
            // A subscription left under an older token would go on being pushed to until FCM rejects it
            if (!held.isNullOrEmpty() && held != token) runCatching { unsubscribe(held) }
            setRegisteredToken(token)
            onStatus(PushSyncStatus.Ok)
            return true
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            val error = e as? PushSubscriptionError
            // Refused by the server (a bad request, say) or anything unexpected is worth a report
            if (error == null || (!error.isOffline && !error.isServerTrouble)) report(e, "sync")
            onStatus(if (error?.isOffline == true) PushSyncStatus.Offline else PushSyncStatus.Failed)
            return false
        }
    }

    /** DELETEs the subscription the server holds, under the token it was made with. */
    private suspend fun dropFromServer(held: String) {
        unsubscribe(held.ifEmpty { tokens.token() ?: throw PushSubscriptionError("No push token to unsubscribe", 0) })
        setRegisteredToken(null)
    }

    /** "Delete all data": the server forgets the subscription before the settings holding its token are cleared. */
    suspend fun unsubscribeNow() {
        val held = registeredToken(settings()) ?: return
        dropFromServer(held)
    }

    private fun report(error: Throwable, step: String) {
        Log.w(TAG, "$name: $step failed: ${error.message}")
        if (!Sentry.isEnabled()) return
        Sentry.captureException(error) { scope ->
            scope.setTag("feature", name)
            scope.setTag("step", step)
        }
    }

    private companion object {
        const val TAG = "PushSubscriptions"
        const val RETRY_FIRST_MS = 30_000L
        const val RETRY_MAX_MS = 15 * 60_000L
    }
}

/** The station alerts' and Delay Notifications' subscriptions, kept in step for the life of the app. */
@Singleton
class PushSubscriptions @Inject constructor(
    @ApplicationContext private val context: Context,
    client: OkHttpClient,
    private val stores: AppStores,
    private val tokens: PushTokens,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val statuses = MutableStateFlow<Map<String, PushSyncStatus>>(emptyMap())

    /** Each subscription's last outcome, by name, for the notifications settings */
    val status: StateFlow<Map<String, PushSyncStatus>> = statuses.asStateFlow()

    private val stationAlertsApi = PushSubscriptionApi(client, SERVER_BASE_URL, "station-alerts", "Station alerts")
    private val delayGuardsApi = PushSubscriptionApi(client, SERVER_BASE_URL, "delay-guards", "Delay Notifications")

    private fun <T> subscription(
        name: String,
        channelId: String,
        items: (AppSettings) -> List<T>,
        registeredToken: (AppSettings) -> String?,
        setRegisteredToken: (AppSettings, String?) -> AppSettings,
        subscribe: suspend (String, String, List<T>) -> Unit,
        unsubscribe: suspend (String) -> Unit,
    ) = SubscriptionSync(
        name = name,
        channelId = channelId,
        items = items,
        registeredToken = registeredToken,
        setRegisteredToken = { token -> stores.settings.updateData { setRegisteredToken(it, token) } },
        subscribe = subscribe,
        unsubscribe = unsubscribe,
        settings = { stores.settings.data.first() },
        permission = { PushPermission.granted(context, it) },
        tokens = tokens,
        locale = { AppLanguages.current(context).code },
        foreground = { ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) },
        scope = scope,
        onStatus = { status -> statuses.update { it + (name to status) } },
    )

    val stationAlerts: SubscriptionSync<StationAlert> = subscription(
        name = "station_alerts",
        channelId = Channels.STATION_ALERTS,
        items = { it.stationAlerts },
        registeredToken = { it.stationAlertsToken },
        setRegisteredToken = { settings, token -> settings.copy(stationAlertsToken = token) },
        subscribe = { token, locale, alerts ->
            val stations = alerts.map { StationAlertChoice(it.stationId, it.lineIds, knownDayTypes(it.dayTypes)?.map { day -> day.key }?.ifEmpty { null }) }
            stationAlertsApi.subscribe(subscriptionJson.encodeToString(StationAlertSubscription.serializer(), StationAlertSubscription(token, PROVIDER, locale, stations)))
        },
        unsubscribe = stationAlertsApi::unsubscribe,
    )

    val delayGuards: SubscriptionSync<DelayGuard> = subscription(
        name = "delay_guards",
        channelId = Channels.DELAY_GUARD,
        items = { it.delayGuards },
        registeredToken = { it.delayGuardsToken },
        setRegisteredToken = { settings, token -> settings.copy(delayGuardsToken = token) },
        subscribe = { token, locale, guards ->
            delayGuardsApi.subscribe(subscriptionJson.encodeToString(DelayGuardSubscription.serializer(), DelayGuardSubscription(token, PROVIDER, locale, guards)))
        },
        unsubscribe = delayGuardsApi::unsubscribe,
    )

    private val all get() = listOf(stationAlerts, delayGuards)

    /** Starts keeping the server in step. Call once, after the startup gate (the settings are the rider's by then). */
    @OptIn(FlowPreview::class)
    fun start() {
        val settings: Flow<AppSettings> = stores.settings.data.catch { }
        for (sync in all) {
            sync.start()
            scope.launch { if (runCatching { sync.wanted() }.getOrDefault(false)) sync.sync() }
        }
        // Every change to a list, a second after the last one (a run of taps sends one PUT)
        scope.launch { settings.map { it.stationAlerts }.distinctUntilChanged().drop(1).debounce(1_000).collect { stationAlerts.sync() } }
        scope.launch { settings.map { it.delayGuards }.distinctUntilChanged().drop(1).debounce(1_000).collect { delayGuards.sync() } }
    }

    /** Syncs every subscription now (after the permission was granted in the app, say). */
    fun syncAll() = all.forEach { it.sync() }

    /** The app's screen came back: the permission may have changed in the device settings meanwhile. */
    fun onForeground() {
        scope.launch { all.forEach { runCatching { it.onForeground() } } }
    }

    /** Back online: a sync that failed for want of a network goes through now. */
    fun onNetworkAvailable() = all.filter { it.needsRetry }.forEach { it.sync() }

    /** A new push token, or a new app language: the server gets them with the lists. */
    fun onDeviceChanged() {
        scope.launch { all.forEach { if (runCatching { it.wanted() }.getOrDefault(false)) it.sync() } }
    }

    /** "Delete all data": best effort, so the server stops pushing before the tokens are forgotten. */
    suspend fun unsubscribeAll() {
        withTimeoutOrNull(UNSUBSCRIBE_TIMEOUT_MS) { all.forEach { runCatching { it.unsubscribeNow() } } }
    }

    private companion object {
        const val PROVIDER = "android"
        const val UNSUBSCRIBE_TIMEOUT_MS = 8_000L
    }
}