package com.betterrail.ui.routelist

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.routes.RouteListItem
import com.betterrail.data.time.DateFormatting
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.Heebo
import com.betterrail.ui.use12HourClock
import java.time.LocalDate
import java.time.LocalDateTime
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The index of the route at the top of the list, by RN's half-visible rule; read it only where it's needed. */
@Composable
fun rememberTopRouteIndex(data: List<RouteListItem>, listState: LazyListState): State<Int> = remember(data, listState) {
    derivedStateOf {
        val info = listState.layoutInfo
        val rows = info.visibleItemsInfo.map {
            val kind = when (data.getOrNull(it.index)) {
                is RouteListItem.Route -> RowKind.Route
                is RouteListItem.DateHeader -> RowKind.DateHeader
                null -> RowKind.Other
            }
            VisibleRow(it.index, it.offset, it.size, kind)
        }
        topRouteIndex(rows, info.viewportStartOffset, info.viewportEndOffset)
    }
}

/** The first route of each hour on the day at the top of the list. */
@Composable
fun hourIndexEntries(data: List<RouteListItem>, topRoute: State<Int>, from: LocalDate): List<HourIndexEntry> {
    // Only a change of the day at the top reaches the caller, not every scrolled row
    val visibleDate by remember(data, topRoute) {
        derivedStateOf { (data.getOrNull(topRoute.value) as? RouteListItem.Route)?.route?.trains?.get(0)?.departureTime?.toLocalDate() }
    }
    return remember(data, visibleDate, from) { buildHourIndexEntries(data, visibleDate, from) }
}

/** "13" on a 24-hour clock, "1" on a 12-hour one, without AM/PM (RN hour-format.ts). */
fun formatHourLabel(hour: Int, twelveHour: Boolean) = if (twelveHour) (hour % 12).let { if (it == 0) 12 else it }.toString() else hour.toString().padStart(2, '0')

fun formatHourBubble(hour: Int, twelveHour: Boolean) = "${formatHourLabel(hour, twelveHour)}:00"

private val BUBBLE_WIDTH = 86.dp
private val BUBBLE_HEIGHT = 56.dp
// From the screen edge, far enough that the scrubbing thumb doesn't cover the bubble
private val BUBBLE_GAP = 56.dp
// The bubble grows out of the bar, so it starts shifted toward it
private val ENTER_OFFSET = 40.dp
private val BUBBLE_SHAPE = RoundedCornerShape(BUBBLE_HEIGHT / 2)
// RN's hitSlop: the touch area reaches past the narrow bar, and 8 dp above and below it
private val TOUCH_WIDTH = 45.dp
private val TOUCH_SLOP = 8.dp
// Lets the bubble grow before the first list jump, which can stall a frame or two
private const val FIRST_JUMP_DELAY = 120L
// RN's { damping 18, stiffness 260, mass 0.8 }; Compose springs have a mass of 1
private val SPRING = spring<Float>(dampingRatio = 0.624f, stiffness = 325f)
private val PX_SPRING = spring(dampingRatio = 0.624f, stiffness = 325f, visibilityThreshold = 0.5f)
private val EASE_IN_OUT_QUAD = CubicBezierEasing(0.455f, 0.03f, 0.515f, 0.955f)

/**
 * A contacts-style side index that jumps the route list to the first train of each hour (hour-index-bar.tsx).
 * Fills the list's area so the bubble can float over it; only the bar takes touches.
 */
@Composable
fun HourIndexBar(
    entries: List<HourIndexEntry>,
    topHour: State<Int>,
    onSelect: (HourIndexEntry) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val density = LocalDensity.current
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val scope = rememberCoroutineScope()
    val twelveHour = use12HourClock()
    val label = stringResource(R.string.routes_hourIndex)

    var containerHeight by remember { mutableIntStateOf(0) }
    var barHeight by remember { mutableIntStateOf(0) }
    var activeIndex by remember { mutableIntStateOf(-1) }
    // Holds the highlight on the released hour until the list's jump to it has landed
    var settleIndex by remember { mutableIntStateOf(-1) }
    var bubbleHour by remember { mutableStateOf<Int?>(null) }
    // Pixel thresholds end the springs once motion is invisible, instead of a second of sub-pixel frames
    val bubbleY = remember { Animatable(0f, visibilityThreshold = 0.5f) }
    val visible = remember { Animatable(0f, visibilityThreshold = 0.002f) }
    val gesture = remember { ScrubState() }
    val currentEntries by rememberUpdatedState(entries)
    val currentOnSelect by rememberUpdatedState(onSelect)

    val count = entries.size
    val hour = topHour.value
    val currentHourIndex = entries.indexOfFirst { it.hour == hour }
    val indicatorIndex = when {
        activeIndex >= 0 -> activeIndex
        settleIndex >= 0 -> settleIndex
        else -> currentHourIndex
    }
    val rowHeight = if (count > 0) barHeight.toFloat() / count else 0f
    // Read only while drawing, so the springs don't recompose the bar
    val indicatorY = animateFloatAsState(indicatorIndex.coerceAtLeast(0) * rowHeight, PX_SPRING, label = "indicator")
    val indicatorAlpha = animateFloatAsState(if (indicatorIndex >= 0) 1f else 0f, tween(150), label = "indicatorAlpha")
    val labelScale = hourLabelScale(density.fontScale, with(density) { containerHeight.toDp().value }, count)

    fun flushJump() {
        val target = gesture.pendingHour ?: return
        gesture.pendingHour = null
        currentEntries.firstOrNull { it.hour == target }?.let(currentOnSelect)
    }

    fun touch(y: Float, first: Boolean) {
        val list = currentEntries
        val i = hourIndexAt(y, with(density) { TOUCH_SLOP.toPx() }, barHeight.toFloat(), list.size)
        if (i < 0 || i == activeIndex) return
        activeIndex = i
        settleIndex = -1
        gesture.settle?.cancel()

        val barTop = gesture.barTop()
        val target = bubbleTop(i, list.size, barTop, barHeight.toFloat(), with(density) { BUBBLE_HEIGHT.toPx() }, containerHeight.toFloat())
        if (first) {
            // Appears at the finger, not sliding in from where it last was
            scope.launch(start = CoroutineStart.UNDISPATCHED) { bubbleY.snapTo(target) }
            scope.launch { visible.animateTo(1f, SPRING) }
        } else {
            scope.launch(start = CoroutineStart.UNDISPATCHED) { bubbleY.animateTo(target, SPRING) }
        }
        haptics.perform(HapticFeedbackType.SegmentTick)
        bubbleHour = list[i].hour

        // The list's own measure pass coalesces jumps, so it moves at most once a frame, to the latest hour
        gesture.pendingHour = list[i].hour
        if (first) {
            gesture.firstJump?.cancel()
            gesture.firstJump = scope.launch {
                delay(FIRST_JUMP_DELAY)
                gesture.firstJump = null
                flushJump()
            }
        } else if (gesture.firstJump == null) {
            flushJump()
        }
    }

    fun release() {
        if (activeIndex >= 0) settleIndex = activeIndex
        activeIndex = -1
        scope.launch { visible.animateTo(0f, tween(180, easing = EASE_IN_OUT_QUAD)) }
        gesture.settle?.cancel()
        gesture.settle = scope.launch {
            gesture.firstJump?.join()
            // The jump lands in the next layout pass and the top hour follows in the frame after it
            repeat(2) { withFrameNanos { } }
            settleIndex = -1
        }
    }

    Box(modifier.onPlaced { containerHeight = it.size.height; gesture.container = it }) {
        Box(
            Modifier
                .align(Alignment.CenterEnd)
                .widthIn(min = TOUCH_WIDTH)
                .pointerInput(Unit) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        down.consume()
                        try {
                            touch(down.position.y, first = true)
                            // Keeps following the finger by its height when it slides off the bar sideways
                            while (true) {
                                val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                                if (!change.pressed) break
                                change.consume()
                                touch(change.position.y, first = false)
                            }
                        } finally {
                            release()
                        }
                    }
                }
                .padding(vertical = TOUCH_SLOP),
            contentAlignment = Alignment.CenterEnd,
        ) {
            Column(
                Modifier
                    .onPlaced { barHeight = it.size.height; gesture.bar = it }
                    // Adjustable, as RN's accessibilityRole="adjustable": TalkBack steps through the hours
                    .semantics {
                        contentDescription = label
                        if (currentHourIndex >= 0) {
                            stateDescription = DateFormatting.time(LocalDateTime.of(2000, 1, 1, entries[currentHourIndex].hour, 0), twelveHour)
                        }
                        progressBarRangeInfo = ProgressBarRangeInfo(currentHourIndex.coerceAtLeast(0).toFloat(), 0f..(count - 1).coerceAtLeast(0).toFloat(), steps = (count - 2).coerceAtLeast(0))
                        setProgress { target ->
                            currentEntries.getOrNull(target.toInt().coerceIn(0, currentEntries.lastIndex))?.let(currentOnSelect)
                            true
                        }
                    }
                    // A pill behind the hour at the top of the list, or under the finger while scrubbing
                    .drawBehind {
                        if (count == 0) return@drawBehind
                        val pillHeight = size.height / count
                        drawRoundRect(
                            color = colors.primary,
                            alpha = 0.18f * indicatorAlpha.value.coerceIn(0f, 1f),
                            topLeft = Offset(0f, indicatorY.value),
                            size = Size(size.width, pillHeight),
                            cornerRadius = CornerRadius(minOf(size.width, pillHeight) / 2),
                        )
                    }
                    .padding(horizontal = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                val style = remember(labelScale, colors.accentText) {
                    with(density) {
                        TextStyle(
                            fontFamily = Heebo,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = (HOUR_LABEL_SIZE * labelScale).dp.toSp(),
                            lineHeight = (HOUR_LABEL_LINE_HEIGHT * labelScale).dp.toSp(),
                            lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
                            fontFeatureSettings = "tnum",
                            color = colors.accentText,
                        )
                    }
                }
                entries.forEachIndexed { i, entry ->
                    key(entry.hour) { HourLabel(formatHourLabel(entry.hour, twelveHour), activeIndex == i, style) }
                }
            }
        }

        // Out of the bar's layout, so showing it never moves the bar; hidden from TalkBack, which reads the bar's value
        Box(
            Modifier
                .align(Alignment.TopEnd)
                .padding(end = BUBBLE_GAP)
                .size(BUBBLE_WIDTH, BUBBLE_HEIGHT)
                .graphicsLayer {
                    val v = visible.value
                    translationY = bubbleY.value
                    translationX = (1 - v) * ENTER_OFFSET.toPx() * if (rtl) -1 else 1
                    scaleX = 0.5f + 0.5f * v
                    scaleY = scaleX
                    alpha = v.coerceIn(0f, 1f)
                }
                .clearAndSetSemantics { }
                .dropShadow(BUBBLE_SHAPE, Shadow(radius = 24.dp, color = Color.Black.copy(alpha = 0.15f), offset = DpOffset(0.dp, 4.dp)))
                .background(colors.secondaryBackground, BUBBLE_SHAPE),
            contentAlignment = Alignment.Center,
        ) {
            BubbleText(bubbleHour, twelveHour)
        }
    }
}

@Composable
private fun HourLabel(text: String, active: Boolean, style: TextStyle) {
    val scale = animateFloatAsState(if (active) 1.3f else 1f, tween(120, easing = EASE_IN_OUT_QUAD), label = "label")
    Text(text, style = style, maxLines = 1, softWrap = false, modifier = Modifier.graphicsLayer { scaleX = scale.value; scaleY = scale.value })
}

@Composable
private fun BubbleText(hour: Int?, twelveHour: Boolean) {
    if (hour == null) return
    val density = LocalDensity.current
    // Capped so the hour still fits the fixed-size bubble at large text sizes
    val size = with(density) { (20 * minOf(fontScale, HOUR_INDEX_MAX_FONT_SCALE)).dp.toSp() }
    Text(
        formatHourBubble(hour, twelveHour),
        style = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, fontSize = size, fontFeatureSettings = "tnum"),
        color = BetterRailTheme.colors.text,
    )
}

/** Gesture bookkeeping that never drives composition. */
private class ScrubState {
    var pendingHour: Int? = null
    var firstJump: Job? = null
    var settle: Job? = null
    var container: LayoutCoordinates? = null
    var bar: LayoutCoordinates? = null

    fun barTop(): Float {
        val c = container
        val b = bar
        if (c == null || b == null || !c.isAttached || !b.isAttached) return 0f
        return c.localPositionOf(b, Offset.Zero).y
    }
}
