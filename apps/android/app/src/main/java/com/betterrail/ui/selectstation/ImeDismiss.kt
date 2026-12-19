package com.betterrail.ui.selectstation

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.graphics.Insets
import android.os.Build
import android.os.CancellationSignal
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsAnimationControlListener
import android.view.WindowInsetsAnimationController
import android.view.animation.LinearInterpolator
import android.view.animation.PathInterpolator
import androidx.annotation.RequiresApi
import java.util.WeakHashMap

/** Minimal surface of an in-flight IME hide animation so [ImeDismissController] can be unit-tested on the JVM. */
internal interface ImeHideTarget {
    val startBottom: Int
    val endBottom: Int
    val startAlpha: Float
    val isActive: Boolean
    fun update(bottom: Int, alpha: Float, fraction: Float)
    fun finish(shown: Boolean)
}

internal interface ImeHideCallbacks {
    fun onReady(target: ImeHideTarget)
    fun onFinished()
    fun onCancelled(hadControl: Boolean)
}

internal fun interface ImeHideRequester {
    /** Requests animation control; returns a cancel handle, or `null` if unavailable (e.g. API < 30). */
    fun request(durationMs: Long, callbacks: ImeHideCallbacks): (() -> Unit)?
}

internal fun interface ImeAnimationRunner {
    /** Drives a `[0..1]` linear animation over [durationMs], returning a cancel handle. */
    fun start(durationMs: Long, onFrame: (rawFraction: Float) -> Unit, onEnd: () -> Unit): () -> Unit
}

/**
 * Lifecycle-owned controller for a quick IME hide on API 30+ so dismissal finishes alongside the screen's pop fade
 * instead of lingering for Android's ~300 ms default. Cancelling invalidates any pending `controlWindowInsetsAnimation`
 * request and suppresses stale fallbacks so a closed picker can never hide a later screen's keyboard.
 */
internal class ImeDismissController(
    private val isSupported: () -> Boolean,
    private val hasWindowFocus: () -> Boolean,
    private val fallbackHide: () -> Unit,
    private val requester: ImeHideRequester,
    private val animator: ImeAnimationRunner,
    private val easing: (Float) -> Float,
    private val onRegister: (ImeDismissController) -> Unit = {},
    private val onUnregister: (ImeDismissController) -> Unit = {},
    private val durationMs: Long = QUICK_HIDE_DURATION_MS,
) {
    private var activeToken: Any? = null
    private var cancelRequest: (() -> Unit)? = null
    private var cancelAnimation: (() -> Unit)? = null

    fun dismiss(isImeSettledVisible: Boolean) {
        cancel()
        if (!isSupported() || !isImeSettledVisible) {
            fallbackHide()
            return
        }
        val token = Any()
        activeToken = token
        onRegister(this)
        val callbacks = object : ImeHideCallbacks {
            override fun onReady(target: ImeHideTarget) {
                if (activeToken !== token) {
                    if (target.isActive) target.finish(target.startBottom > target.endBottom)
                    return
                }
                if (target.startBottom <= target.endBottom) {
                    clearState(token)
                    if (target.isActive) target.finish(false)
                    return
                }
                val startBottom = target.startBottom
                val endBottom = target.endBottom
                val startAlpha = target.startAlpha
                cancelAnimation = animator.start(
                    durationMs = durationMs,
                    onFrame = { raw ->
                        if (activeToken !== token || !target.isActive) return@start
                        val eased = easing(raw)
                        val bottom = (startBottom + (endBottom - startBottom) * eased).toInt().coerceIn(endBottom, startBottom)
                        target.update(bottom, (startAlpha * (1f - eased)).coerceIn(0f, 1f), raw)
                    },
                    onEnd = {
                        if (activeToken === token && target.isActive) {
                            clearState(token)
                            target.finish(false)
                        }
                    },
                )
            }

            override fun onFinished() {
                clearState(token)
            }

            override fun onCancelled(hadControl: Boolean) {
                val shouldFallback = activeToken === token && !hadControl && hasWindowFocus()
                clearState(token)
                // Only fall back when this request is still live, the window is still focused, and control was denied
                // before onReady (cancellation after onReady means another insets request took ownership)
                if (shouldFallback) fallbackHide()
            }
        }
        val cancelHandle = requester.request(durationMs, callbacks)
        if (cancelHandle == null) {
            val wasActive = activeToken === token
            clearState(token)
            if (wasActive) fallbackHide()
        } else if (activeToken === token) {
            cancelRequest = cancelHandle
        } else {
            cancelHandle()
        }
    }

    fun cancel() {
        val token = activeToken ?: return
        val pendingRequest = cancelRequest
        clearState(token)
        pendingRequest?.invoke()
    }

    private fun clearState(token: Any) {
        if (activeToken !== token) return
        activeToken = null
        cancelRequest = null
        val running = cancelAnimation
        cancelAnimation = null
        running?.invoke()
        onUnregister(this)
    }

    companion object {
        const val QUICK_HIDE_DURATION_MS = 120L

        /** At most one live quick-hide per host view so opening another field cancels an exiting picker's request. */
        private val activeByView = WeakHashMap<View, ImeDismissController>()

        fun forView(view: View, fallbackHide: () -> Unit): ImeDismissController {
            // Material 3's EmphasizedAccelerate exit curve
            val interpolator = PathInterpolator(0.3f, 0f, 0.8f, 0.15f)
            return ImeDismissController(
                isSupported = { Build.VERSION.SDK_INT >= Build.VERSION_CODES.R },
                hasWindowFocus = { view.hasWindowFocus() },
                fallbackHide = fallbackHide,
                requester = ImeHideRequester { durationMs, callbacks ->
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) null
                    else requestApi30Control(view, durationMs, interpolator, callbacks)
                },
                animator = ImeAnimationRunner { durationMs, onFrame, onEnd ->
                    val valueAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                        duration = durationMs
                        this.interpolator = LinearInterpolator()
                        addUpdateListener { onFrame(it.animatedValue as Float) }
                        addListener(object : AnimatorListenerAdapter() {
                            override fun onAnimationEnd(animation: Animator) = onEnd()
                        })
                        start()
                    }
                    val cancel: () -> Unit = { valueAnimator.cancel() }
                    cancel
                },
                easing = { interpolator.getInterpolation(it) },
                onRegister = { controller ->
                    val previous = activeByView[view]
                    if (previous != null && previous !== controller) previous.cancel()
                    activeByView[view] = controller
                },
                onUnregister = { controller ->
                    if (activeByView[view] === controller) activeByView.remove(view)
                },
            )
        }

        /** Cancels any pending quick-hide on [view] before another field acquires focus or requests the IME. */
        fun cancelActive(view: View) {
            activeByView.remove(view)?.cancel()
        }

        @RequiresApi(Build.VERSION_CODES.R)
        private fun requestApi30Control(
            view: View,
            durationMs: Long,
            interpolator: PathInterpolator,
            callbacks: ImeHideCallbacks,
        ): (() -> Unit)? {
            val insetsController = view.windowInsetsController ?: return null
            val signal = CancellationSignal()
            insetsController.controlWindowInsetsAnimation(
                WindowInsets.Type.ime(),
                durationMs,
                interpolator,
                signal,
                object : WindowInsetsAnimationControlListener {
                    override fun onReady(controller: WindowInsetsAnimationController, types: Int) {
                        callbacks.onReady(
                            object : ImeHideTarget {
                                override val startBottom get() = controller.currentInsets.bottom
                                override val endBottom get() = controller.hiddenStateInsets.bottom
                                override val startAlpha get() = controller.currentAlpha
                                override val isActive get() = !controller.isFinished && !controller.isCancelled
                                override fun update(bottom: Int, alpha: Float, fraction: Float) {
                                    controller.setInsetsAndAlpha(Insets.of(0, 0, 0, bottom), alpha, fraction)
                                }
                                override fun finish(shown: Boolean) = controller.finish(shown)
                            },
                        )
                    }

                    override fun onFinished(controller: WindowInsetsAnimationController) {
                        callbacks.onFinished()
                    }

                    override fun onCancelled(controller: WindowInsetsAnimationController?) {
                        callbacks.onCancelled(hadControl = controller != null)
                    }
                },
            )
            return { signal.cancel() }
        }
    }
}
