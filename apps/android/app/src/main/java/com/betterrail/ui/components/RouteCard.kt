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
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.layout.Layout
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
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val language = currentLanguage()
    val stops = route.trains.size - 1
    val departure = route.trains.first().departureTime
    val arrival = route.trains.last().arrivalTime
    val isOvertaken = route.overtakenBy != null
    val showRouteBadge = isOvertaken || (route.isMuchShorter && !route.isMuchLonger && !hideSlowTrains)
    val crowded = !route.isCancelled && listOf(showRouteBadge, route.delay > 0, stops > 0).count { it } > 1
    // "12:08 PM" needs the room the dashed lines take at the default font size
    val showDashedLine = !crowded && !twelveHour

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
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            TimeColumn(stringResource(R.string.routes_departure), DateFormatting.time(departure, twelveHour), departure = true, cancelled = route.isCancelled, twelveHour, voucherLabel)
            DashedMiddle(showDashedLine, Modifier.weight(1f)) {
                Column(Modifier.padding(horizontal = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        DateFormatting.duration(route.durationMinutes, language),
                        style = skin.label(16f),
                        color = colors.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    RouteIndicators(route, stops, hideSlowTrains, isActiveRide)
                }
            }
            TimeColumn(stringResource(R.string.routes_arrival), DateFormatting.time(arrival, twelveHour), departure = false, cancelled = route.isCancelled, twelveHour)
        }
    }
}

@Composable
private fun TimeColumn(label: String, time: String, departure: Boolean, cancelled: Boolean, twelveHour: Boolean, voucherLabel: String? = null) {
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
        horizontalAlignment = if (departure) Alignment.Start else Alignment.End,
        modifier = Modifier.padding(start = if (departure) 0.dp else 12.dp, end = if (departure) 12.dp else 0.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(label, style = skin.label(14f, FontWeight.Medium), color = colors.dim, modifier = Modifier.padding(bottom = 0.dp))
            if (voucherLabel != null) TintedIcon(R.drawable.ic_station_ticket, colors.voucherText, 15.dp, contentDescription = voucherLabel)
        }
        Text(time, style = style, color = colors.text.copy(alpha = if (cancelled) 0.6f else 1f), maxLines = 1)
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
private fun RouteIndicators(route: RouteItem, stops: Int, hideShortRouteBadge: Boolean, isActiveRide: Boolean) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val textColor = colors.text
    val stopsText = changesText(stops)
    if (route.isCancelled) {
        DelayBadge(text = stringResource(R.string.routes_cancelled))
        return
    }
    val badge = when {
        route.overtakenBy != null -> "wait"
        route.isMuchShorter && !route.isMuchLonger && !hideShortRouteBadge -> "short"
        else -> null
    }
    if (badge == null && route.delay <= 0) {
        Text(stopsText, style = skin.label(14f), color = textColor, maxLines = 1, overflow = TextOverflow.Ellipsis)
        return
    }
    if (badge == null && stops == 0) {
        DelayBadge(text = "${route.delay} ${stringResource(R.string.routes_delayTime)}")
        return
    }
    val crowded = badge == "short" && stops > 0 && (route.delay > 0 || skin.labelFont != null)
    Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
            if (route.delay > 0) DelayBadge(text = "+${route.delay}")
            if (badge == "short") {
                Text(
                    stringResource(if (crowded) R.string.routes_shortRouteCompact else R.string.routes_shortRoute),
                    style = skin.label(14f),
                    color = colors.greenText,
                    maxLines = 1,
                    modifier = Modifier
                        .background(if (isActiveRide) colors.contrastedGreenBackground else colors.greenBackground, RoundedCornerShape(6.dp))
                        .padding(horizontal = 8.dp, vertical = 1.dp),
                )
            }
            if (badge == "wait") {
                Text(
                    stringResource(R.string.routes_betterToWait),
                    style = skin.label(14f),
                    color = if (colors.isDark) Color(0xFFF5C46B) else Color(0xFF9A5B00),
                    maxLines = 1,
                    modifier = Modifier
                        .background(if (colors.isDark) Color(0xFF5A4523) else Color(0xFFFFF1D6), RoundedCornerShape(6.dp))
                        .padding(horizontal = 8.dp, vertical = 1.dp),
                )
            }
        }
        if (stops > 0) Text(stopsText, style = skin.label(14f), color = textColor, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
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

