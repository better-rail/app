package com.betterrail.data.telemetry

/** The PostHog calls the consent owner makes, behind an interface the tests fake. */
interface PostHogSdk {
    /** False when setup failed; [preloadFlags] false leaves the first flags request to [reloadFlags] */
    fun setup(preloadFlags: Boolean): Boolean
    fun optIn()
    fun optOut()
    fun close()
    fun reset()
    fun reloadFlags()
}

/** A flag that outlives the process (the telemetry preferences) */
interface PersistedFlag {
    fun get(): Boolean
    fun set(value: Boolean)
}

/**
 * Starts, stops and resets PostHog for [Telemetry]. PostHog persists an opt-out across launches by itself, so every
 * start opts back in (it only starts when the rider allows it), and a data deletion while it's stopped still resets
 * its identity on the next start.
 */
class PostHogLifecycle(private val sdk: PostHogSdk, private val resetPending: PersistedFlag) {
    @Volatile var started = false
        private set

    fun start(): Boolean {
        if (started) return true
        val reset = resetPending.get()
        if (!sdk.setup(preloadFlags = !reset)) return false
        started = true
        if (reset) {
            // Before anything is sent; the obligation stays if the SDK refused it
            if (runCatching { sdk.reset() }.isSuccess) resetPending.set(false)
            runCatching { sdk.reloadFlags() }
        }
        runCatching { sdk.optIn() }
        return true
    }

    fun stop() {
        if (started) runCatching {
            sdk.optOut()
            sdk.close()
        }
        started = false
    }

    fun resetIdentity() {
        if (started) runCatching { sdk.reset() } else resetPending.set(true)
    }
}
