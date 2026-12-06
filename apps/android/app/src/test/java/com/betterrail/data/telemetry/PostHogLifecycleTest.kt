package com.betterrail.data.telemetry

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class PostHogLifecycleTest {
    private class FakeSdk : PostHogSdk {
        val calls = mutableListOf<String>()
        // What PostHog itself persists across launches
        var persistedOptOut = false
        override fun setup(preloadFlags: Boolean) = true.also { calls += if (preloadFlags) "setup" else "setup(noFlags)" }
        override fun reloadFlags() {
            calls += "reloadFlags"
        }
        override fun optIn() {
            calls += "optIn"
            persistedOptOut = false
        }
        override fun optOut() {
            calls += "optOut"
            persistedOptOut = true
        }
        override fun close() {
            calls += "close"
        }
        override fun reset() {
            calls += "reset"
        }
    }

    private class Flag : PersistedFlag {
        var value = false
        override fun get() = value
        override fun set(value: Boolean) {
            this.value = value
        }
    }

    // Opt out, then back in (also across a restart): PostHog's own persisted opt-out must not keep it off
    @Test
    fun optingBackInClearsPostHogsOwnOptOut() {
        val sdk = FakeSdk()
        val flag = Flag()
        val posthog = PostHogLifecycle(sdk, flag)
        posthog.start()
        posthog.stop()
        assertEquals(true, sdk.persistedOptOut)
        PostHogLifecycle(sdk, flag).start()
        assertFalse(sdk.persistedOptOut)
    }

    // Delete all data while opted out: the next start resets before anything (even the flags request) is sent
    @Test
    fun aDeletionWhileStoppedResetsOnTheNextStartBeforeAnyRequest() {
        val sdk = FakeSdk()
        val flag = Flag()
        PostHogLifecycle(sdk, flag).resetIdentity()
        assertEquals(emptyList<String>(), sdk.calls)
        PostHogLifecycle(sdk, flag).start()
        assertEquals(listOf("setup(noFlags)", "reset", "reloadFlags", "optIn"), sdk.calls)
        assertFalse(flag.value)
    }
}
