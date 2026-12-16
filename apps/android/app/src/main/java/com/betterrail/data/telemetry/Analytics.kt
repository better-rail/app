package com.betterrail.data.telemetry

/** Where analytics go once PostHog is set up. */
interface AnalyticsSink {
    fun capture(event: String, properties: Map<String, Any>)
    fun setPersonProperties(properties: Map<String, String>)
}

/** Person properties kept between launches (RN posthog-user-properties.ts) and sent with each launch's identify. */
interface UserPropertiesStore {
    fun all(): Map<String, String>
    /** Merges `updates` and returns the entries that changed */
    fun merge(updates: Map<String, String>): Map<String, String>
}

/**
 * The app's analytics (RN services/analytics). Events before PostHog is ready wait in a short queue; without a key, in
 * debug builds, or with telemetry off, nothing is sent. Never pass station ids, phone numbers, voucher codes or the
 * device identity.
 */
object Analytics {
    private const val MAX_PENDING = 50

    private val lock = Any()
    private var sink: AnalyticsSink? = null
    private var disabled = false
    private val pending = ArrayDeque<(AnalyticsSink) -> Unit>()
    @Volatile private var properties: UserPropertiesStore? = null

    fun track(event: String, properties: Map<String, Any?> = emptyMap()) {
        @Suppress("UNCHECKED_CAST")
        val clean = properties.filterValues { it != null } as Map<String, Any>
        dispatch { it.capture(event, clean) }
    }

    /** Cached and sent with the next launch's identify (RN setAnalyticsUserProperty). */
    fun setUserProperty(name: String, value: String) {
        properties?.merge(mapOf(name to value))
    }

    /** Cached, and what changed is sent right away (RN syncAnalyticsUserProperties). */
    fun syncUserProperties(updates: Map<String, String>) {
        val changed = properties?.merge(updates) ?: return
        if (changed.isNotEmpty()) dispatch { it.setPersonProperties(changed) }
    }

    fun cachedUserProperties(): Map<String, String> = properties?.all().orEmpty()

    internal fun useProperties(store: UserPropertiesStore) {
        properties = store
    }

    internal fun attach(target: AnalyticsSink) {
        val queued = synchronized(lock) {
            if (disabled) return
            sink = target
            pending.toList().also { pending.clear() }
        }
        queued.forEach { it(target) }
    }

    /** Events are queued again for a sink, after the rider opted back in. */
    internal fun enable() = synchronized(lock) { disabled = false }

    /** Nothing is sent (no key, a debug build, the rider opted out): queued events are dropped. */
    internal fun disable() = synchronized(lock) {
        disabled = true
        sink = null
        pending.clear()
    }

    private fun dispatch(action: (AnalyticsSink) -> Unit) {
        val target = synchronized(lock) {
            if (disabled) return
            sink ?: run {
                if (pending.size >= MAX_PENDING) pending.removeFirst()
                pending.addLast(action)
                return
            }
        }
        runCatching { action(target) }
    }
}
