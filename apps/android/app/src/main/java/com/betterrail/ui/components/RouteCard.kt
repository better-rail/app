package com.betterrail.ui.components

import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.material3.ripple
import androidx.compose.runtime.remember
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.modifiers.TextAutoSizeLayoutScope
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.betterrail.R
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.isCrowded
import com.betterrail.data.time.DateFormatting
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.uppercaseInApp
import com.betterrail.ui.theme.BetterRailColors
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.use12HourClock

// Most single-line labels fit at full size. Only run StepBased's binary search for the
// ones that would be ellipsized, keeping the first layout of a full list inexpensive.
private data class RouteLabelSize(val min: TextUnit, val max: TextUnit) : TextAutoSize {
    private val smaller = TextAutoSize.StepBased(min, max)

    override fun TextAutoSizeLayoutScope.getFontSize(constraints: Constraints, text: AnnotatedString): TextUnit {
        val layout = performLayout(constraints, text, max)
        if (layout.lineCount == 0 || !layout.isLineEllipsized(0)) return max
        return with(smaller) { getFontSize(constraints, text) }
    }
}

private val durationSize = RouteLabelSize(12.sp, 16.sp)
private val changesSize = RouteLabelSize(10.5.sp, 14.sp)
private val compactChangesSize = RouteLabelSize(10.sp, 13.sp)

@Composable
fun changesText(changes: Int): String = when (changes) {
    0 -> stringResource(R.string.routes_noChange)
    1 -> stringResource(R.string.routes_oneChange)
    else -> "$changes ${stringResource(R.string.routes_changes)}"
}

/** A route in the list: departure and arrival times, the duration, and its delay / changes / short-route badges. */
@Composable
fun RouteCard(
    route: RouteItem,
    showHeader: Boolean,
    hideSlowTrains: Boolean,
    isPast: Boolean,
    onClick: (() -> Unit)?,
    modifier: Modifier = Modifier,
    /** The delay on the card. The list passes the one at the rider's next stop ([com.betterrail.data.ride.currentDelay]) */
    delay: Int = route.delay,
    onLongClick: (() -> Unit)? = null,
    previewBackground: Color? = null,
    /** The live ride is on this route's trains: the card turns green */
    isActiveRide: Boolean = false,
    /** The rider holds a Jerusalem voucher for this route: a gold card with a ticket by the departure */
    voucherLabel: String? = null,
    twelveHour: Boolean = use12HourClock(),
    /** Rendered as a flush row inside an alternative-station run card rather than a standalone shadowed card */
    grouped: Boolean = false,
    /** False when another card on the list has no room for them ([com.betterrail.data.routes.showsDashedLines]) */
    showDashedLines: Boolean = true,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val language = currentLanguage()
    val stops = route.trains.size - 1
    val departure = route.trains.first().departureTime
    val arrival = route.trains.last().arrivalTime
    val badge = when {
        route.overtakenBy != null -> RouteBadge.Wait
        route.isMuchShorter && !route.isMuchLonger && !hideSlowTrains -> RouteBadge.Short
        else -> null
    }
    val badgeWithChanges = !route.isCancelled && badge != null && stops > 0
    // "12:08 PM" needs the room the dashed lines take at the default font size
    val showDashedLine = showDashedLines && !isCrowded(route, hideSlowTrains, delay) && !twelveHour

    val shape = if (grouped) RectangleShape else RoundedCornerShape(8.dp)
    val holdRipple = remember { MutableInteractionSource() }
    val background = previewBackground ?: when {
        isActiveRide -> colors.greenBackground
        voucherLabel != null -> colors.voucherBackground
        grouped -> alternativeRowSurface(colors)
        else -> colors.inputBackground
    }

    Column(
        modifier
            .fillMaxWidth()
            .heightIn(min = if (showHeader) 95.dp else 75.dp)
            .then(if (!grouped) Modifier.alpha(if (isPast) 0.4f else 1f) else Modifier)
            .pressScale(onClick, onLongClick, holdRipple = holdRipple)
            .then(if (!grouped) Modifier.shadow(1.dp, shape) else Modifier)
            .background(background, shape)
            .then(if (voucherLabel != null && !grouped) Modifier.border(1.dp, colors.voucherBorder, shape) else Modifier)
            .clip(shape)
            .indication(holdRipple, ripple(color = colors.text))
            .padding(horizontal = if (grouped) 18.dp else 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.Center,
    ) {
        val contentModifier = if (grouped && isPast) Modifier.alpha(0.4f) else Modifier
        Column(contentModifier) {
            if (showHeader) TrainInfoHeader(route)
            val timeSpacing = if (badgeWithChanges) 4.dp else 12.dp
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                TimeColumn(
                    stringResource(R.string.routes_departure),
                    DateFormatting.time(departure, twelveHour),
                    departure = true, cancelled = route.isCancelled, twelveHour, voucherLabel, trimBottom = showHeader,
                )
                DashedMiddle(showDashedLine, Modifier.weight(1f).padding(horizontal = timeSpacing)) {
                    Column(Modifier.padding(horizontal = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        DefaultFontScaleAtMost {
                            Text(
                                DateFormatting.duration(route.durationMinutes, language),
                                style = skin.label(16f),
                                color = colors.text,
                                maxLines = 1,
                                autoSize = durationSize,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        RouteIndicators(route, delay, stops, badge, isActiveRide)
                    }
                }
                TimeColumn(
                    stringResource(R.string.routes_arrival),
                    DateFormatting.time(arrival, twelveHour),
                    departure = false, cancelled = route.isCancelled, twelveHour, trimBottom = showHeader,
                )
            }
        }
    }
}

private enum class RouteBadge { Short, Wait }

/**
 * The duration and changes keep to the default font size at most, then shrink to 75% before they cut off: on a narrow
 * phone or with a larger font, "1 hour 36 minutes" otherwise ends at "minut…" (iOS caps them at Dynamic Type's
 * `.large` with a 0.75 minimum scale).
 */
@Composable
private fun DefaultFontScaleAtMost(content: @Composable () -> Unit) {
    val density = LocalDensity.current
    if (density.fontScale <= 1f) return content()
    CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale = 1f), content = content)
}

/**
 * Leaves some of the empty room under the digits (their line box is taller than they are) out of the layout, so the
 * train info header's card gets even gaps around the hairline and at the bottom without growing.
 */
private fun Modifier.trimBottom(amount: Dp) = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints)
    layout(placeable.width, (placeable.height - amount.roundToPx()).coerceAtLeast(0)) { placeable.place(0, 0) }
}

@Composable
private fun TimeColumn(
    label: String, time: String, departure: Boolean, cancelled: Boolean, twelveHour: Boolean, voucherLabel: String? = null,
    trimBottom: Boolean = false,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val timeFont = skin.timeFont
    val base = if (timeFont != null) {
        TextStyle(fontFamily = timeFont.family, fontSize = timeFont.size.sp, letterSpacing = timeFont.letterSpacing.sp)
    } else {
        TextStyle(fontFamily = com.betterrail.ui.theme.Heebo, fontWeight = FontWeight.Bold, fontSize = 24.sp)
    }
    val style = base.copy(
        fontSize = if (twelveHour) 20.sp else base.fontSize,
        lineHeight = if (twelveHour) 29.sp else 35.sp,
        textDecoration = if (cancelled) TextDecoration.LineThrough else null,
    )
    Column(
        if (trimBottom) Modifier.trimBottom(4.dp) else Modifier,
        horizontalAlignment = if (departure) Alignment.Start else Alignment.End,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(label, style = skin.label(14f, FontWeight.Medium), color = colors.dim, modifier = Modifier.padding(bottom = 0.dp))
            if (voucherLabel != null) TintedIcon(R.drawable.ic_station_ticket, colors.voucherText, 15.dp, contentDescription = voucherLabel)
        }
        Text(time, style = style, color = colors.text.copy(alpha = if (cancelled) 0.6f else 1f), maxLines = 1)
    }
}

/**
 * The duration column between two dashed lines. The dashes give up their room first, so the
 * duration and "no changes" text never wrap (RN: the dashes' flexShrink of 100). They shrink down to three dashes
 * (all of the compact ones' two), then go: a single dash squeezed next to a long duration looks like a stray hyphen.
 */
@Composable
private fun DashedMiddle(showDashes: Boolean, modifier: Modifier, middle: @Composable () -> Unit) {
    val dashWidth = if (BetterRailTheme.skin.timeFont?.compact == true) 20.dp else 35.dp
    val minDashWidth = minOf(25.dp, dashWidth)
    Layout(
        modifier = modifier,
        content = {
            middle()
            if (showDashes) {
                DashedLine(Modifier)
                DashedLine(Modifier)
            }
        },
    ) { measurables, constraints ->
        val loose = constraints.copy(minWidth = 0)
        val center = measurables[0].measure(loose)
        val spare = (constraints.maxWidth - center.width).coerceAtLeast(0)
        val fits = minOf(dashWidth.roundToPx(), spare / 2)
        val each = if (showDashes && fits >= minDashWidth.roundToPx()) fits else 0
        val dashes = measurables.drop(1).map { it.measure(Constraints.fixed(each, 5.dp.roundToPx())) }
        val width = constraints.maxWidth
        layout(width, center.height) {
            val startOfCenter = (width - center.width) / 2
            center.placeRelative(startOfCenter, 0)
            dashes.getOrNull(0)?.placeRelative((startOfCenter - each) / 2, (center.height - 5.dp.roundToPx()) / 2)
            dashes.getOrNull(1)?.placeRelative(startOfCenter + center.width + (width - startOfCenter - center.width - each) / 2, (center.height - 5.dp.roundToPx()) / 2)
        }
    }
}

@Composable
private fun DashedLine(modifier: Modifier) {
    val color = BetterRailTheme.colors.dim
    Canvas(modifier) {
        drawLine(
            color = color,
            start = Offset(0f, size.height / 2),
            end = Offset(size.width, size.height / 2),
            // The RN SVG draws a 4dp stroke on its top edge, so half of it shows
            strokeWidth = 2.dp.toPx(),
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 5.dp.toPx())),
        )
    }
}

@Composable
private fun TrainInfoHeader(route: RouteItem) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val train = route.trains.first()
    val changed = if (train.originPlatformChanged) colors.destroy else colors.text
    Row(
        Modifier.fillMaxWidth().padding(bottom = 6.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Platform 0 is one the railway hasn't assigned (yet, or at all at some stations): a dimmed dash keeps the header's shape
        val platformKnown = train.originPlatform > 0
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.routeDetails_platform).uppercaseInApp(), style = skin.label(11f, FontWeight.SemiBold), color = if (train.originPlatformChanged) colors.destroy else colors.dim, letterSpacing = 0.5.sp)
            Text(
                if (platformKnown) " ${train.originPlatform}" else " —",
                style = skin.label(12f, FontWeight.Bold),
                color = if (platformKnown) changed else colors.dim,
            )
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.routeDetails_trainNo).uppercaseInApp(), style = skin.label(11f, FontWeight.SemiBold), color = colors.dim, letterSpacing = 0.5.sp)
            Text(" ${train.trainNumber}", style = skin.label(12f, FontWeight.Bold), color = colors.text)
        }
    }
    Box(Modifier.padding(bottom = 3.dp).fillMaxWidth().height(0.5.dp).background(colors.separator))
}

/** Stops count, delay, cancellation and the short-route / better-to-wait badge (route-indicators.tsx). */
@Composable
private fun RouteIndicators(
    route: RouteItem, delay: Int, stops: Int, badge: RouteBadge?, isActiveRide: Boolean,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val badgeWithChanges = badge != null && stops > 0
    val size = if (badgeWithChanges) 13f else 14f
    val compact = stops > 0 && (delay > 0 || skin.labelFont != null)
    val changes = @Composable {
        DefaultFontScaleAtMost {
            Text(
                changesText(stops), style = skin.label(size), color = colors.text, maxLines = 1,
                autoSize = if (badgeWithChanges) compactChangesSize else changesSize,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
    when {
        route.isCancelled -> DelayBadge(text = stringResource(R.string.routes_cancelled))
        badge == null && delay <= 0 -> changes()
        badge == null && stops == 0 -> DelayBadge(text = "$delay ${stringResource(R.string.routes_delayTime)}")
        badge != null && stops > 0 -> TransferWithBadge(
            delay = delay,
            changes = changes,
            badge = { RouteBadgeLabel(badge, size, compact, isActiveRide) },
        )
        else -> Row(
            Modifier.padding(top = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                if (delay > 0) DelayBadge(text = "+$delay")
                if (badge != null) RouteBadgeLabel(badge, size, compact, isActiveRide)
            }
            if (stops > 0) changes()
        }
    }
}

/** Keep a delay beside the transfer count. Without a delay the badge can share that line if it fits. */
@Composable
private fun TransferWithBadge(delay: Int, changes: @Composable () -> Unit, badge: @Composable () -> Unit) {
    Layout(content = {
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
            if (delay > 0) DelayBadge(text = "+$delay")
            changes()
        }
        badge()
    }) { (transfer, label), constraints ->
        val info = transfer.measure(constraints)
        val tag = label.measure(constraints)
        val gap = 8.dp.roundToPx()
        val inlineWidth = tag.width + gap + info.width
        if (delay > 0 || inlineWidth > constraints.maxWidth) {
            val width = maxOf(info.width, tag.width)
            val top = info.height + 1.dp.roundToPx()
            layout(width, top + tag.height) {
                info.placeRelative((width - info.width) / 2, 0)
                tag.placeRelative((width - tag.width) / 2, top)
            }
        } else {
            val top = 6.dp.roundToPx()
            val height = maxOf(info.height, tag.height)
            layout(inlineWidth, top + height) {
                tag.placeRelative(0, top + (height - tag.height) / 2)
                info.placeRelative(tag.width + gap, top + (height - info.height) / 2)
            }
        }
    }
}

@Composable
private fun RouteBadgeLabel(badge: RouteBadge, size: Float, compact: Boolean, isActiveRide: Boolean) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val label = when {
        badge == RouteBadge.Wait -> R.string.routes_betterToWait
        compact -> R.string.routes_shortRouteCompact
        else -> R.string.routes_shortRoute
    }
    val foreground = when {
        badge == RouteBadge.Short -> colors.greenText
        colors.isDark -> Color(0xFFF5C46B)
        else -> Color(0xFF9A5B00)
    }
    val background = when {
        badge == RouteBadge.Wait -> if (colors.isDark) Color(0xFF5A4523) else Color(0xFFFFF1D6)
        isActiveRide -> colors.contrastedGreenBackground
        else -> colors.greenBackground
    }
    Text(
        stringResource(label),
        style = skin.label(size),
        color = foreground,
        maxLines = 1,
        autoSize = TextAutoSize.StepBased(10.sp, size.sp),
        modifier = Modifier.background(background, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 1.dp),
    )
}

/** Delay ("5 min late" / "+5") and cancellation badges, red unless the theme has its own delay color. */
@Composable
fun DelayBadge(text: String, modifier: Modifier = Modifier) {
    val colors = BetterRailTheme.colors
    val background = BetterRailTheme.skin.delay ?: if (colors.isDark) Color(0xFFB22E4D) else Color(0xFFEE6958)
    Text(
        text,
        style = BetterRailTheme.skin.label(14f, FontWeight.Bold),
        color = colors.whiteText,
        maxLines = 1,
        modifier = modifier.background(background, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 1.dp),
    )
}

/**
 * An alternative-station run's train surface: the theme's card color warmed by the frame's orange, lighter than a
 * voucher's gold. Default theme: #FFF8EE light, #3B352D dark (iOS `AlternativeRunStyle.rowBackground`).
 */
fun alternativeRowSurface(colors: BetterRailColors): Color =
    mixSrgb(colors.inputBackground, colors.voucherBorder, if (colors.isDark) 0.16f else 0.08f)

/** The hairline between a run's trains, a deeper mix so it still reads on the warm surface: #FDD089 / #604B2A. */
fun alternativeRowDivider(colors: BetterRailColors): Color = mixSrgb(colors.inputBackground, colors.voucherBorder, 0.55f)

// Plain sRGB mixing, unlike Compose's Oklab `lerp`, so the tint matches iOS and the web's `color-mix(in srgb, …)`
private fun mixSrgb(from: Color, to: Color, amount: Float): Color = Color(
    red = from.red + (to.red - from.red) * amount,
    green = from.green + (to.green - from.green) * amount,
    blue = from.blue + (to.blue - from.blue) * amount,
)
