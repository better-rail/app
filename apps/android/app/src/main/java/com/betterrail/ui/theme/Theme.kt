package com.betterrail.ui.theme

import android.content.res.AssetManager
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.betterrail.generated.generatedAccentThemeIds
import com.betterrail.generated.generatedAccentThemes

/** The public themes: the classic look and the three city themes. */
object AccentThemes {
    const val DEFAULT = "default"

    val ids: List<String> = generatedAccentThemeIds

    fun isValid(id: String?) = id != null && id in ids

    /** A stored id the app doesn't ship (e.g. the RN app's special themes) falls back to the classic look. */
    fun resolve(id: String?): String = if (isValid(id)) id!! else DEFAULT

    fun definition(id: String): ThemeDefinition? = generatedAccentThemes[id]
}

enum class ColorSchemePreference(val value: String) {
    Automatic("automatic"),
    Light("light"),
    Dark("dark");

    companion object {
        fun from(value: String?) = entries.firstOrNull { it.value == value } ?: Automatic
    }
}

data class ResolvedFont(val family: FontFamily, val scale: Float)

data class ResolvedTimeFont(val family: FontFamily, val size: Float, val letterSpacing: Float, val compact: Boolean)

/** Theme styling beyond colors. Unset fields keep the standard Heebo look. */
@Immutable
data class BetterRailSkin(
    val timeFont: ResolvedTimeFont? = null,
    val headingFont: ResolvedFont? = null,
    val subheadingFont: ResolvedFont? = null,
    val stopNameFont: ResolvedFont? = null,
    val labelFont: ResolvedFont? = null,
    val buttonFont: ResolvedFont? = null,
    val delay: Color? = null,
) {
    private fun style(font: ResolvedFont?, size: Float, weight: FontWeight) =
        if (font != null) {
            TextStyle(fontFamily = font.family, fontWeight = FontWeight.Normal, fontSize = (size * font.scale).sp, platformStyle = RnTextMetrics)
        } else {
            TextStyle(fontFamily = Heebo, fontWeight = weight, fontSize = size.sp, platformStyle = RnTextMetrics)
        }

    fun heading(size: Float, weight: FontWeight = FontWeight.Bold) = style(headingFont, size, weight)
    fun subheading(size: Float, weight: FontWeight = FontWeight.Bold) = style(subheadingFont, size, weight)
    fun stopName(size: Float, weight: FontWeight = FontWeight.SemiBold) = style(stopNameFont, size, weight)
    fun button(size: Float, weight: FontWeight = FontWeight.Bold) = style(buttonFont, size, weight)
    fun label(size: Float, weight: FontWeight = FontWeight.Normal) = style(labelFont, size, weight)
}

/** RN Android lays text out with the font's padding, so line boxes (and the spacing they create) match only with it on. */
val RnTextMetrics = PlatformTextStyle(includeFontPadding = true)

val LocalBetterRailColors = staticCompositionLocalOf { LightBaseColors }
val LocalBetterRailSkin = staticCompositionLocalOf { BetterRailSkin() }
val LocalAccentThemeId = staticCompositionLocalOf { AccentThemes.DEFAULT }

/**
 * RN's form sheets (fares, filter, train info, …) take the static `@color/background`, whatever the accent theme, so
 * every sheet is the system grey: #f2f2f7, or #1c1c1e in dark mode.
 */
val BetterRailColors.formSheet: androidx.compose.ui.graphics.Color
    get() = if (isDark) androidx.compose.ui.graphics.Color(0xFF1C1C1E) else androidx.compose.ui.graphics.Color(0xFFF2F2F7)

object BetterRailTheme {
    val colors: BetterRailColors
        @Composable @ReadOnlyComposable get() = LocalBetterRailColors.current
    val skin: BetterRailSkin
        @Composable @ReadOnlyComposable get() = LocalBetterRailSkin.current
    val themeId: String
        @Composable @ReadOnlyComposable get() = LocalAccentThemeId.current
}

/** Whether a licensed font was copied into app/licensed-fonts for this build. */
private fun AssetManager.has(path: String) =
    runCatching { list(path.substringBeforeLast('/'))?.contains(path.substringAfterLast('/')) == true }.getOrDefault(false)

// Without the licensed font, Heebo keeps its own size and width
private fun ThemeFont.resolve(assets: AssetManager) = licensedAsset?.takeIf(assets::has)
    ?.let { ResolvedFont(FontFamily(Font(it, assets)), scale) }
    ?: ResolvedFont(FontFamily(Font(res)), if (licensedAsset != null) 1f else scale)

private fun ThemeTimeFont.resolve(assets: AssetManager) = licensedAsset?.takeIf(assets::has)
    ?.let { ResolvedTimeFont(FontFamily(Font(it, assets)), size, letterSpacing, compact) }
    ?: ResolvedTimeFont(FontFamily(Font(res)), size, letterSpacing, compact && licensedAsset == null)

fun skinFor(themeId: String, dark: Boolean, assets: AssetManager): BetterRailSkin {
    val def = AccentThemes.definition(themeId) ?: return BetterRailSkin()
    return BetterRailSkin(
        timeFont = def.timeFont?.resolve(assets),
        headingFont = def.headingFont?.resolve(assets),
        subheadingFont = def.subheadingFont?.resolve(assets),
        stopNameFont = def.stopNameFont?.resolve(assets),
        labelFont = def.labelFont?.resolve(assets),
        buttonFont = def.buttonFont?.resolve(assets),
        delay = (if (dark) def.dark else def.light).delay,
    )
}

/** A real M3 scheme from the app tokens, so stock components (sheets, dialogs, pickers, switches) blend in. */
private fun BetterRailColors.toColorScheme(): ColorScheme {
    val scheme = if (isDark) darkColorScheme() else lightColorScheme()
    return scheme.copy(
        primary = primary,
        onPrimary = whiteText,
        primaryContainer = if (isDark) primaryDarker else secondaryLighter,
        onPrimaryContainer = text,
        inversePrimary = primaryLighter,
        secondary = secondary,
        onSecondary = whiteText,
        secondaryContainer = secondaryLighter,
        onSecondaryContainer = text,
        tertiary = primaryDarker,
        onTertiary = whiteText,
        background = background,
        onBackground = text,
        surface = background,
        onSurface = text,
        surfaceVariant = dimmer,
        onSurfaceVariant = label,
        surfaceTint = primary,
        surfaceBright = secondaryBackground,
        surfaceDim = background,
        surfaceContainerLowest = secondaryBackground,
        surfaceContainerLow = inputBackground,
        surfaceContainer = if (isDark) lerp(inputBackground, inputPlaceholderBackground, 0.35f) else inputBackground,
        surfaceContainerHigh = if (isDark) lerp(inputBackground, inputPlaceholderBackground, 0.65f) else lerp(secondaryBackground, background, 0.35f),
        surfaceContainerHighest = inputPlaceholderBackground,
        outline = dim,
        outlineVariant = separator,
        error = destroy,
        onError = whiteText,
    )
}

@Composable
fun BetterRailTheme(
    themeId: String = AccentThemes.DEFAULT,
    colorSchemePreference: ColorSchemePreference = ColorSchemePreference.Automatic,
    content: @Composable () -> Unit,
) {
    val theme = AccentThemes.resolve(themeId)
    val dark = when (colorSchemePreference) {
        ColorSchemePreference.Automatic -> isSystemInDarkTheme()
        ColorSchemePreference.Light -> false
        ColorSchemePreference.Dark -> true
    }
    val assets = LocalContext.current.assets
    val colors = remember(theme, dark) {
        val base = if (dark) DarkBaseColors else LightBaseColors
        AccentThemes.definition(theme)?.let { base.withOverrides((if (dark) it.dark else it.light).colors) } ?: base
    }
    val skin = remember(theme, dark, assets) { skinFor(theme, dark, assets) }
    val colorScheme = remember(colors) { colors.toColorScheme() }

    CompositionLocalProvider(
        LocalBetterRailColors provides colors,
        LocalBetterRailSkin provides skin,
        LocalAccentThemeId provides theme,
    ) {
        MaterialExpressiveTheme(
            colorScheme = colorScheme,
            motionScheme = MotionScheme.expressive(),
            typography = BetterRailTypography,
            content = content,
        )
    }
}
