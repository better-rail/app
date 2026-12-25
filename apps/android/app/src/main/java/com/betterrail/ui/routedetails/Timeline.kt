package com.betterrail.ui.routedetails

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.animation.animateColor
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.runtime.State
import androidx.compose.ui.draw.drawBehind
import com.betterrail.R
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.Icon
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import com.betterrail.data.ride.LineState
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.Heebo
import com.betterrail.ui.theme.RouteLineColors

/** A line segment's color for its ride state (use-route-colors.tsx); color changes animate as RN's color toggler does. */
@Composable
private fun lineColor(state: LineState): State<Color> {
    val colors = BetterRailTheme.colors
    val target = when (state) {
        // Themes with their own colors tint the idle line; passed and in progress keep their ride colors
        LineState.Idle -> if (colors.hasOwnColors) colors.primary.copy(alpha = 0x73 / 255f) else RouteLineColors.idleLine(colors.isDark)
        LineState.Passed -> RouteLineColors.passedLine(colors.isDark)
        LineState.InProgress -> RouteLineColors.inProgressLine(colors.isDark)
        LineState.Hidden -> Color.Transparent
    }
    return animateColorAsState(target, label = "line")
}

/** A State, read while drawing: the flashing stop then redraws each frame without recomposing. */
@Composable
private fun circleColor(state: LineState): State<Color> {
    val colors = BetterRailTheme.colors
    val target = when (state) {
        LineState.Idle, LineState.Hidden -> if (colors.hasOwnColors) colors.background else RouteLineColors.idleCircle(colors.isDark)
        LineState.Passed -> RouteLineColors.passedCircle(colors.isDark)
        LineState.InProgress -> RouteLineColors.inProgressCircle
    }
    val animated = animateColorAsState(target, label = "circle")
    if (state != LineState.InProgress) return animated
    // The stop the train is heading to flashes (use-ride-progress-animation.tsx)
    val (base, flash) = RouteLineColors.flash(colors.isDark)
    return rememberInfiniteTransition(label = "flash").animateColor(
        initialValue = base,
        targetValue = flash,
        animationSpec = infiniteRepeatable(tween(2000), RepeatMode.Reverse),
        label = "flashColor",
    )
}

/** A boarding / alighting station: time, platform, train number and last stop (route-station-card.tsx). */
@Composable
fun RouteStationRow(
    stationName: String,
    time: String,
    platform: Int,
    platformChanged: Boolean,
    delayedTime: String? = null,
    trainNumber: Int? = null,
    lastStop: String? = null,
    lastStopChanged: Boolean = false,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val subheadingSize = if (skin.subheadingFont != null) 19f else 17f
    val detailSize = if (skin.subheadingFont != null) 13f else 14f
    val timeFont = skin.timeFont
    val timeStyle = (if (timeFont != null) {
        TextStyle(fontFamily = timeFont.family, fontSize = (timeFont.size * 0.75f).sp, letterSpacing = timeFont.letterSpacing.sp)
    } else {
        TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, fontSize = 18.sp)
    }).copy(color = colors.text)
    Row(
        Modifier.fillMaxWidth().background(colors.secondaryBackground).padding(top = 12.dp, bottom = 12.dp, start = 32.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(0.4f), horizontalAlignment = Alignment.End) {
            if (delayedTime != null) {
                Text(time, style = timeStyle.copy(fontSize = 12.sp, textDecoration = TextDecoration.LineThrough), modifier = Modifier.alpha(0.6f).padding(end = 16.dp), maxLines = 1)
                Text(delayedTime, style = timeStyle, modifier = Modifier.padding(end = 16.dp), maxLines = 1)
            } else {
                Text(time, style = timeStyle, modifier = Modifier.widthIn(min = 52.dp).padding(end = 16.dp), maxLines = 1)
            }
        }
        // The icon's own grey for the system look; themes with their own colors tint it
        TintedIcon(R.drawable.ic_railway_station, if (colors.hasOwnColors) colors.primary else Color(0xFF555555), 42.5.dp)
        Column(Modifier.weight(1f).padding(start = 16.dp)) {
            Text(stationName, style = skin.subheading(subheadingSize), color = colors.text, modifier = Modifier.padding(end = 12.dp, bottom = if (skin.subheadingFont != null) 3.dp else 0.dp))
            val platformText = if (platform == 0) stringResource(R.string.routeDetails_noPlatformSet) else "${stringResource(R.string.routeDetails_platform)} $platform"
            val trainNo = stringResource(R.string.routeDetails_trainNo)
            Text(
                buildAnnotatedString {
                    if (platformChanged) withStyle(SpanStyle(color = colors.destroy, fontWeight = FontWeight.Bold)) { append(platformText) } else append(platformText)
                    if (trainNumber != null) append(" · $trainNo $trainNumber")
                },
                style = skin.label(detailSize),
                color = colors.text,
            )
            if (trainNumber != null && lastStop != null) {
                Text(
                    buildAnnotatedString {
                        append("${stringResource(R.string.routeDetails_lastStop)}: ")
                        if (lastStopChanged) withStyle(SpanStyle(color = colors.destroy, fontWeight = FontWeight.Bold)) { append(lastStop) } else append(lastStop)
                    },
                    style = skin.label(detailSize),
                    color = colors.label,
                )
            }
        }
    }
}

/** A passing stop on the timeline: time, the line with its circle, and the station name (route-stop-card.tsx). */
@Composable
fun RouteStopRow(
    stationName: String,
    time: String,
    delayedTime: String?,
    top: LineState = LineState.Idle,
    bottom: LineState = LineState.Idle,
    outsideJourney: Boolean = false,
    cancelled: Boolean = false,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val timeFont = skin.timeFont
    val baseTime = if (timeFont != null) {
        TextStyle(fontFamily = timeFont.family, fontSize = (timeFont.size * 0.65f).sp, letterSpacing = timeFont.letterSpacing.sp, color = colors.label)
    } else {
        TextStyle(fontFamily = Heebo, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, color = colors.text)
    }
    val dimmed = if (outsideJourney) baseTime.copy(color = colors.dim) else baseTime
    Row(Modifier.fillMaxWidth().alpha(if (outsideJourney) 0.7f else 1f), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(0.265f), horizontalAlignment = Alignment.End) {
            Text(
                time,
                style = if (delayedTime != null) dimmed.copy(fontSize = 12.sp, textDecoration = TextDecoration.LineThrough) else dimmed.copy(textDecoration = if (cancelled) TextDecoration.LineThrough else null),
                modifier = Modifier.alpha(if (delayedTime != null || cancelled) 0.5f else 1f),
            )
            if (delayedTime != null) Text(delayedTime, style = dimmed)
        }
        StopMarker(top, bottom, Modifier.weight(0.2f))
        // RN `right: 15` swaps sides in RTL, so the name always shifts toward the line
        Box(Modifier.weight(0.55f).offset(x = (-15).dp)) {
            Text(
                stationName,
                style = skin.stopName(15f).copy(textDecoration = if (cancelled) TextDecoration.LineThrough else null),
                color = if (outsideJourney) colors.dim else colors.text,
                modifier = Modifier.padding(start = 12.dp).alpha(if (cancelled) 0.5f else 1f),
            )
        }
    }
}

/** The line segments and the station circle, drawn on one canvas so the timeline joins up seamlessly. */
@Composable
private fun StopMarker(top: LineState, bottom: LineState, modifier: Modifier) {
    val topLine = lineColor(top)
    val bottomLine = lineColor(bottom)
    // The circle takes the top segment's state: the leg that reaches it
    val circleState = if (top == LineState.Hidden) LineState.Idle else top
    val ring = lineColor(circleState)
    val fill = circleColor(circleState)
    val scale = LocalDensity.current.fontScale
    Box(modifier, contentAlignment = Alignment.Center) {
        Canvas(Modifier.width(30.dp).height((18 * scale * 2 + 30).dp)) {
            val lineWidth = 4.dp.toPx()
            val segment = 18.dp.toPx() * scale
            val radius = 15.dp.toPx()
            val cx = size.width / 2
            if (top != LineState.Hidden) drawLine(topLine.value, Offset(cx, 0f), Offset(cx, segment), lineWidth)
            if (bottom != LineState.Hidden) drawLine(bottomLine.value, Offset(cx, segment + radius * 2), Offset(cx, size.height), lineWidth)
            val center = Offset(cx, segment + radius)
            val stroke = 3.5.dp.toPx()
            drawCircle(fill.value, radius - stroke / 2, center)
            drawCircle(ring.value, radius - stroke / 2, center, style = Stroke(stroke))
        }
    }
}

/**
 * The fold under the station the rider leaves at, where the train's run goes on: the line fades out beside how many stops there
 * are, and a tap opens them in place. It stays by the station when open, to close them again.
 */
@Composable
fun LaterStopsToggle(count: Int, expanded: Boolean, modifier: Modifier = Modifier, onToggle: () -> Unit) {
    val colors = BetterRailTheme.colors
    val line = lineColor(LineState.Idle)
    val open = animateFloatAsState(if (expanded) 1f else 0f, label = "fold")
    val state = stringResource(if (expanded) R.string.buses_expanded else R.string.buses_collapsed)
    // The stop rows' columns, with no time.
    Row(
        modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onToggle)
            .semantics { stateDescription = state }
            .heightIn(min = 48.dp)
            .height(IntrinsicSize.Min),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Spacer(Modifier.weight(0.265f))
        // Folded, the line leaves the station's row and breaks into fading dots; open, it runs on to the stops
        Canvas(Modifier.weight(0.2f).fillMaxHeight()) {
            val width = 4.dp.toPx()
            val cx = size.width / 2
            val solid = line.value
            drawLine(solid.copy(alpha = solid.alpha * 0.7f * open.value), Offset(cx, 0f), Offset(cx, size.height), width)
            val folded = 1f - open.value
            listOf(0.35f, 0.6f, 0.85f).forEachIndexed { i, alpha ->
                drawCircle(solid.copy(alpha = solid.alpha * alpha * folded), width / 2, Offset(cx, size.height - width * (2f + i * 2f)))
            }
            drawLine(solid.copy(alpha = solid.alpha * folded), Offset(cx, 0f), Offset(cx, size.height - width * 7.5f), width)
        }
        Row(Modifier.weight(0.55f).offset(x = (-15).dp).padding(start = 12.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                pluralStringResource(R.plurals.routeDetails_laterStops, count, count),
                style = BetterRailTheme.skin.label(13f),
                color = colors.label,
                modifier = Modifier.weight(1f, fill = false),
            )
            Icon(
                Icons.Filled.KeyboardArrowDown,
                contentDescription = null,
                tint = colors.label,
                modifier = Modifier.padding(start = 2.dp).size(16.dp).rotate(180f * open.value),
            )
        }
    }
}

/**
 * The gap above the station the rider boards a train at: the line fades out in it, or runs on to the train's earlier stops once
 * they're in view. A pull at the top of the timeline reveals them; TalkBack, which can't pull, gets [onToggle].
 */
@Composable
fun EarlierStopsHint(count: Int, showsStops: Boolean, onToggle: () -> Unit) {
    val line = lineColor(LineState.Idle)
    val open = animateFloatAsState(if (showsStops) 1f else 0f, tween(150), label = "hint")
    val label = pluralStringResource(R.plurals.routeDetails_earlierStops, count, count)
    val state = stringResource(if (showsStops) R.string.buses_expanded else R.string.buses_collapsed)
    Row(
        Modifier.fillMaxWidth().height(16.dp).semantics(mergeDescendants = true) {
            contentDescription = label
            stateDescription = state
            role = Role.Button
            onClick {
                onToggle()
                true
            }
        },
    ) {
        Spacer(Modifier.weight(0.265f))
        Canvas(Modifier.weight(0.2f).fillMaxHeight()) {
            val width = 4.dp.toPx()
            val cx = size.width / 2
            val solid = line.value
            drawLine(solid.copy(alpha = solid.alpha * 0.7f * open.value), Offset(cx, 0f), Offset(cx, size.height), width)
            val folded = 1f - open.value
            listOf(0.4f, 0.7f).forEachIndexed { i, alpha ->
                drawCircle(solid.copy(alpha = solid.alpha * alpha * folded), width / 2, Offset(cx, width * (0.5f + i * 1.75f)))
            }
            drawLine(solid.copy(alpha = solid.alpha * folded), Offset(cx, width * 3.5f), Offset(cx, size.height), width)
        }
        Spacer(Modifier.weight(0.55f))
    }
}

/** The plain line joining two station cards when a leg has no stops between them. */
@Composable
fun RouteLine(state: LineState = LineState.Idle) {
    val color = lineColor(state)
    Layout(content = { Box(Modifier.size(4.dp, 30.dp).drawBehind { drawRect(color.value) }) }, modifier = Modifier.fillMaxWidth()) { measurables, constraints ->
        val p = measurables[0].measure(constraints.copy(minWidth = 0, minHeight = 0))
        layout(constraints.maxWidth, p.height) {
            // RN: `start: "35.44%"`
            p.placeRelative((constraints.maxWidth * 0.3544f).toInt(), 0)
        }
    }
}

/** Emoji, title and text on the secondary color, for cancellations, route changes and slow routes. */
@Composable
fun RouteWarning(emoji: String, title: String, text: String, link: String? = null, onLink: (() -> Unit)? = null) {
    val colors = BetterRailTheme.colors
    Column(
        Modifier.fillMaxWidth().padding(bottom = 16.dp).background(colors.secondary),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text(emoji, fontSize = 48.sp)
        Text(title, style = TextStyle(fontFamily = Heebo, fontSize = 18.sp, fontWeight = FontWeight.Bold), color = colors.text)
        Text(
            text,
            style = TextStyle(fontFamily = Heebo, fontSize = 16.sp),
            color = colors.text,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier.padding(horizontal = 24.dp).padding(bottom = 12.dp),
        )
        if (link != null && onLink != null) {
            androidx.compose.material3.TextButton(onClick = onLink, modifier = Modifier.padding(bottom = 4.dp)) {
                Text(link, style = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline), color = colors.text)
            }
        }
    }
}
