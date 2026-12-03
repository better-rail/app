package com.betterrail.ui

import android.util.Log
import android.view.View
import android.view.ViewGroup

/**
 * Debug builds only: Compose sends semantics-change events only when an accessibility service is enabled, so a
 * UiAutomation client (UI tests, adb tooling) would read a stale tree after in-app navigation.
 */
object DebugAccessibility {
    fun forceSemanticsEvents(root: View) {
        val composeView = find(root) ?: return
        runCatching {
            val field = composeView.javaClass.getDeclaredField("composeAccessibilityDelegate").apply { isAccessible = true }
            val delegate = field.get(composeView)
            delegate.javaClass.methods.first { it.name.startsWith("setAccessibilityForceEnabledForTesting") }.invoke(delegate, true)
        }.onFailure { Log.w("BetterRail", "Couldn't force accessibility events", it) }
    }

    private fun find(view: View): View? {
        if (view.javaClass.name == "androidx.compose.ui.platform.AndroidComposeView") return view
        if (view is ViewGroup) for (i in 0 until view.childCount) find(view.getChildAt(i))?.let { return it }
        return null
    }
}
