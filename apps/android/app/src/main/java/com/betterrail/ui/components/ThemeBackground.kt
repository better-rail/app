package com.betterrail.ui.components

import coil3.compose.AsyncImage
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.layout.ContentScale
import com.betterrail.R
import com.betterrail.ui.theme.BetterRailTheme

/** Whether the rider turned on the theme's background art (settings.showThemeBackground). */
val LocalShowThemeBackground = compositionLocalOf { false }

enum class ThemeBackgroundFade { Edges, Uniform, None }

// Each theme's doodle is two white masks, tinted with the theme's primary and secondary colors
private fun artFor(themeId: String): Pair<Int, Int> = when (themeId) {
    "telAviv" -> R.drawable.theme_bg_tel_aviv_primary to R.drawable.theme_bg_tel_aviv_secondary
    "jerusalem" -> R.drawable.theme_bg_jerusalem_primary to R.drawable.theme_bg_jerusalem_secondary
    "haifa" -> R.drawable.theme_bg_haifa_primary to R.drawable.theme_bg_haifa_secondary
    else -> R.drawable.theme_bg_classic_primary to R.drawable.theme_bg_classic_secondary
}

/** The theme's background art behind a screen, washed out where content sits, as `theme-background.tsx`. */
@Composable
fun BoxScope.ThemeBackground(
    fade: ThemeBackgroundFade = ThemeBackgroundFade.Edges,
    surface: Color = BetterRailTheme.colors.background,
) {
    if (!LocalShowThemeBackground.current) return
    val colors = BetterRailTheme.colors
    val (primary, secondary) = artFor(BetterRailTheme.themeId)
    Box(Modifier.matchParentSize().alpha(if (colors.isDark) 0.16f else 0.12f)) {
        AsyncImage(primary, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, colorFilter = ColorFilter.tint(colors.primary))
        AsyncImage(secondary, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, colorFilter = ColorFilter.tint(colors.secondary))
    }
    when (fade) {
        ThemeBackgroundFade.Edges -> Box(
            Modifier.matchParentSize().background(
                Brush.verticalGradient(
                    0f to surface.copy(alpha = 0f),
                    0.12f to surface.copy(alpha = 0f),
                    0.3f to surface.copy(alpha = 0.5f),
                    0.75f to surface.copy(alpha = 0.5f),
                    0.92f to surface.copy(alpha = 0f),
                    1f to surface.copy(alpha = 0f),
                ),
            ),
        )
        ThemeBackgroundFade.Uniform -> Box(Modifier.matchParentSize().background(surface.copy(alpha = 0.5f)))
        ThemeBackgroundFade.None -> Unit
    }
}
