package com.betterrail.data.telemetry

import android.content.Context
import android.util.Log
import com.betterrail.BuildConfig
import com.betterrail.data.prefs.AppFlags
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.UserData
import com.betterrail.data.ride.DebugProps
import com.betterrail.data.routes.RoutesNotFoundException
import com.posthog.PostHog
import com.posthog.PostHogFeatureFlagsLoaded
import com.posthog.android.PostHogAndroid
import com.posthog.android.PostHogAndroidConfig
import io.sentry.Breadcrumb
import io.sentry.Sentry
import io.sentry.SentryLevel
import io.sentry.android.core.SentryAndroid
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.io.IOException
import java.util.UUID

/** The rider's telemetry choice (RN: `user.disableTelemetry` when set, else the legacy `telemetry_disabled` key). */
object TelemetryConsent {
    fun disabled(user: UserData, flags: AppFlags): Boolean = user.disableTelemetry ?: (flags.telemetryDisabled == true)
}

/**
 * Crash reporting (Sentry) and analytics with feature flags (PostHog), as RN `app/_layout.tsx` and services/analytics
 * set them up. Release builds with a key/DSN only: debug builds send nothing and keep the flags' defaults. Neither SDK
 * starts before the rider's choice is known, and neither runs while the rider opted out.
 */
object Telemetry {
    private const val TAG = "Telemetry"
    private const val PREFS = "telemetry"
    private const val KEY_KNOWN = "consentKnown"
    private const val KEY_DISABLED = "disabled"
    private const val KEY_FLAGS = "flags"
    private const val POSTHOG_HOST = "https://eu.i.posthog.com"

    private val sentryConfigured get() = !BuildConfig.DEBUG && BuildConfig.SENTRY_DSN.isNotBlank()
    private val posthogConfigured get() = !BuildConfig.DEBUG && BuildConfig.POSTHOG_API_KEY.isNotBlank()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var posthogStarted = false
    private val consent = ConsentGate()
    /** The RN app's PostHog id, until the rider deletes their data */
    @Volatile private var legacyId: UUID? = null
    private var properties: StoredUserProperties? = null

    /**
     * Sentry starts first thing when an earlier launch recorded that the rider allows it, so an early crash is caught.
     * On the first launch (no record yet) it waits for [start], which reads the choice after the legacy import.
     */
    fun startCrashReporting(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean(KEY_KNOWN, false) && !prefs.getBoolean(KEY_DISABLED, true)) initSentry(context)
    }

    private fun initSentry(context: Context) {
        if (!sentryConfigured || Sentry.isEnabled()) return
        SentryAndroid.init(context) { options ->
            options.dsn = BuildConfig.SENTRY_DSN
            options.release = "${context.packageName}@${BuildConfig.VERSION_NAME}+${BuildConfig.VERSION_CODE}"
            options.isTombstoneEnabled = true
            // As RN: replay 10% of sessions and every session with an error; text and images stay visible except
            // where a screen masks them (the voucher phone number, code and ticket)
            options.sessionReplay.sessionSampleRate = 0.1
            options.sessionReplay.onErrorSampleRate = 1.0
            options.sessionReplay.setMaskAllText(false)
            options.sessionReplay.setMaskAllImages(false)
        }
    }

    /** After the legacy import: reads the choice, starts what it allows, and publishes the last known feature flags. */
    suspend fun start(context: Context, stores: AppStores, locale: String) {
        // A Privacy switch change while the choice is read below wins over what was read
        val decision = consent.snapshot()
        publishCachedFlags(context)
        val user = runCatching { stores.user.data.first() }.getOrNull()
        val flags = runCatching { stores.appFlags.data.first() }.getOrNull()
        if (user == null || flags == null) {
            // An unreadable choice leaves everything off this launch
            Log.w(TAG, "Couldn't read the telemetry choice; analytics and crash reports stay off")
            consent.applyIfCurrent(decision) {
                Sentry.close()
                Analytics.disable()
            }
            return
        }
        val disabled = TelemetryConsent.disabled(user, flags)
        properties = StoredUserProperties(stores, scope, flags.posthogUserProperties as? JsonObject).also(Analytics::useProperties)
        runCatching { stores.settings.data.first() }.getOrNull()?.let { AnalyticsProperties.sendLaunchProperties(context, it) }

        val applied = consent.applyIfCurrent(decision) {
            recordChoice(context, disabled)
            if (BuildConfig.DEBUG) {
                Analytics.disable()
                return@applyIfCurrent
            }
            if (disabled) {
                Sentry.close()
                // Opted out: PostHog isn't set up at all, since even its flag requests carry the distinct id
                Analytics.disable()
                return@applyIfCurrent
            }
            initSentry(context)
            Sentry.setTag("user_locale", locale)
            legacyId = legacyDistinctId(flags.posthogState as? JsonObject)
            if (posthogConfigured) startPostHog(context) else Analytics.disable()
        }
        if (!applied) Log.i(TAG, "The telemetry choice changed during startup; the switch's choice stands")
        if (BuildConfig.DEBUG) {
            DebugProps.flagOverrides?.let { FeatureFlags.publish(FeatureFlags.parseOverrides(it)) }
            Log.i(TAG, "Debug build: analytics and crash reports are off; flags ${FeatureFlags.state.value}")
        }
    }

    private fun startPostHog(context: Context) {
        if (posthogStarted) return
        val config = PostHogAndroidConfig(BuildConfig.POSTHOG_API_KEY, POSTHOG_HOST).apply {
            sendFeatureFlagEvent = false
            captureScreenViews = false
            captureApplicationLifecycleEvents = false
            captureDeepLinks = false
            captureElementInteractions = false
            captureRageClicks = false
            captureDeadClicks = false
            capturePushNotificationSubscriptions = false
            capturePushNotificationOpened = false
            sessionReplay = false
            surveys = false
            // The RN app's id, so the person stays the same across the upgrade; dropped once the rider deletes their data
            getAnonymousId = { generated -> legacyId ?: generated }
        }
        runCatching { PostHogAndroid.setup(context, config) }.onFailure {
            Log.w(TAG, "PostHog setup failed", it)
            Analytics.disable()
            return
        }
        posthogStarted = true
        PostHog.onFeatureFlags { loaded -> onFlagsLoaded(context, loaded) }
        Analytics.enable()
        Analytics.attach(PostHogSink)
        // RN identifyPosthogUser: each launch sends the cached person properties
        Analytics.cachedUserProperties().takeIf { it.isNotEmpty() }?.let(PostHogSink::setPersonProperties)
    }

    /**
     * The privacy switch (RN settings-privacy-screen). Opting out stops both SDKs at once; opting in starts them. The
     * stores are written here, outside the screen, so leaving Privacy can't drop the change.
     */
    fun setEnabled(context: Context, stores: AppStores, enabled: Boolean) = consent.change {
        recordChoice(context, !enabled)
        scope.launch {
            stores.user.updateData { it.copy(disableTelemetry = !enabled) }
            stores.appFlags.updateData { it.copy(telemetryDisabled = if (enabled) null else true) }
        }
        if (BuildConfig.DEBUG) return@change
        if (enabled) {
            initSentry(context)
            if (posthogConfigured) {
                if (posthogStarted) runCatching { PostHog.optIn() } else startPostHog(context)
                Analytics.enable()
                if (posthogStarted) Analytics.attach(PostHogSink)
            }
        } else {
            if (posthogStarted) runCatching {
                PostHog.optOut()
                PostHog.close()
            }
            posthogStarted = false
            Analytics.disable()
            Sentry.close()
        }
    }

    /** After "delete all data": a fresh analytics identity, without the RN app's id or the cached person properties. */
    fun resetIdentity() {
        legacyId = null
        properties?.clear()
        if (posthogStarted) runCatching { PostHog.reset() }
    }

    /** RN QueryCache onError: an expected "no routes" isn't reported, and network failures group as one warning. */
    fun reportQueryError(keyName: String, error: Throwable) {
        if (!Sentry.isEnabled() || error is RoutesNotFoundException) return
        Sentry.captureException(error) { scope ->
            scope.setTag("source", "query")
            // The key's type only: its values hold station ids
            scope.setExtra("queryKey", keyName)
            if (error is IOException) {
                scope.level = SentryLevel.WARNING
                scope.setFingerprint(listOf("axios-network-error"))
            }
        }
    }

    /** A screen change, by its destination type only (RN's expo-router breadcrumbs, without params). */
    fun navigation(from: String?, to: String) {
        if (Sentry.isEnabled()) Sentry.addBreadcrumb(Breadcrumb.navigation(from ?: "", to))
    }

    /** The session replay's id, after asking for the buffered replay to upload (RN trackVoucherFailure). */
    fun flushReplay(): String? {
        if (!Sentry.isEnabled()) return null
        return runCatching {
            Sentry.replay().flush()
            Sentry.getCurrentScopes().options.replayController.replayId.toString().takeIf { it != "00000000000000000000000000000000" }
        }.getOrNull()
    }

    private fun onFlagsLoaded(context: Context, loaded: PostHogFeatureFlagsLoaded) {
        val results = runCatching { PostHog.getAllFeatureFlags() }.getOrNull().orEmpty()
        val snapshot = FlagSnapshot(
            loaded = true,
            values = results.associate { it.key to (it.variant ?: it.enabled) as Any },
            // Only a flag that's on carries its payload, as posthog-react-native's useFeatureFlagWithPayload
            payloads = results.filter { it.enabled || it.variant != null }.mapNotNull { result -> result.payload?.let { result.key to it } }.toMap(),
        )
        val next = FeatureFlags.afterLoad(FeatureFlags.state.value, snapshot, loaded.errorsLoading)
        if (next === FeatureFlags.state.value) return
        FeatureFlags.publish(next)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY_FLAGS, FeatureFlags.encode(next)).apply()
    }

    /** The flags the last launch had, so a launch without (or before) a network answer keeps them. */
    /** The flags the last launch received, before anything shows (a forced update must not flash the planner first). */
    fun publishCachedFlags(context: Context) {
        if (BuildConfig.DEBUG) return
        val cached = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_FLAGS, null) ?: return
        FeatureFlags.decode(cached)?.let(FeatureFlags::publish)
    }

    /** posthog-react-native's `.posthog-rn.json`: `{ version, content: { distinct_id?, anonymous_id } }`. */
    fun legacyDistinctId(state: JsonObject?): UUID? {
        val content = state?.get("content") as? JsonObject ?: return null
        val id = (content["distinct_id"] as? JsonPrimitive)?.contentOrNull ?: (content["anonymous_id"] as? JsonPrimitive)?.contentOrNull
        return id?.let { runCatching { UUID.fromString(it) }.getOrNull() }
    }

    private fun recordChoice(context: Context, disabled: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_KNOWN, true).putBoolean(KEY_DISABLED, disabled).apply()
    }

    private object PostHogSink : AnalyticsSink {
        override fun capture(event: String, properties: Map<String, Any>) {
            PostHog.capture(event = event, properties = properties)
        }

        override fun setPersonProperties(properties: Map<String, String>) {
            PostHog.setPersonProperties(userPropertiesToSet = properties)
        }
    }

    private class StoredUserProperties(private val stores: AppStores, private val scope: CoroutineScope, initial: JsonObject?) : UserPropertiesStore {
        private val cache = initial.orEmpty().mapNotNull { (key, value) -> (value as? JsonPrimitive)?.contentOrNull?.let { key to it } }.toMap().toMutableMap()

        override fun all(): Map<String, String> = synchronized(cache) { cache.toMap() }

        override fun merge(updates: Map<String, String>): Map<String, String> {
            val (changed, snapshot) = synchronized(cache) {
                val changed = updates.filter { (key, value) -> cache[key] != value }
                cache.putAll(changed)
                changed to cache.toMap()
            }
            if (changed.isNotEmpty()) {
                scope.launch {
                    runCatching {
                        stores.appFlags.updateData { it.copy(posthogUserProperties = JsonObject(snapshot.mapValues { (_, v) -> JsonPrimitive(v) })) }
                    }
                }
            }
            return changed
        }

        fun clear() = synchronized(cache) { cache.clear() }
    }
}
