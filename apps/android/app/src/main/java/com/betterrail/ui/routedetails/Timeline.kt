package com.betterrail.ui.routedetails

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.TextAutoSize
import com.betterrail.ui.use12HourClock
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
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

/** The timeline's columns: the time, the line's track, then the names. */
internal object TimelineGrid {
    val Inset = 16.dp
    val Track = 24.dp
    val Gap = 10.dp
    val Line = 3.dp

    /** Fits "12:09", or "12:09 PM" */
    val timeWidth: Dp
        @Composable get() = (if (use12HourClock()) 70.dp else 52.dp) * LocalDensity.current.fontScale.coerceIn(1f, 1.3f)
}

internal enum class TimelineNode(val radius: Dp) { Station(8.dp), Stop(9.dp) }

/** A row on the timeline's grid, with the line running through its full height so rows join up seamlessly. */
@Composable
internal fun TimelineRow(
    top: LineState,
    bottom: LineState,
    node: TimelineNode,
    modifier: Modifier = Modifier,
    /** From the row's top; its middle when null */
    nodeCenter: Dp? = null,
    verticalAlignment: Alignment.Vertical = Alignment.CenterVertically,
    time: @Composable () -> Unit,
    content: @Composable () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val topLine = lineColor(top)
    val bottomLine = lineColor(bottom)
    // The circle takes the top segment's state: the leg that reaches it. A boarding station is behind once the train left it
    val state = when {
        top != LineState.Hidden && (top != LineState.Idle || node == TimelineNode.Stop) -> top
        node == TimelineNode.Station && bottom != LineState.Hidden && bottom != LineState.Idle -> LineState.Passed
        else -> LineState.Idle
    }
    val ring = lineColor(state)
    val fill = circleColor(state)
    val idleStation = if (colors.hasOwnColors) colors.primary else colors.text
    val timeWidth = TimelineGrid.timeWidth
    Row(
        modifier.fillMaxWidth().drawBehind {
            val fromStart = (TimelineGrid.Inset + timeWidth + TimelineGrid.Gap + TimelineGrid.Track / 2).toPx()
            val center = Offset(if (layoutDirection == LayoutDirection.Rtl) size.width - fromStart else fromStart, nodeCenter?.toPx() ?: (size.height / 2))
            val radius = node.radius.toPx()
            val width = TimelineGrid.Line.toPx()
            if (top != LineState.Hidden) drawLine(topLine.value, Offset(center.x, 0f), Offset(center.x, center.y - radius), width)
            if (bottom != LineState.Hidden) drawLine(bottomLine.value, Offset(center.x, center.y + radius), Offset(center.x, size.height), width)
            if (node == TimelineNode.Station) {
                drawCircle(if (state == LineState.Idle) idleStation else ring.value, radius, center)
            } else {
                drawCircle(fill.value, radius - width / 2, center)
                drawCircle(ring.value, radius - width / 2, center, style = Stroke(width))
            }
        },
        verticalAlignment = verticalAlignment,
    ) {
        Box(Modifier.padding(start = TimelineGrid.Inset).width(timeWidth), contentAlignment = Alignment.CenterEnd) { time() }
        Spacer(Modifier.width(TimelineGrid.Track + TimelineGrid.Gap * 2))
        Box(Modifier.weight(1f)) { content() }
    }
}

/** The line's track alone, for the rows without a stop: [draw] gets the line's middle. */
@Composable
private fun TimelineTrack(modifier: Modifier, draw: DrawScope.(x: Float) -> Unit) {
    Canvas(modifier.width(TimelineGrid.Track + TimelineGrid.Gap * 2)) { draw(size.width / 2) }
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
        TextStyle(fontFamily = timeFont.family, fontSize = (timeFont.size * 0.6f).sp, letterSpacing = timeFont.letterSpacing.sp, color = colors.label)
    } else {
        TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Medium, fontSize = 15.sp, color = colors.label)
    }
    val dimmed = if (outsideJourney) baseTime.copy(color = colors.dim) else baseTime
    TimelineRow(
        top = top,
        bottom = bottom,
        node = TimelineNode.Stop,
        modifier = Modifier.alpha(if (outsideJourney) 0.7f else 1f).heightIn(min = 56.dp),
        time = {
            Column(horizontalAlignment = Alignment.End) {
                Text(
                    time,
                    style = if (delayedTime != null) dimmed.copy(fontSize = 12.sp, textDecoration = TextDecoration.LineThrough) else dimmed.copy(textDecoration = if (cancelled) TextDecoration.LineThrough else null),
                    modifier = Modifier.alpha(if (delayedTime != null || cancelled) 0.5f else 1f),
                    maxLines = 1,
                    softWrap = false,
                    autoSize = TextAutoSize.StepBased(8.sp, if (delayedTime != null) 12.sp else dimmed.fontSize),
                )
                if (delayedTime != null) Text(delayedTime, style = dimmed, maxLines = 1, softWrap = false, autoSize = TextAutoSize.StepBased(8.sp, dimmed.fontSize))
            }
        },
    ) {
        Text(
            stationName,
            style = skin.stopName(15f, FontWeight.Normal).copy(textDecoration = if (cancelled) TextDecoration.LineThrough else null),
            color = if (outsideJourney) colors.dim else colors.text,
            modifier = Modifier.padding(top = 6.dp, end = TimelineGrid.Inset, bottom = 6.dp).alpha(if (cancelled) 0.5f else 1f),
        )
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
        Spacer(Modifier.width(TimelineGrid.Inset + TimelineGrid.timeWidth))
        // Folded, the line leaves the station's row and breaks into fading dots; open, it runs on to the stops
        TimelineTrack(Modifier.fillMaxHeight()) { cx ->
            val width = TimelineGrid.Line.toPx()
            val solid = line.value
            drawLine(solid.copy(alpha = solid.alpha * 0.7f * open.value), Offset(cx, 0f), Offset(cx, size.height), width)
            val folded = 1f - open.value
            listOf(0.35f, 0.6f, 0.85f).forEachIndexed { i, alpha ->
                drawCircle(solid.copy(alpha = solid.alpha * alpha * folded), width / 2, Offset(cx, size.height - width * (2f + i * 2f)))
            }
            drawLine(solid.copy(alpha = solid.alpha * folded), Offset(cx, 0f), Offset(cx, size.height - width * 7.5f), width)
        }
        Row(Modifier.weight(1f).padding(top = 4.dp, end = TimelineGrid.Inset, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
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
        Spacer(Modifier.width(TimelineGrid.Inset + TimelineGrid.timeWidth))
        TimelineTrack(Modifier.fillMaxHeight()) { cx ->
            val width = TimelineGrid.Line.toPx()
            val solid = line.value
            drawLine(solid.copy(alpha = solid.alpha * 0.7f * open.value), Offset(cx, 0f), Offset(cx, size.height), width)
            val folded = 1f - open.value
            listOf(0.4f, 0.7f).forEachIndexed { i, alpha ->
                drawCircle(solid.copy(alpha = solid.alpha * alpha * folded), width / 2, Offset(cx, width * (0.5f + i * 1.75f)))
            }
            drawLine(solid.copy(alpha = solid.alpha * folded), Offset(cx, width * 3.5f), Offset(cx, size.height), width)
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
