package com.betterrail.ui.history

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.history.DayOutcome
import com.betterrail.data.history.HistoryDay
import com.betterrail.data.history.LATE_MINUTES
import com.betterrail.data.history.TrainHistoryKey
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.theme.BetterRailColors
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import java.time.format.DateTimeFormatter

/** With nobody later than this the bars stay low */
private const val LEAST_SCALE = 15

private val Mark = 24.dp

private val dayAndMonth = DateTimeFormatter.ofPattern("d.M")

/** Whether a train arrives on time: one sentence, and a mark for each of its last days. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TrainHistorySheet(key: TrainHistoryKey, twelveHour: Boolean, onDismiss: () -> Unit, viewModel: TrainHistoryViewModel = hiltViewModel()) {
    val history by remember(key) { viewModel.history(key) }.collectAsStateWithLifecycle(null)
    val days = history?.days?.takeIf { it.isNotEmpty() } ?: return
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = colors.formSheet) {
        Column(
            Modifier
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp)
                .padding(top = 8.dp, bottom = 32.dp)
                .navigationBarsPadding()
                .testTag("train-history-sheet"),
        ) {
            Text(
                stringResource(R.string.history_train, DateFormatting.time(key.departure, twelveHour)),
                style = skin.label(16f),
                color = colors.label,
            )
            Headline(days, Modifier.padding(top = 4.dp, bottom = 24.dp))
            DaysChart(days)
            Legend(days, Modifier.padding(top = 18.dp))
        }
    }
}

/**
 * What the chart draws, in a sentence. On one line where it fits, slightly smaller if need be; otherwise it breaks where
 * its string has a line break, so that a count stays with what it counts.
 */
@Composable
private fun Headline(days: List<HistoryDay>, modifier: Modifier) {
    val bars = historyColors()
    val counted = days.filter { it.outcome != DayOutcome.Unknown }
    val onTime = counted.count { it.outcome == DayOutcome.OnTime }
    val (sentence, count, color) = when {
        onTime == counted.size -> Triple(R.string.history_headline, stringResource(R.string.history_all, counted.size), bars.onTime)
        counted.all { it.outcome == DayOutcome.Cancelled } -> Triple(R.string.history_headlineCancelled, stringResource(R.string.history_all, counted.size), Color.Unspecified)
        counted.all { it.outcome == DayOutcome.Late } -> Triple(R.string.history_headlineLate, stringResource(R.string.history_all, counted.size), bars.late)
        else -> Triple(R.string.history_headline, stringResource(R.string.history_count, onTime, counted.size), Color.Unspecified)
    }
    fun marked(text: String) = buildAnnotatedString {
        append(text)
        val at = text.indexOf(count)
        addStyle(SpanStyle(color = color, fontWeight = FontWeight.Bold), at, at + count.length)
    }
    val broken = stringResource(sentence, count)
    val line = broken.replace('\n', ' ')
    val full = BetterRailTheme.skin.heading(28f).copy(fontWeight = FontWeight.Normal)
    val smaller = BetterRailTheme.skin.heading(28f * 0.92f).copy(fontWeight = FontWeight.Normal)
    val measurer = rememberTextMeasurer()
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val (text, style) = listOf(line to full, line to smaller, broken to full, broken to smaller)
            .firstOrNull { (text, style) -> measurer.measure(marked(text), style, softWrap = false).size.width <= constraints.maxWidth }
            ?: (line to full)
        Text(marked(text), style = style, color = BetterRailTheme.colors.text, modifier = Modifier.semantics { heading() })
    }
}

/** A tick for a day on time; only a late one rises, by its minutes. The newest day is on the right in every language. */
@Composable
private fun DaysChart(days: List<HistoryDay>) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val marks = historyColors()
    val measurer = rememberTextMeasurer()
    val number = skin.label(15f).copy(fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum")
    val told = days.filter { it.outcome != DayOutcome.Unknown }.map { day ->
        val date = day.day.format(dayAndMonth)
        when (day.outcome) {
            DayOutcome.Late -> stringResource(R.string.history_lateBy, date, day.delayMinutes ?: 0)
            DayOutcome.OnTime -> "$date, ${stringResource(R.string.history_onTimeDay)}"
            else -> "$date, ${stringResource(R.string.history_cancelled)}"
        }
    }.joinToString(". ")
    val late = days.filter { it.outcome == DayOutcome.Late }
    val scale = maxOf(LEAST_SCALE, late.maxOfOrNull { it.delayMinutes!! } ?: 0)
    // With nobody late there is nothing to leave room for
    Canvas(Modifier.fillMaxWidth().height(if (late.isEmpty()) Mark else 132.dp).semantics { contentDescription = told }) {
        val mark = Mark.toPx()
        val slot = (size.width - mark) / (days.size - 1)
        val room = size.height - measurer.measure("0", number).size.height - 4.dp.toPx()
        days.forEachIndexed { index, day ->
            val center = Offset(mark / 2 + slot * index, size.height - mark / 2)
            if (day.outcome != DayOutcome.Late) {
                mark(day.outcome, center, mark, marks, colors)
            } else {
                val delay = day.delayMinutes!!
                val height = mark + (room - mark) * delay / scale
                drawRoundRect(marks.late, Offset(center.x - mark / 2, size.height - height), Size(mark, height), CornerRadius(mark / 2))
                val text = measurer.measure(delay.toString(), number)
                drawText(text, marks.late, Offset(center.x - text.size.width / 2f, size.height - height - 4.dp.toPx() - text.size.height))
            }
        }
    }
    val newest = days.last().day
    val today = IsraelTime.now().toLocalDate()
    Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.Absolute.SpaceBetween) {
        val last = when (newest) {
            today -> stringResource(R.string.history_today)
            today.minusDays(1) -> stringResource(R.string.history_yesterday)
            else -> newest.format(dayAndMonth)
        }
        listOf(days.first().day.format(dayAndMonth), last).forEach { Text(it, style = skin.label(13f), color = colors.label) }
    }
}

/** A day that has no height, in a circle of [size] */
private fun DrawScope.mark(outcome: DayOutcome, center: Offset, size: Float, marks: HistoryColors, colors: BetterRailColors) {
    fun line(color: Color, vararg points: Pair<Float, Float>) = points.toList().zipWithNext { (x1, y1), (x2, y2) ->
        drawLine(color, center + Offset(x1, y1) * size, center + Offset(x2, y2) * size, size * 0.1f, StrokeCap.Round)
    }
    when (outcome) {
        DayOutcome.OnTime -> {
            drawCircle(marks.onTime, size / 2, center)
            line(colors.formSheet, -0.18f to 0.02f, -0.05f to 0.15f, 0.19f to -0.12f)
        }
        DayOutcome.Late -> drawCircle(marks.late, size / 2, center)
        DayOutcome.Cancelled -> {
            drawCircle(colors.label, size * 0.45f, center, style = Stroke(size * 0.09f))
            line(colors.label, -0.14f to -0.14f, 0.14f to 0.14f)
            line(colors.label, 0.14f to -0.14f, -0.14f to 0.14f)
        }
        DayOutcome.Unknown -> drawCircle(colors.dim.copy(alpha = 0.5f), 3.dp.toPx(), center)
    }
}

/** Only what the chart has; a dot for a day nothing is known of says so by itself */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Legend(days: List<HistoryDay>, modifier: Modifier) {
    val colors = BetterRailTheme.colors
    val marks = historyColors()
    FlowRow(modifier, horizontalArrangement = Arrangement.spacedBy(18.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        (DayOutcome.entries - DayOutcome.Unknown).filter { outcome -> days.any { it.outcome == outcome } }.forEach { outcome ->
            val label = when (outcome) {
                DayOutcome.OnTime -> stringResource(R.string.history_legendOnTime, LATE_MINUTES - 1)
                DayOutcome.Late -> stringResource(R.string.history_legendLate)
                else -> stringResource(R.string.history_cancelled)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Canvas(Modifier.size(14.dp)) { mark(outcome, center, size.width, marks, colors) }
                Text(label, style = BetterRailTheme.skin.label(14f), color = colors.label)
            }
        }
    }
}

/** Mint for on time, amber for late */
private data class HistoryColors(val onTime: Color, val late: Color)

@Composable
private fun historyColors(): HistoryColors =
    if (BetterRailTheme.colors.isDark) HistoryColors(Color(0xFF5FD6B0), Color(0xFFFFB340)) else HistoryColors(Color(0xFF1FA67D), Color(0xFFE08600))
