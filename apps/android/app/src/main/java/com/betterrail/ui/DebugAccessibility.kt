package com.betterrail.ui

import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityManager

/**
 * Debug builds only: Compose sends semantics-change events only when an accessibility service is enabled, so a
 * UiAutomation client (UI tests, adb tooling) would read a stale tree after in-app navigation.
 */
object DebugAccessibility {
    /** Forced only while accessibility is on: sending an event with it off throws and crashes the app. */
    fun forceSemanticsEvents(root: View) {
        val composeView = find(root) ?: return
        val manager = root.context.getSystemService(AccessibilityManager::class.java)
        runCatching {
            val field = composeView.javaClass.getDeclaredField("composeAccessibilityDelegate").apply { isAccessible = true }
            val delegate = field.get(composeView)
            val force = delegate.javaClass.methods.first { it.name.startsWith("setAccessibilityForceEnabledForTesting") }
            force.invoke(delegate, manager.isEnabled)
            val listener = AccessibilityManager.AccessibilityStateChangeListener { enabled -> root.post { force.invoke(delegate, enabled) } }
            manager.addAccessibilityStateChangeListener(listener)
            // Gone with the window, so a recreated activity's view isn't kept alive by the system service
            root.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(v: View) = Unit
                override fun onViewDetachedFromWindow(v: View) {
                    manager.removeAccessibilityStateChangeListener(listener)
                    v.removeOnAttachStateChangeListener(this)
                }
            })
        }.onFailure { Log.w("BetterRail", "Couldn't force accessibility events", it) }
    }

    private fun find(view: View): View? {
        if (view.javaClass.name == "androidx.compose.ui.platform.AndroidComposeView") return view
        if (view is ViewGroup) for (i in 0 until view.childCount) find(view.getChildAt(i))?.let { return it }
        return null
    }
}
