package com.betterrail.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import com.betterrail.BuildConfig

/**
 * Every haptic (and, later, sound) goes through here. Debug builds go silent when the
 * `debug.betterrail.quiet` system property is 1, for testing on a phone at night; release ignores it.
 */
object Feedback {
    val quiet: Boolean by lazy { BuildConfig.DEBUG && systemProperty("debug.betterrail.quiet") == "1" }

    private fun systemProperty(name: String): String? = runCatching {
        ProcessBuilder("getprop", name).start().inputStream.bufferedReader().use { it.readLine()?.trim() }
    }.getOrNull()

    /** Swallows haptics from stock components (long-press menus, pickers) while quiet. */
    val silentHaptics = object : HapticFeedback {
        override fun performHapticFeedback(hapticFeedbackType: HapticFeedbackType) = Unit
    }
}

class Haptics(private val platform: HapticFeedback) {
    fun perform(type: HapticFeedbackType) {
        if (!Feedback.quiet) platform.performHapticFeedback(type)
    }
}

@Composable
fun rememberHaptics(): Haptics {
    val platform = LocalHapticFeedback.current
    return remember(platform) { Haptics(platform) }
}
