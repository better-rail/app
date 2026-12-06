package com.betterrail.data.telemetry

import android.content.Context
import android.util.Log
import com.betterrail.BuildConfig
import com.betterrail.data.migration.LegacyMigration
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

    /**
     * The choice startup acts on: the recorded one once there is one, else the stores' once both consent-bearing stores
     * were imported (their defaults before that would read as consent). Null while it isn't known.
     */
    fun decide(recorded: Boolean?, user: UserData?, flags: AppFlags?, imported: Boolean): Boolean? =
        recorded ?: if (user == null || flags == null || !imported) null else disabled(user, flags)
}

/**
 * The rider's telemetry choice as the app last decided it, the one authority both early crash reporting and the later
 * SDK start read: written synchronously before any SDK changes, by the Privacy switch (explicit) or once from the
 * imported RN choice. Absent until a choice is known.
 */
object ConsentRecord {
    data class Choice(val disabled: Boolean, val explicit: Boolean)

    private const val PREFS = "telemetry"
    private const val KEY_KNOWN = "consentKnown"
    private const val KEY_DISABLED = "disabled"
    private const val KEY_EXPLICIT = "explicit"

    private val _current = kotlinx.coroutines.flow.MutableStateFlow<Choice?>(null)
    @Volatile private var loaded = false

    /** The record as the Privacy switch shows it (null until known) */
    fun observe(context: Context): kotlinx.coroutines.flow.StateFlow<Choice?> {
        if (!loaded) _current.value = read(context)
        return _current
    }

    fun read(context: Context): Choice? {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val choice = if (!prefs.getBoolean(KEY_KNOWN, false)) null else Choice(prefs.getBoolean(KEY_DISABLED, true), prefs.getBoolean(KEY_EXPLICIT, false))
        _current.value = choice
        loaded = true
        return choice
    }

    /** False when the record didn't reach the disk: the caller fails closed */
    fun write(context: Context, disabled: Boolean, explicit: Boolean): Boolean {
        val ok = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean(KEY_KNOWN, true).putBoolean(KEY_DISABLED, disabled).putBoolean(KEY_EXPLICIT, explicit).commit()
        if (ok) _current.value = Choice(disabled, explicit)
        return ok
    }
}

/**
 * Crash reporting (Sentry) and analytics with feature flags (PostHog), as RN `app/_layout.tsx` and services/analytics
 * set them up. Release builds with a key/DSN only: debug builds send nothing and keep the flags' defaults. Neither SDK
 * starts before the rider's choice is known, and neither runs while the rider opted out.
 */
object Telemetry {
    private const val TAG = "Telemetry"
    private const val PREFS = "telemetry"
    private const val KEY_FLAGS = "flags"
    private const val KEY_RESET_PENDING = "posthogResetPending"
    private const val POSTHOG_HOST = "https://eu.i.posthog.com"

    private val sentryConfigured get() = !BuildConfig.DEBUG && BuildConfig.SENTRY_DSN.isNotBlank()
    private val posthogConfigured get() = !BuildConfig.DEBUG && BuildConfig.POSTHOG_API_KEY.isNotBlank()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var persistProperties = false
    private val consent = ConsentGate()
    /** The RN app's PostHog id, until the rider deletes their data */
    @Volatile private var legacyId: UUID? = null
    private var properties: StoredUserProperties? = null

    /**
     * Sentry starts first thing when an earlier launch recorded that the rider allows it, so an early crash is caught.
     * On the first launch (no record yet) it waits for [start], which reads the choice after the legacy import.
     */
    fun startCrashReporting(context: Context) {
        if (ConsentRecord.read(context)?.disabled == false) initSentry(context)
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

    /**
     * After the legacy import: takes the choice from [ConsentRecord] once one exists, else from the imported stores
     * (only once both consent-bearing stores were imported), starts what it allows, and publishes the last known flags.
     */
    suspend fun start(context: Context, stores: AppStores, locale: String) {
        // A Privacy switch change while the choice is read below wins over what was read
        val decision = consent.snapshot()
        publishCachedFlags(context)
        val recorded = ConsentRecord.read(context)
        val user = runCatching { stores.user.data.first() }.getOrNull()
        val flags = runCatching { stores.appFlags.data.first() }.getOrNull()
        val migration = runCatching { stores.migration.data.first() }.getOrNull()
        val imported = migration != null && LegacyMigration.resolved(migration, stores.ledger, "user") &&
            LegacyMigration.resolved(migration, stores.ledger, "appFlags")
        val disabled = TelemetryConsent.decide(recorded?.disabled, user, flags, imported)
        if (disabled == null) {
            // No choice known yet (the import is pending or unreadable): everything stays off and nothing is recorded
            Log.w(TAG, "The telemetry choice isn't known yet; analytics and crash reports stay off")
            consent.applyIfCurrent(decision) {
                Sentry.close()
                Analytics.disable()
            }
            return
        }
        // Nothing about an opted-out rider is kept, not even on the device
        persistProperties = !disabled
        properties = StoredUserProperties(stores, scope, flags?.posthogUserProperties as? JsonObject).also(Analytics::useProperties)
        runCatching { stores.settings.data.first() }.getOrNull()?.let { AnalyticsProperties.sendLaunchProperties(context, it) }

        val applied = consent.applyIfCurrent(decision) {
            if (recorded == null) ConsentRecord.write(context, disabled, explicit = false)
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
            legacyId = legacyDistinctId(flags?.posthogState as? JsonObject)
            if (posthogConfigured) startPostHog(context) else Analytics.disable()
        }
        if (!applied) Log.i(TAG, "The telemetry choice changed during startup; the switch's choice stands")
        if (BuildConfig.DEBUG) {
            DebugProps.flagOverrides?.let { FeatureFlags.publish(FeatureFlags.parseOverrides(it)) }
            Log.i(TAG, "Debug build: analytics and crash reports are off; flags ${FeatureFlags.state.value}")
        }
    }

    @Volatile private var lifecycle: PostHogLifecycle? = null

    private fun posthog(context: Context): PostHogLifecycle = lifecycle ?: synchronized(this) {
        lifecycle ?: PostHogLifecycle(AndroidPostHogSdk(context), PrefsFlag(context, KEY_RESET_PENDING)).also { lifecycle = it }
    }

    private val posthogStarted get() = lifecycle?.started == true

    private fun startPostHog(context: Context) {
        if (posthogStarted) {
            Analytics.enable()
            Analytics.attach(PostHogSink)
            return
        }
        if (!posthog(context).start()) {
            Analytics.disable()
            return
        }
        PostHog.onFeatureFlags { loaded -> onFlagsLoaded(context, loaded) }
        Analytics.enable()
        Analytics.attach(PostHogSink)
        // RN identifyPosthogUser: each launch sends the cached person properties
        Analytics.cachedUserProperties().takeIf { it.isNotEmpty() }?.let(PostHogSink::setPersonProperties)
    }

    private class AndroidPostHogSdk(private val context: Context) : PostHogSdk {
        override fun setup(preloadFlags: Boolean): Boolean {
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
                // A pending reset goes first: the first flags request mustn't carry the old id
                preloadFeatureFlags = preloadFlags
                // The RN app's id, so the person stays the same across the upgrade; dropped once the rider deletes their data
                getAnonymousId = { generated -> legacyId ?: generated }
            }
            return runCatching { PostHogAndroid.setup(context, config) }.onFailure { Log.w(TAG, "PostHog setup failed", it) }.isSuccess
        }

        override fun optIn() = PostHog.optIn()
        override fun optOut() = PostHog.optOut()
        override fun close() = PostHog.close()
        override fun reset() = PostHog.reset()
        override fun reloadFlags() = PostHog.reloadFeatureFlags()
    }

    private class PrefsFlag(context: Context, private val key: String) : PersistedFlag {
        private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        override fun get() = prefs.getBoolean(key, false)
        override fun set(value: Boolean) {
            prefs.edit().putBoolean(key, value).commit()
        }
    }

    /**
     * The privacy switch (RN settings-privacy-screen). Opting out stops both SDKs at once; opting in starts them. The
     * record is on disk before anything changes, so the next launch can't take an older choice; the stores follow.
     */
    fun setEnabled(context: Context, stores: AppStores, enabled: Boolean) {
        // Off the caller's (main) thread: the record's commit and the SDKs' start or stop take a moment
        scope.launch { consent.change { applyChoice(context, stores, enabled) } }
    }

    private fun applyChoice(context: Context, stores: AppStores, wanted: Boolean) {
        // A record that didn't reach the disk fails closed: no opt-in, while an opt-out still stops everything now
        val written = ConsentRecord.write(context, !wanted, explicit = true)
        if (!written) Log.e(TAG, "Couldn't save the telemetry choice")
        val enabled = wanted && written
        persistProperties = enabled
        if (written) writeStores(stores, wanted)
        if (BuildConfig.DEBUG) return
        if (enabled) {
            initSentry(context)
            if (posthogConfigured) {
                startPostHog(context)
            }
        } else {
            lifecycle?.stop()
            Analytics.disable()
            Sentry.close()
        }
    }

    private fun writeStores(stores: AppStores, enabled: Boolean) {
        scope.launch {
            stores.user.updateData { it.copy(disableTelemetry = !enabled) }
            stores.appFlags.updateData { it.copy(telemetryDisabled = if (enabled) null else true) }
        }
    }

    /** After "delete all data": a fresh analytics identity, without the RN app's id or the cached person properties. */
    fun resetIdentity(context: Context) {
        legacyId = null
        properties?.clear()
        posthog(context).resetIdentity()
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

        // Bumped by a data deletion: a write taken before it must not bring the old properties back
        private var generation = 0

        override fun merge(updates: Map<String, String>): Map<String, String> {
            val (changed, snapshot, taken) = synchronized(cache) {
                val changed = updates.filter { (key, value) -> cache[key] != value }
                cache.putAll(changed)
                Triple(changed, cache.toMap(), generation)
            }
            if (changed.isNotEmpty()) {
                scope.launch {
                    runCatching {
                        stores.appFlags.updateData { flags ->
                            if (!persistProperties || synchronized(cache) { generation } != taken) flags
                            else flags.copy(posthogUserProperties = JsonObject(snapshot.mapValues { (_, v) -> JsonPrimitive(v) }))
                        }
                    }
                }
            }
            return changed
        }

        fun clear() = synchronized(cache) {
            cache.clear()
            generation++
        }
    }
}
