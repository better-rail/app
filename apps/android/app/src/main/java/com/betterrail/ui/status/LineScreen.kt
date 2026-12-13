package com.betterrail.ui.status

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.status.DayType
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.RailLine
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.dayTypeForLine
import com.betterrail.data.status.lineStops
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme

/**
 * A line's status (RN line-screen.tsx, line-details.tsx): a band in its colour with its name and level, what is wrong
 * on it (and where, on the map), or that nothing is, then its stations. Tap a station for its card.
 */
@Composable
fun LineScreen(lineId: String, onBack: () -> Unit, onSelectStation: (String) -> Unit, viewModel: ServiceStatusViewModel = hiltViewModel()) {
    val state by viewModel.status.collectAsStateWithLifecycle()
    val rail = viewModel.rail
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val haptics = rememberHaptics()
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val line = rail.line(lineId)
    val status = state.data?.lines?.firstOrNull { it.lineId == lineId }
    // The timetable the line's stations are listed from: today's, unless the line doesn't run today
    val dayType = remember(lineId) { rail.dayTypeForLine(lineId, IsraelTime.now()) }
    val select = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("service_status_station_pressed", mapOf("stationId" to stationId, "source" to "line"))
        onSelectStation(stationId)
    }

    StatusScaffold(stringResource(R.string.serviceStatus_lineDetails), onBack) { modifier ->
        Column(
            modifier.verticalScroll(rememberScrollState()).padding(16.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            val title = line?.name?.forLanguage(texts.language) ?: status?.let(texts::lineName).orEmpty()
            val bandColor = parseHex(line?.color ?: status?.line?.color)
            val bandText = line?.textColor?.let(::parseHex) ?: contrastText(bandColor)
            Column(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(bandColor).padding(16.dp).semantics(mergeDescendants = true) { heading() },
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(title, style = skin.label(22f, FontWeight.Bold), color = bandText, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(
                    when {
                        status != null -> texts.levelLabel(status.level)
                        state.data == null && state.error == null -> "…"
                        else -> texts.levelLabel(ServiceStatusLevel.Unknown)
                    },
                    style = skin.label(16f, FontWeight.Medium),
                    color = bandText.copy(alpha = 0.9f),
                )
            }

            when {
                state.data == null && state.error == null -> Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    LoadingIndicator(Modifier.size(48.dp), color = colors.dim)
                }
                state.data == null -> StatusError(onRetry = viewModel::refresh)
                status != null && status.disruptions.isNotEmpty() -> status.disruptions.forEach { DisruptionCard(it, lineId, rail, viewModel.stations, texts) }
                status != null -> StatusSummary(status, texts)
            }

            if (line != null) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.serviceStatus_lineStations), style = skin.heading(20f), color = colors.text, modifier = Modifier.semantics { heading() })
                    LineStations(line, status, dayType, rail, texts, select)
                }
            }
        }
    }
}

/** Nothing wrong on the line: how it is running, in a sentence, and how many trains are out. */
@Composable
private fun StatusSummary(status: LineStatus, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val color = levelColor(status.level)
    Row(
        Modifier.fillMaxWidth().clip(CardShape).background(colors.secondaryBackground).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(Modifier.size(40.dp).clip(CircleShape).background(color.tinted()), contentAlignment = Alignment.Center) {
            if (status.level == ServiceStatusLevel.GoodService) Icon(Icons.Filled.Check, contentDescription = null, tint = color, modifier = Modifier.size(20.dp))
            else Box(Modifier.size(12.dp).clip(CircleShape).background(color))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(texts.levelDescription(status.level), style = skin.label(16f, FontWeight.SemiBold), color = colors.text)
            if (status.trains.active > 0) {
                Text(stringResource(R.string.serviceStatus_trainsActive, status.trains.active.toString()), style = skin.label(14f), color = colors.label)
            }
        }
    }
}

private val ROW_HEIGHT = 52.dp
private val DOT_SIZE = 14.dp
private val BADGE_SIZE = 20.dp

/**
 * The line's stations top to bottom, as a strip in its colour, like a route diagram on a platform (RN
 * line-stations.tsx): where it calls, with the level under the name of each station a disruption names.
 */
@Composable
private fun LineStations(line: RailLine, status: LineStatus?, dayType: DayType, rail: com.betterrail.data.status.RailLines, texts: StatusTexts, onSelectStation: (String) -> Unit) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val lineColor = parseHex(line.color)
    val stops = remember(line, status, dayType) { rail.lineStops(line, status, dayType) }
    Column(Modifier.fillMaxWidth().clip(CardShape).background(colors.secondaryBackground).padding(vertical = 8.dp)) {
        stops.forEachIndexed { index, stop ->
            val first = index == 0
            val last = index == stops.lastIndex
            Row(
                Modifier.fillMaxWidth().height(IntrinsicSize.Min).heightIn(min = ROW_HEIGHT).clickable(role = Role.Button) { onSelectStation(stop.stationId) }.padding(end = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.width(48.dp).fillMaxHeight(), contentAlignment = Alignment.Center) {
                    Column(Modifier.fillMaxHeight().width(6.dp)) {
                        Box(Modifier.weight(1f).fillMaxWidth().background(if (first) Color.Transparent else lineColor))
                        Box(Modifier.weight(1f).fillMaxWidth().background(if (last) Color.Transparent else lineColor))
                    }
                    if (stop.level != null) {
                        // The map's badge for a station a disruption names: a "!" on a disc
                        val dark = colors.isDark
                        val disc = if (dark) Color(0xFFF2F2F7) else Color(0xFF1D1D1F)
                        val mark = if (dark) Color(0xFF0E1220) else Color.White
                        Canvas(Modifier.size(BADGE_SIZE)) {
                            drawCircle(disc)
                            val unit = size.width / 24f
                            drawLine(mark, Offset(12f * unit, 5.5f * unit), Offset(12f * unit, 13.5f * unit), strokeWidth = 3.4f * unit, cap = StrokeCap.Round)
                            drawCircle(mark, radius = 1.9f * unit, center = Offset(12f * unit, 18.3f * unit))
                        }
                    } else {
                        val size = if (first || last) DOT_SIZE + 4.dp else DOT_SIZE
                        Box(Modifier.size(size).clip(CircleShape).background(colors.secondaryBackground).border(if (first || last) 4.dp else 3.dp, lineColor, CircleShape))
                    }
                }
                Column(Modifier.weight(1f).padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        texts.stationName(stop.stationId),
                        style = skin.label(16f, if (first || last) FontWeight.Bold else FontWeight.Normal),
                        color = colors.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    when {
                        stop.level != null -> Text(texts.levelLabel(stop.level), style = skin.label(13f), color = levelInk(stop.level))
                        stop.irregular -> Text(stringResource(R.string.serviceStatus_someTrainsSkip), style = skin.label(13f), color = colors.label)
                    }
                }
            }
        }
    }
}
