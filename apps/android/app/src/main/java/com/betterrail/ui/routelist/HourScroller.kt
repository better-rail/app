package com.betterrail.ui.routelist

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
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
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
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
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop

/** The index of the route at the top of the list, by RN's half-visible rule; read it only where it's needed. */
@Composable
fun rememberTopRouteIndex(data: List<RouteListItem>, listState: LazyListState): State<Int> = remember(data, listState) {
    derivedStateOf {
        val info = listState.layoutInfo
        val rows = info.visibleItemsInfo.map {
            val kind = when (data.getOrNull(it.index)) {
                is RouteListItem.Route -> RowKind.Route
                is RouteListItem.DateHeader -> RowKind.DateHeader
                is RouteListItem.AlternativeHeader, null -> RowKind.Other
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
// From the screen edge, clear of the thumb and the finger on it
private val BUBBLE_GAP = 44.dp
// The bubble grows out of the thumb, so it starts shifted toward it
private val ENTER_OFFSET = 40.dp
private val BUBBLE_SHAPE = RoundedCornerShape(BUBBLE_HEIGHT / 2)
private val THUMB_HEIGHT = 48.dp
private val THUMB_WIDTH = 6.dp
private val THUMB_DRAG_WIDTH = 10.dp
private val THUMB_EDGE = 2.dp
private val THUMB_INSET = 4.dp
private val TOUCH_WIDTH = 48.dp
private val TOUCH_SLOP = 12.dp
// Narrow, so TalkBack's touch exploration still reaches the cards' edge
private val A11Y_WIDTH = 24.dp
// RecyclerView's fast scroller hides 1.5 s after the list stops
private const val HIDE_DELAY = 1500L
// RN's { damping 18, stiffness 260, mass 0.8 }; Compose springs have a mass of 1
private val SPRING = spring<Float>(dampingRatio = 0.624f, stiffness = 325f)
private val EASE_IN_OUT_QUAD = CubicBezierEasing(0.455f, 0.03f, 0.515f, 0.955f)

private fun LazyListState.geometry(): ScrollGeometry? {
    val info = layoutInfo
    val rows = info.visibleItemsInfo
    if (rows.isEmpty()) return null
    return ScrollGeometry.of(info.totalItemsCount, rows.sumOf { it.size }.toFloat() / rows.size, info.viewportSize.height, info.beforeContentPadding + info.afterContentPadding)
}

/**
 * Android's fast scroller for the route list: a thumb on the list's edge that shows while scrolling, and a bubble
 * with the hour at the top of the list while it's dragged. Fills the list's area so the bubble can float over it.
 */
@Composable
fun HourScroller(
    data: List<RouteListItem>,
    listState: LazyListState,
    topRoute: State<Int>,
    entries: List<HourIndexEntry>,
    topHour: State<Int>,
    onSelect: (HourIndexEntry) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val density = LocalDensity.current
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val twelveHour = use12HourClock()
    val label = stringResource(R.string.routes_hourIndex)
    val currentEntries by rememberUpdatedState(entries)
    val currentOnSelect by rememberUpdatedState(onSelect)

    var containerHeight by remember { mutableIntStateOf(0) }
    var dragging by remember { mutableStateOf(false) }
    var dragFraction by remember { mutableFloatStateOf(0f) }
    // Shown on entry, as Android flashes a list's scrollbars, then only while the list moves
    val shown = remember { Animatable(1f, visibilityThreshold = 0.002f) }
    val bubble = remember { Animatable(0f, visibilityThreshold = 0.002f) }
    val coords = remember { ScrollerCoordinates() }

    val listFraction = remember(listState) {
        derivedStateOf {
            when {
                !listState.canScrollBackward -> 0f
                !listState.canScrollForward -> 1f
                else -> listState.geometry()?.fraction(listState.firstVisibleItemIndex, listState.firstVisibleItemScrollOffset) ?: 0f
            }
        }
    }
    val scrollable by remember(listState) { derivedStateOf { listState.canScrollForward || listState.canScrollBackward } }
    val grabbable by remember { derivedStateOf { scrollable && (shown.value > 0.05f || dragging) } }
    val bubbleHour by remember(data, topRoute) {
        derivedStateOf { (data.getOrNull(topRoute.value) as? RouteListItem.Route)?.route?.trains?.get(0)?.departureTime?.hour }
    }

    val inset = with(density) { THUMB_INSET.toPx() }
    val thumbHeight = with(density) { THUMB_HEIGHT.toPx() }
    val track = (containerHeight - 2 * inset - thumbHeight).coerceAtLeast(1f)
    fun thumbTop() = inset + track * if (dragging) dragFraction else listFraction.value

    LaunchedEffect(listState) {
        snapshotFlow { listState.isScrollInProgress || dragging }.collectLatest { active ->
            if (active) shown.animateTo(1f, tween(150))
            else {
                delay(HIDE_DELAY)
                shown.animateTo(0f, tween(250))
            }
        }
    }
    LaunchedEffect(Unit) {
        snapshotFlow { dragging }.collectLatest { on ->
            if (on) {
                bubble.animateTo(1f, SPRING)
            } else {
                bubble.animateTo(0f, tween(180, easing = EASE_IN_OUT_QUAD))
            }
        }
    }
    // A tick as each hour reaches the top while dragging
    LaunchedEffect(Unit) {
        snapshotFlow { if (dragging) bubbleHour else null }.drop(1).collect { if (it != null) haptics.perform(HapticFeedbackType.SegmentTick) }
    }

    Box(modifier.onPlaced { containerHeight = it.size.height; coords.container = it }) {
        // TalkBack steps through the hours, as RN's adjustable index; takes no touches
        val currentHourIndex = entries.indexOfFirst { it.hour == topHour.value }
        Box(
            Modifier
                .align(Alignment.CenterEnd)
                .fillMaxHeight()
                .width(A11Y_WIDTH)
                .semantics {
                    contentDescription = label
                    if (currentHourIndex >= 0) {
                        stateDescription = DateFormatting.time(LocalDateTime.of(2000, 1, 1, entries[currentHourIndex].hour, 0), twelveHour)
                    }
                    progressBarRangeInfo = ProgressBarRangeInfo(currentHourIndex.coerceAtLeast(0).toFloat(), 0f..(entries.size - 1).coerceAtLeast(0).toFloat(), steps = (entries.size - 2).coerceAtLeast(0))
                    setProgress { target ->
                        currentEntries.getOrNull(target.toInt().coerceIn(0, currentEntries.lastIndex))?.let(currentOnSelect)
                        true
                    }
                },
        )

        if (grabbable) {
            val width by animateDpAsState(if (dragging) THUMB_DRAG_WIDTH else THUMB_WIDTH, tween(150), label = "thumbWidth")
            val color by animateColorAsState(if (dragging) colors.primary else colors.label.copy(alpha = 0.6f), tween(150), label = "thumbColor")
            val slop = with(density) { TOUCH_SLOP.toPx() }
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .offset { IntOffset(0, (thumbTop() - slop).roundToInt()) }
                    .size(TOUCH_WIDTH, THUMB_HEIGHT + TOUCH_SLOP * 2)
                    .onPlaced { coords.handle = it }
                    .clearAndSetSemantics { }
                    .pointerInput(listState) {
                        awaitEachGesture {
                            val down = awaitFirstDown(requireUnconsumed = false)
                            down.consume()
                            val geometry = listState.geometry() ?: return@awaitEachGesture
                            // Where on the thumb the finger landed, so the thumb doesn't jump under it
                            val grab = coords.y(down.position) - thumbTop()
                            dragFraction = listFraction.value
                            dragging = true
                            try {
                                while (true) {
                                    val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                                    if (!change.pressed) break
                                    change.consume()
                                    val f = ((coords.y(change.position) - grab - inset) / track).coerceIn(0f, 1f)
                                    if (f == dragFraction) continue
                                    dragFraction = f
                                    // Coalesced by the list's measure pass: at most one jump a frame
                                    if (f == 1f) {
                                        // The estimate can stop short of the end; the list clamps the last row to the bottom
                                        listState.requestScrollToItem(listState.layoutInfo.totalItemsCount - 1)
                                    } else {
                                        val (index, offset) = geometry.position(f)
                                        listState.requestScrollToItem(index, offset)
                                    }
                                }
                            } finally {
                                dragging = false
                            }
                        }
                    }
                    .padding(end = THUMB_EDGE),
                contentAlignment = Alignment.CenterEnd,
            ) {
                Box(
                    Modifier
                        .size(width, THUMB_HEIGHT)
                        .graphicsLayer { alpha = shown.value }
                        .background(color, RoundedCornerShape(50)),
                )
            }
        }

        // Out of the thumb's layout so it never moves it; hidden from TalkBack, which reads the strip's value
        val bubbleHeight = with(density) { BUBBLE_HEIGHT.toPx() }
        Box(
            Modifier
                .align(Alignment.TopEnd)
                .padding(end = BUBBLE_GAP)
                .size(BUBBLE_WIDTH, BUBBLE_HEIGHT)
                .graphicsLayer {
                    val v = bubble.value
                    translationY = (thumbTop() + thumbHeight / 2 - bubbleHeight / 2).coerceIn(0f, (containerHeight - bubbleHeight).coerceAtLeast(0f))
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

/** Layout handles for mapping the finger into the scroller's space, which never drive composition. */
private class ScrollerCoordinates {
    var container: LayoutCoordinates? = null
    var handle: LayoutCoordinates? = null

    fun y(position: Offset): Float {
        val c = container
        val h = handle
        if (c == null || h == null || !c.isAttached || !h.isAttached) return position.y
        return c.localPositionOf(h, position).y
    }
}
