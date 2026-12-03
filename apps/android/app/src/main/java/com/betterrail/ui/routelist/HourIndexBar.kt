package com.betterrail.ui.routelist

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import com.betterrail.ui.rememberHaptics
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import com.betterrail.ui.use12HourClock
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.betterrail.R
import com.betterrail.data.routes.RouteListItem
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.Heebo
import kotlin.math.roundToInt

data class HourIndexEntry(val hour: Int, val index: Int)

/** The first route of each hour on the day at the top of the list. */
@Composable
fun hourIndexEntries(data: List<RouteListItem>, listState: LazyListState): List<HourIndexEntry> {
    // Only a change of the day at the top reaches the caller, not every scrolled row
    val visibleDate by remember(data) {
        derivedStateOf {
            data.getOrNull(listState.firstVisibleItemIndex)?.let {
                when (it) {
                    is RouteListItem.DateHeader -> it.date
                    is RouteListItem.Route -> it.route.trains[0].departureTime.toLocalDate()
                }
            }
        }
    }
    return remember(data, visibleDate) {
        val entries = mutableListOf<HourIndexEntry>()
        var date = (data.firstOrNull() as? RouteListItem.DateHeader)?.date
        val target = visibleDate ?: date
        data.forEachIndexed { index, item ->
            when (item) {
                is RouteListItem.DateHeader -> date = item.date
                is RouteListItem.Route -> if (date == target) {
                    val hour = item.route.trains[0].departureTime.hour
                    if (entries.lastOrNull()?.hour != hour) entries += HourIndexEntry(hour, index)
                }
            }
        }
        entries
    }
}

@Composable
fun topVisibleHour(data: List<RouteListItem>, listState: LazyListState): Int {
    val hour by remember(data) {
        derivedStateOf {
            data.drop(listState.firstVisibleItemIndex).filterIsInstance<RouteListItem.Route>().firstOrNull()
                ?.route?.trains?.get(0)?.departureTime?.hour ?: -1
        }
    }
    return hour
}

private const val LABEL_LINE_HEIGHT = 17f

/** "13" on a 24-hour clock, "1" on a 12-hour one, without AM/PM (RN hour-format.ts). */
fun formatHourLabel(hour: Int, twelveHour: Boolean) = if (twelveHour) (hour % 12).let { if (it == 0) 12 else it }.toString() else hour.toString().padStart(2, '0')

fun formatHourBubble(hour: Int, twelveHour: Boolean) = "${formatHourLabel(hour, twelveHour)}:00"

/** A contacts-style side index that jumps the route list to the first train of each hour (hour-index-bar.tsx). */
@Composable
fun HourIndexBar(
    entries: List<HourIndexEntry>,
    data: List<RouteListItem>,
    listState: LazyListState,
    onSelect: (HourIndexEntry) -> Unit,
    modifier: Modifier = Modifier,
) {
    // Read here, not by the list, so scrolling only recomposes the bar
    val topHour = topVisibleHour(data, listState)
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val density = LocalDensity.current
    var barHeight by remember { mutableIntStateOf(0) }
    var activeIndex by remember { mutableIntStateOf(-1) }
    var bubbleHour by remember { mutableStateOf<Int?>(null) }
    val currentEntries by rememberUpdatedState(entries)
    val currentOnSelect by rememberUpdatedState(onSelect)
    val count = entries.size
    val rowHeight = if (count > 0) barHeight.toFloat() / count else 0f
    val indicatorIndex = if (activeIndex >= 0) activeIndex else entries.indexOfFirst { it.hour == topHour }
    val indicatorY by animateFloatAsState(indicatorIndex.coerceAtLeast(0) * rowHeight, spring(dampingRatio = 0.62f, stiffness = 260f), label = "indicator")
    val bubbleVisible by animateFloatAsState(if (activeIndex >= 0) 1f else 0f, spring(dampingRatio = 0.62f, stiffness = 260f), label = "bubble")
    val bubbleY by animateFloatAsState(activeIndex.coerceAtLeast(0) * rowHeight + rowHeight / 2, spring(dampingRatio = 0.62f, stiffness = 260f), label = "bubbleY")
    val label = androidx.compose.ui.res.stringResource(R.string.routes_hourIndex)

    val twelveHour = use12HourClock()
    val currentHourIndex = entries.indexOfFirst { it.hour == topHour }

    // Reads the bar's current size and entries on every touch; capturing them once left the bar dead after layout
    fun track(y: Float) {
        val rows = currentEntries.size
        if (barHeight <= 0 || rows == 0) return
        val i = (y / (barHeight.toFloat() / rows)).toInt().coerceIn(0, rows - 1)
        if (i == activeIndex) return
        activeIndex = i
        haptics.perform(HapticFeedbackType.SegmentTick)
        currentEntries.getOrNull(i)?.let {
            bubbleHour = it.hour
            currentOnSelect(it)
        }
    }

    Box(modifier) {
        Column(
            Modifier
                .padding(horizontal = 4.dp)
                .onSizeChanged { barHeight = it.height }
                // Adjustable, as RN's accessibilityRole="adjustable": TalkBack steps through the hours
                .semantics {
                    contentDescription = label
                    if (currentHourIndex >= 0) stateDescription = formatHourBubble(entries[currentHourIndex].hour, twelveHour)
                    progressBarRangeInfo = ProgressBarRangeInfo(currentHourIndex.coerceAtLeast(0).toFloat(), 0f..(count - 1).coerceAtLeast(0).toFloat(), steps = (count - 2).coerceAtLeast(0))
                    setProgress { target ->
                        currentEntries.getOrNull(target.toInt().coerceIn(0, currentEntries.lastIndex))?.let(currentOnSelect)
                        true
                    }
                }
                .pointerInput(Unit) {
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        track(down.position.y)
                        do {
                            val event = awaitPointerEvent()
                            event.changes.firstOrNull()?.let { track(it.position.y); it.consume() }
                        } while (event.changes.any { it.pressed })
                        activeIndex = -1
                    }
                },
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box {
                if (indicatorIndex >= 0 && rowHeight > 0) {
                    Box(
                        Modifier
                            .offset { IntOffset(0, indicatorY.roundToInt()) }
                            .size(width = 26.dp, height = with(density) { rowHeight.toDp() })
                            .background(colors.primary.copy(alpha = 0.18f), CircleShape),
                    )
                }
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    entries.forEachIndexed { i, entry ->
                        val scale by animateFloatAsState(if (activeIndex == i) 1.3f else 1f, label = "label")
                        Text(
                            formatHourLabel(entry.hour, twelveHour),
                            style = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.SemiBold, fontSize = 11.sp, lineHeight = LABEL_LINE_HEIGHT.sp),
                            color = colors.accentText,
                            modifier = Modifier.graphicsLayer { scaleX = scale; scaleY = scale }.padding(horizontal = 4.dp),
                        )
                    }
                }
            }
        }
        // The bubble grows out of the bar, far enough away that the scrubbing thumb doesn't cover it
        val hour = bubbleHour
        if (hour != null && bubbleVisible > 0.01f) {
            Box(
                Modifier
                    .offset {
                        val gap = with(density) { (56 + 86).dp.roundToPx() }
                        val enter = with(density) { 40.dp.toPx() } * (1 - bubbleVisible)
                        IntOffset(
                            // `offset` mirrors in RTL, so the bubble always sits on the list side of the bar
                            x = (-gap + enter).roundToInt(),
                            y = (bubbleY - with(density) { 28.dp.toPx() }).roundToInt(),
                        )
                    }
                    .graphicsLayer { scaleX = 0.5f + bubbleVisible * 0.5f; scaleY = scaleX }
                    .alpha(bubbleVisible.coerceIn(0f, 1f))
                    .shadow(12.dp, RoundedCornerShape(28.dp))
                    .background(colors.secondaryBackground, RoundedCornerShape(28.dp))
                    .size(width = 86.dp, height = 56.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(formatHourBubble(hour, twelveHour), style = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Bold, fontSize = 20.sp), color = colors.text)
            }
        }
    }
}

