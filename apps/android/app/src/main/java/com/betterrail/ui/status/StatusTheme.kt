package com.betterrail.ui.status

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.StationStatusKind
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.ResolvedFont

// Status colours (RN screens/service-status/service-status-theme.ts). The fills are for dots, bands and tints; text in
// a level's colour takes its ink, tuned until small text reads at 4.5:1 on both light and dark tonal cards.

private class Pair2(val light: Color, val dark: Color) {
    fun pick(dark: Boolean) = if (dark) this.dark else light
}

private val levelColors = mapOf(
    ServiceStatusLevel.GoodService to Pair2(Color(0xFF2E9E4F), Color(0xFF4CD964)),
    ServiceStatusLevel.MinorDelays to Pair2(Color(0xFFD48A00), Color(0xFFFFB020)),
    ServiceStatusLevel.SevereDelays to Pair2(Color(0xFFD93A2F), Color(0xFFFF5A4F)),
    ServiceStatusLevel.PartSuspended to Pair2(Color(0xFFC2185B), Color(0xFFFF6B9A)),
    ServiceStatusLevel.Suspended to Pair2(Color(0xFF7B1FA2), Color(0xFFC77DFF)),
    ServiceStatusLevel.NoService to Pair2(Color(0xFF8E8E93), Color(0xFF98989F)),
    ServiceStatusLevel.Unknown to Pair2(Color(0xFF8E8E93), Color(0xFF98989F)),
)

private val levelInks = mapOf(
    ServiceStatusLevel.GoodService to Pair2(Color(0xFF1B7F3A), Color(0xFF4CD964)),
    ServiceStatusLevel.MinorDelays to Pair2(Color(0xFF9C6300), Color(0xFFFFB020)),
    ServiceStatusLevel.SevereDelays to Pair2(Color(0xFFC8362B), Color(0xFFFF6E64)),
    ServiceStatusLevel.PartSuspended to Pair2(Color(0xFFC2185B), Color(0xFFFF6B9A)),
    ServiceStatusLevel.Suspended to Pair2(Color(0xFF7B1FA2), Color(0xFFC77DFF)),
    ServiceStatusLevel.NoService to Pair2(Color(0xFF6E6E73), Color(0xFF98989F)),
    ServiceStatusLevel.Unknown to Pair2(Color(0xFF6E6E73), Color(0xFF98989F)),
)

private val planned = Pair2(Color(0xFF3F51B5), Color(0xFF8C9EFF))

private fun StationStatusKind.level(): ServiceStatusLevel? = when (this) {
    StationStatusKind.Good -> ServiceStatusLevel.GoodService
    StationStatusKind.Delays -> ServiceStatusLevel.MinorDelays
    StationStatusKind.Cancellations -> ServiceStatusLevel.SevereDelays
    StationStatusKind.Planned -> null
    StationStatusKind.NoService, StationStatusKind.Closed -> ServiceStatusLevel.NoService
    StationStatusKind.Unknown -> ServiceStatusLevel.Unknown
}

fun statusLevelColor(level: ServiceStatusLevel, dark: Boolean): Color = levelColors.getValue(level).pick(dark)

fun statusLevelInk(level: ServiceStatusLevel, dark: Boolean): Color = levelInks.getValue(level).pick(dark)

/** The station card's colours: green, orange, red, a colour of its own for planned works, and grey. */
fun stationKindColor(kind: StationStatusKind?, dark: Boolean): Color =
    kind?.level()?.let { statusLevelColor(it, dark) } ?: if (kind == StationStatusKind.Planned) planned.pick(dark) else statusLevelColor(ServiceStatusLevel.Unknown, dark)

fun stationKindInk(kind: StationStatusKind?, dark: Boolean): Color =
    kind?.level()?.let { statusLevelInk(it, dark) } ?: if (kind == StationStatusKind.Planned) planned.pick(dark) else statusLevelInk(ServiceStatusLevel.Unknown, dark)

@Composable
@ReadOnlyComposable
fun levelColor(level: ServiceStatusLevel): Color = statusLevelColor(level, BetterRailTheme.colors.isDark)

@Composable
@ReadOnlyComposable
fun levelInk(level: ServiceStatusLevel): Color = statusLevelInk(level, BetterRailTheme.colors.isDark)

/** A "#RRGGBB" colour from the catalogue or the server; grey for anything else. */
fun parseHex(hex: String?): Color {
    val digits = hex?.removePrefix("#") ?: return Color(0xFF8E8E93)
    val value = digits.toLongOrNull(16) ?: return Color(0xFF8E8E93)
    return when (digits.length) {
        6 -> Color(0xFF000000 or value)
        8 -> Color(value)
        else -> Color(0xFF8E8E93)
    }
}

/** Text colour that reads on a line's badge or band colour. */
fun contrastText(color: Color): Color {
    val luminance = 0.2126f * color.red + 0.7152f * color.green + 0.0722f * color.blue
    return if (luminance > 0.6f) Color(0xFF1D1D1F) else Color.White
}

/** A colour as a translucent wash behind text in that colour. */
fun Color.tinted(alpha: Float = 0.16f): Color = copy(alpha = alpha)

// --- Material 3 Expressive surface, shape & typography helpers for the status screens ----------------------

internal val StatusHeroShape = RoundedCornerShape(24.dp)
internal val StatusCardShape = RoundedCornerShape(20.dp)
internal val StatusInsetShape = RoundedCornerShape(14.dp)
internal val StatusGroupOuterRadius: Dp = 20.dp
internal val StatusGroupInnerRadius: Dp = 6.dp

/** Expressive segmented list item corners: large outer corners, tight inner corners with a 2dp surface gap. */
internal fun statusGroupedItemShape(index: Int, count: Int): Shape {
    val top = if (index == 0) StatusGroupOuterRadius else StatusGroupInnerRadius
    val bottom = if (index == count - 1) StatusGroupOuterRadius else StatusGroupInnerRadius
    return RoundedCornerShape(topStart = top, topEnd = top, bottomStart = bottom, bottomEnd = bottom)
}

/** Primary elevated card surface mapped from M3 tonal roles (crisp white in light mode, elevated dark grey in dark mode). */
@Composable
@ReadOnlyComposable
internal fun statusCardContainer(): Color = MaterialTheme.colorScheme.surfaceContainerLow

/** Subtle nested container inside a card (soft canvas tint in light mode, higher tonal surface in dark mode). */
@Composable
@ReadOnlyComposable
internal fun statusInsetContainer(): Color =
    if (BetterRailTheme.colors.isDark) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.surface

/** Highest tonal surface for compact badges, train number pills, and circular icon wells. */
@Composable
@ReadOnlyComposable
internal fun statusPillContainer(): Color = MaterialTheme.colorScheme.surfaceContainerHighest

/** Tonal hero container softly tinted toward a status level's colour while keeping high text contrast. */
@Composable
@ReadOnlyComposable
internal fun statusHeroContainer(level: ServiceStatusLevel): Color {
    val dark = BetterRailTheme.colors.isDark
    return lerp(statusCardContainer(), levelColor(level), if (dark) 0.11f else 0.07f)
}

/** Delicate border for status-tinted hero and alert cards. */
@Composable
@ReadOnlyComposable
internal fun statusAccentBorder(color: Color): Color =
    color.copy(alpha = if (BetterRailTheme.colors.isDark) 0.28f else 0.20f)

/** Preserves a city theme's custom typeface on top of the Material 3 type scale. */
internal fun TextStyle.withSkin(font: ResolvedFont?): TextStyle =
    if (font != null) copy(fontFamily = font.family, fontWeight = FontWeight.Normal, fontSize = fontSize * font.scale) else this
