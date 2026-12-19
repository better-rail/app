package com.betterrail.ui.selectstation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ImeDismissControllerTest {

    private class FakeTarget(
        override val startBottom: Int = 800,
        override val endBottom: Int = 0,
        override val startAlpha: Float = 1f,
    ) : ImeHideTarget {
        override var isActive: Boolean = true
        val updates = mutableListOf<Triple<Int, Float, Float>>()
        val finishes = mutableListOf<Boolean>()

        override fun update(bottom: Int, alpha: Float, fraction: Float) {
            updates += Triple(bottom, alpha, fraction)
        }

        override fun finish(shown: Boolean) {
            isActive = false
            finishes += shown
        }
    }

    private class Harness(
        var supported: Boolean = true,
        var windowFocused: Boolean = true,
        var requestAvailable: Boolean = true,
    ) {
        var fallbackCalls = 0
        var requestCalls = 0
        var requestCancelled = 0
        var animationCancelled = 0
        var lastCallbacks: ImeHideCallbacks? = null
        var onFrame: ((Float) -> Unit)? = null
        var onEnd: (() -> Unit)? = null
        var registered = false

        val controller = ImeDismissController(
            isSupported = { supported },
            hasWindowFocus = { windowFocused },
            fallbackHide = { fallbackCalls++ },
            requester = ImeHideRequester { _, callbacks ->
                requestCalls++
                lastCallbacks = callbacks
                if (!requestAvailable) null
                else {
                    { requestCancelled++ }
                }
            },
            animator = ImeAnimationRunner { _, frame, end ->
                onFrame = frame
                onEnd = end
                { animationCancelled++ }
            },
            easing = { it },
            onRegister = { registered = true },
            onUnregister = { registered = false },
        )
    }

    @Test
    fun `falls back immediately when unsupported`() {
        val h = Harness(supported = false)
        h.controller.dismiss(isImeSettledVisible = true)
        assertEquals(0, h.requestCalls)
        assertEquals(1, h.fallbackCalls)
    }

    @Test
    fun `falls back when IME is not settled visible`() {
        val h = Harness()
        h.controller.dismiss(isImeSettledVisible = false)
        assertEquals(0, h.requestCalls)
        assertEquals(1, h.fallbackCalls)
    }

    @Test
    fun `animates bottom and alpha from currentAlpha and finishes hidden`() {
        val h = Harness()
        val target = FakeTarget(startBottom = 800, endBottom = 0, startAlpha = 0.8f)

        h.controller.dismiss(isImeSettledVisible = true)
        assertTrue(h.registered)
        h.lastCallbacks!!.onReady(target)

        h.onFrame!!.invoke(0.5f)
        h.onFrame!!.invoke(1.0f)
        h.onEnd!!.invoke()

        assertEquals(2, target.updates.size)
        assertEquals(400, target.updates[0].first)
        assertEquals(0.4f, target.updates[0].second, 1e-4f)
        assertEquals(0.5f, target.updates[0].third, 1e-4f)
        assertEquals(0, target.updates[1].first)
        assertEquals(0f, target.updates[1].second, 1e-4f)
        assertEquals(listOf(false), target.finishes)
        assertEquals(0, h.fallbackCalls)
        assertFalse(h.registered)
    }

    @Test
    fun `cancel before onReady suppresses stale fallback and preserves IME on delayed onReady`() {
        val h = Harness()
        h.controller.dismiss(isImeSettledVisible = true)
        val staleCallbacks = h.lastCallbacks!!

        h.controller.cancel()
        assertEquals(1, h.requestCancelled)
        assertFalse(h.registered)

        // Synchronous or delayed onCancelled(false) from our own cancel must not hide a newer keyboard
        staleCallbacks.onCancelled(hadControl = false)
        assertEquals(0, h.fallbackCalls)

        // A delayed onReady after cancellation must leave the IME visible rather than hiding it
        val target = FakeTarget(startBottom = 800, endBottom = 0)
        staleCallbacks.onReady(target)
        assertEquals(listOf(true), target.finishes)
        assertTrue(target.updates.isEmpty())
    }

    @Test
    fun `falls back when control is denied before onReady while window has focus`() {
        val h = Harness(windowFocused = true)
        h.controller.dismiss(isImeSettledVisible = true)
        h.lastCallbacks!!.onCancelled(hadControl = false)

        assertEquals(1, h.fallbackCalls)
        assertFalse(h.registered)
    }

    @Test
    fun `does not fall back when control is denied after losing window focus`() {
        val h = Harness(windowFocused = false)
        h.controller.dismiss(isImeSettledVisible = true)
        h.lastCallbacks!!.onCancelled(hadControl = false)

        assertEquals(0, h.fallbackCalls)
        assertFalse(h.registered)
    }

    @Test
    fun `cancels animation without fallback when control is revoked after onReady`() {
        val h = Harness()
        val target = FakeTarget()
        h.controller.dismiss(isImeSettledVisible = true)
        h.lastCallbacks!!.onReady(target)

        h.lastCallbacks!!.onCancelled(hadControl = true)

        assertEquals(1, h.animationCancelled)
        assertEquals(0, h.fallbackCalls)
        assertFalse(h.registered)
    }

    @Test
    fun `falls back when requester returns null`() {
        val h = Harness(requestAvailable = false)
        h.controller.dismiss(isImeSettledVisible = true)

        assertEquals(1, h.fallbackCalls)
        assertFalse(h.registered)
    }
}
