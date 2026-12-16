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
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.betterrail.R
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.isCrowded
import com.betterrail.data.time.DateFormatting
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.uppercaseInApp
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.use12HourClock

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
    onLongClick: (() -> Unit)? = null,
    previewBackground: Color? = null,
    /** The live ride is on this route's trains: the card turns green */
    isActiveRide: Boolean = false,
    /** The rider holds a Jerusalem voucher for this route: a gold card with a ticket by the departure */
    voucherLabel: String? = null,
    twelveHour: Boolean = use12HourClock(),
    /** Another station's train: the station it really leaves from, named in the departure label */
    departureStation: String? = null,
    /** Another station's train: the station it really arrives at, named in the arrival label */
    arrivalStation: String? = null,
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
    val showDashedLine = showDashedLines && !isCrowded(route, hideSlowTrains) && !twelveHour

    val shape = RoundedCornerShape(8.dp)
    val holdRipple = remember { MutableInteractionSource() }
    val background = previewBackground ?: when {
        isActiveRide -> colors.greenBackground
        voucherLabel != null -> colors.voucherBackground
        else -> colors.inputBackground
    }

    Column(
        modifier
            .fillMaxWidth()
            .heightIn(min = if (showHeader) 95.dp else 75.dp)
            .alpha(if (isPast) 0.4f else 1f)
            .pressScale(onClick, onLongClick, holdRipple = holdRipple)
            .shadow(1.dp, shape)
            .background(background, shape)
            .then(if (voucherLabel != null) Modifier.border(1.dp, colors.voucherBorder, shape) else Modifier)
            .clip(shape)
            .indication(holdRipple, ripple(color = colors.text))
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.Center,
    ) {
        if (showHeader) TrainInfoHeader(route)
        val timeSpacing = if (badgeWithChanges) 4.dp else 12.dp
        val departureColumn: @Composable () -> Unit = {
            TimeColumn(
                stringResource(if (departureStation != null) R.string.routes_departureFromStation else R.string.routes_departure),
                departureStation, DateFormatting.time(departure, twelveHour),
                departure = true, cancelled = route.isCancelled, twelveHour, voucherLabel,
            )
        }
        val middle: @Composable () -> Unit = {
            Column(Modifier.padding(horizontal = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                DefaultFontScaleAtMost {
                    Text(
                        DateFormatting.duration(route.durationMinutes, language),
                        style = skin.label(16f),
                        color = colors.text,
                        maxLines = 1,
                        autoSize = TextAutoSize.StepBased(12.sp, 16.sp),
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                RouteIndicators(route, stops, badge, isActiveRide)
            }
        }
        val arrivalColumn: @Composable () -> Unit = {
            TimeColumn(
                stringResource(if (arrivalStation != null) R.string.routes_arrivalAtStation else R.string.routes_arrival),
                arrivalStation, DateFormatting.time(arrival, twelveHour),
                departure = false, cancelled = route.isCancelled, twelveHour,
            )
        }
        if (departureStation == null && arrivalStation == null) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                departureColumn()
                DashedMiddle(showDashedLine, Modifier.weight(1f).padding(horizontal = timeSpacing), middle)
                arrivalColumn()
            }
        } else {
            StationTimesRow(timeSpacing, showDashedLine, departureColumn, middle, arrivalColumn)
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

/** [station], when set, follows [label] in the warning orange: the station another station's train really uses. */
@Composable
private fun TimeColumn(
    label: String, station: String?, time: String, departure: Boolean, cancelled: Boolean, twelveHour: Boolean, voucherLabel: String? = null,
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
    Column(horizontalAlignment = if (departure) Alignment.Start else Alignment.End) {
        Row(
            if (station != null) Modifier.overhang(alignEnd = !departure) else Modifier,
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (station == null) {
                Text(label, style = skin.label(14f, FontWeight.Medium), color = colors.dim, modifier = Modifier.padding(bottom = 0.dp))
            } else {
                val text = buildAnnotatedString {
                    append("$label ")
                    withStyle(SpanStyle(color = colors.voucherText, fontWeight = FontWeight.Medium)) { append(station) }
                }
                // Shrinks first, so the ticket of a voucher stays whole
                Text(
                    text, style = skin.label(14f, FontWeight.Medium), color = colors.dim, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
            }
            if (voucherLabel != null) TintedIcon(R.drawable.ic_station_ticket, colors.voucherText, 15.dp, contentDescription = voucherLabel)
        }
        Text(time, style = style, color = colors.text.copy(alpha = if (cancelled) 0.6f else 1f), maxLines = 1)
    }
}

/**
 * Lets a station label run past its time column toward the duration without widening the column, so the times and the
 * duration sit where they do on the other cards; [StationTimesRow] bounds how far it may run. An end-aligned label
 * (the arrival's) runs toward the start.
 */
private fun Modifier.overhang(alignEnd: Boolean): Modifier = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints.copy(minWidth = 0))
    layout(0, placeable.height) { placeable.placeRelative(if (alignEnd) -placeable.width else 0, 0) }
}

/**
 * [Row] + [DashedMiddle] for a card whose labels name a station ([overhang]): the columns keep their times' width, and
 * each label may run toward the duration until a small gap before it, then ends in an ellipsis.
 */
@Composable
private fun StationTimesRow(
    spacing: Dp,
    showDashes: Boolean,
    departure: @Composable () -> Unit,
    middle: @Composable () -> Unit,
    arrival: @Composable () -> Unit,
) {
    val dashWidth = if (BetterRailTheme.skin.timeFont?.compact == true) 20.dp else 35.dp
    Layout(
        modifier = Modifier.fillMaxWidth(),
        content = {
            departure()
            middle()
            arrival()
            if (showDashes) {
                DashedLine(Modifier)
                DashedLine(Modifier)
            }
        },
    ) { measurables, constraints ->
        val width = constraints.maxWidth
        val gap = spacing.roundToPx()
        val labelGap = 6.dp.roundToPx()
        val dashHeight = 5.dp.roundToPx()
        // The overhanging labels report no width, so these are the times'
        val departureWidth = measurables[0].maxIntrinsicWidth(Constraints.Infinity)
        val arrivalWidth = measurables[2].maxIntrinsicWidth(Constraints.Infinity)
        val between = (width - departureWidth - arrivalWidth - 2 * gap).coerceAtLeast(0)
        val center = measurables[1].measure(Constraints(maxWidth = between))
        val startOfCenter = departureWidth + gap + (between - center.width) / 2
        val endOfCenter = startOfCenter + center.width
        val start = measurables[0].measure(Constraints(maxWidth = maxOf(departureWidth, startOfCenter - labelGap)))
        val end = measurables[2].measure(Constraints(maxWidth = maxOf(arrivalWidth, width - endOfCenter - labelGap)))
        val spare = (between - center.width).coerceAtLeast(0)
        val each = if (showDashes) minOf(dashWidth.roundToPx(), spare / 2) else 0
        val dashes = measurables.drop(3).map { it.measure(Constraints.fixed(each, dashHeight)) }
        val height = maxOf(start.height, center.height, end.height)
        layout(width, height) {
            start.placeRelative(0, (height - start.height) / 2)
            center.placeRelative(startOfCenter, (height - center.height) / 2)
            end.placeRelative(width - end.width, (height - end.height) / 2)
            val dashY = (height - dashHeight) / 2
            val inner = (between - center.width) / 2
            dashes.getOrNull(0)?.placeRelative(departureWidth + gap + (inner - each) / 2, dashY)
            dashes.getOrNull(1)?.placeRelative(endOfCenter + (between - inner - center.width - each) / 2, dashY)
        }
    }
}

/**
 * The duration column between two dashed lines. The dashes give up their room first, so the
 * duration and "no changes" text never wrap (RN: the dashes' flexShrink of 100).
 */
@Composable
private fun DashedMiddle(showDashes: Boolean, modifier: Modifier, middle: @Composable () -> Unit) {
    val dashWidth = if (BetterRailTheme.skin.timeFont?.compact == true) 20.dp else 35.dp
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
        val each = if (showDashes) minOf(dashWidth.roundToPx(), spare / 2) else 0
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
        Modifier.fillMaxWidth().padding(bottom = 4.dp),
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
    Box(Modifier.fillMaxWidth().height(0.5.dp).background(colors.separator))
}

/** Stops count, delay, cancellation and the short-route / better-to-wait badge (route-indicators.tsx). */
@Composable
private fun RouteIndicators(
    route: RouteItem, stops: Int, badge: RouteBadge?, isActiveRide: Boolean,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val badgeWithChanges = badge != null && stops > 0
    val size = if (badgeWithChanges) 13f else 14f
    val delay = route.delay
    val compact = stops > 0 && (delay > 0 || skin.labelFont != null)
    val changes = @Composable {
        DefaultFontScaleAtMost {
            Text(
                changesText(stops), style = skin.label(size), color = colors.text, maxLines = 1,
                autoSize = TextAutoSize.StepBased(if (badgeWithChanges) 10.sp else (size * 0.75f).sp, size.sp),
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

