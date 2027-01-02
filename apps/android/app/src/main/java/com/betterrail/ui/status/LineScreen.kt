package com.betterrail.ui.status

import androidx.compose.animation.animateContentSize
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
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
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
import androidx.compose.ui.res.pluralStringResource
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
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.dayTypeForLine
import com.betterrail.data.status.hasNotice
import com.betterrail.data.status.lineStops
import com.betterrail.data.status.trainList
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.LoadingIndicator
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme

/**
 * A line's status (RN line-screen.tsx, line-details.tsx): how it is running or what is
 * wrong on it, then its stations, with the line itself on the map behind the sheet. Tap a station for its card.
 */
@Composable
fun LineScreen(
    lineId: String,
    onBack: () -> Unit,
    onSelectStation: (String) -> Unit,
    onSelectTrain: (Int) -> Unit = {},
    viewModel: ServiceStatusViewModel = hiltViewModel(),
) {
    val state by viewModel.status.collectAsStateWithLifecycle()
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    // A line the railway has since replaced opens the line that took over (iOS LinePanel)
    val lineId = remember(rail, lineId) { rail.lineInForce(lineId)?.id ?: lineId }
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val haptics = rememberHaptics()
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val line = rail.line(lineId)
    val status = state.data?.lines?.firstOrNull { it.lineId == lineId }
    // The timetable the line's stations are listed from: today's, unless the line doesn't run today. Re-read every
    // minute, so a page left open across the service day's change (04:30) moves to the new day's timetable
    val minute by remember { israelMinutes() }.collectAsStateWithLifecycle(IsraelTime.now())
    val dayType = remember(rail, lineId, minute) { rail.dayTypeForLine(lineId, minute) }
    val select = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("service_status_station_pressed", mapOf("stationId" to stationId, "source" to "line"))
        onSelectStation(stationId)
    }

    val selectTrain = { trainNumber: Int ->
        haptics.perform(HapticFeedbackType.ContextClick)
        onSelectTrain(trainNumber)
    }

    val title = line?.name?.forLanguage(texts.language) ?: status?.let(texts::lineName).orEmpty()
    val bandColor = parseHex(line?.color ?: status?.line?.color)
    val bandText = line?.textColor?.let(::parseHex) ?: contrastText(bandColor)
    val scroll = rememberScrollState()

    val overMap = isLineOnMap()
    // While all is well, how many trains are out; otherwise the page has the trouble to tell of
    val activeTrains = status?.trains?.active?.takeIf { it > 0 && status.level == ServiceStatusLevel.GoodService }
        ?.let { pluralStringResource(R.plurals.serviceStatus_trainsActive, it, it.toString()) }
    StatusScaffold(
        title = title,
        onBack = onBack,
        subtitle = status?.let { StatusSubtitle(it.level, texts.lineLevels(it), short = texts.levelLabel(it.level)) },
    ) { modifier ->
        Column(
            modifier
                .verticalScroll(scroll)
                .animateContentSize()
                .padding(horizontal = PagePadding)
                .padding(bottom = 28.dp)
                .navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            // On its own page the line's name is the title
            if (line == null) LineHeroBanner(title = title, bandColor = bandColor, bandText = bandText)

            when {
                state.data == null && state.error == null -> Box(Modifier.fillMaxWidth().padding(vertical = 24.dp), contentAlignment = Alignment.Center) {
                    LoadingIndicator(Modifier.size(48.dp), color = scheme.primary)
                }
                state.data == null -> StatusError(onRetry = viewModel::refresh)
                status != null && status.disruptions.isNotEmpty() -> Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    // What a disruption has to say beyond its trains, then the trains of all of them as one list
                    val notices = remember(status) { status.disruptions.filter { it.hasNotice || it.trains.isEmpty() } }
                    val trains = remember(status) { status.trainList() }
                    if (notices.isNotEmpty()) {
                        DisruptionCards(notices, { lineId }, rail, viewModel.stations, texts, showTrains = false, showMap = !overMap)
                    }
                    if (trains.entries.isNotEmpty()) {
                        LineTrainList(
                            trains = trains,
                            line = line,
                            rail = rail,
                            stations = viewModel.stations,
                            texts = texts,
                            bleed = PagePadding,
                            showHeading = notices.isNotEmpty(),
                            onSelectTrain = selectTrain,
                        )
                    }
                }
                status != null && (line == null || status.level != ServiceStatusLevel.GoodService) -> StatusSummary(status, texts)
            }

            if (line != null) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    StatusHeading(stringResource(R.string.serviceStatus_stationsOnLine), activeTrains)
                    LineStations(line, status, dayType, rail, texts, select)
                }
            }
        }
    }
}

/** The page's margin at either side */
private val PagePadding = 16.dp

/**
 * The line's header in its own colour: just its name, used when the line isn't in the local catalogue.
 */
@Composable
private fun LineHeroBanner(title: String, bandColor: Color, bandText: Color) {
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark
    Surface(
        shape = StatusHeroShape,
        color = bandColor,
        shadowElevation = if (dark) 0.dp else 2.dp,
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() },
    ) {
        Text(
            title,
            style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
            color = bandText,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.fillMaxWidth().padding(20.dp),
        )
    }
}

/** Nothing wrong on the line: how it is running, in a sentence, and how many trains are out. */
@Composable
private fun StatusSummary(status: LineStatus, texts: StatusTexts) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark
    val color = levelColor(status.level)
    Card(
        shape = StatusCardShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
    ) {
        Row(
            Modifier.fillMaxWidth().padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Box(
                Modifier.size(44.dp).clip(RoundedCornerShape(14.dp)).background(color.tinted(if (dark) 0.22f else 0.15f)),
                contentAlignment = Alignment.Center,
            ) {
                if (status.level == ServiceStatusLevel.GoodService) {
                    Icon(Icons.Filled.Check, contentDescription = null, tint = color, modifier = Modifier.size(22.dp))
                } else {
                    Box(Modifier.size(12.dp).clip(CircleShape).background(color))
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    texts.levelDescription(status.level),
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
                if (status.trains.active > 0) {
                    Text(
                        pluralStringResource(R.plurals.serviceStatus_trainsActive, status.trains.active, status.trains.active.toString()),
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

private val ROW_HEIGHT = 56.dp
private val DOT_SIZE = 13.dp
private val BADGE_SIZE = 20.dp

/**
 * The line's stations top to bottom, as a strip in its colour, like a route diagram on a platform (RN
 * line-stations.tsx): where it calls, with the level under the name of each station a disruption names.
 */
@Composable
private fun LineStations(line: RailLine, status: LineStatus?, dayType: DayType, rail: RailLines, texts: StatusTexts, onSelectStation: (String) -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val cardBg = statusCardContainer()
    val lineColor = parseHex(line.color)
    val stops = remember(rail, line, status, dayType) { rail.lineStops(line, status, dayType) }
    val dark = BetterRailTheme.colors.isDark
    Surface(
        shape = StatusCardShape,
        color = cardBg,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
            stops.forEachIndexed { index, stop ->
                val first = index == 0
                val last = index == stops.lastIndex
                Column(Modifier.fillMaxWidth()) {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .height(IntrinsicSize.Min)
                            .heightIn(min = ROW_HEIGHT)
                            .ignoreSlides()
                            .clickable(role = Role.Button) { onSelectStation(stop.stationId) }
                            .semantics(mergeDescendants = true) {}
                            .padding(end = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(Modifier.width(52.dp).fillMaxHeight(), contentAlignment = Alignment.Center) {
                            Column(Modifier.fillMaxHeight().width(6.dp)) {
                                Box(Modifier.weight(1f).fillMaxWidth().background(if (first) Color.Transparent else lineColor))
                                Box(Modifier.weight(1f).fillMaxWidth().background(if (last) Color.Transparent else lineColor))
                            }
                            if (stop.level != null) {
                                // As on iOS: a neutral disc with a "!" for a station a disruption names; the level is in words beside it
                                val disc = if (dark) Color(0xFFF2F2F7) else Color(0xFF1C1C1F)
                                val mark = if (dark) Color(0xFF0D1221) else Color.White
                                Canvas(Modifier.size(BADGE_SIZE)) {
                                    drawCircle(disc)
                                    val unit = size.width / 24f
                                    drawLine(mark, Offset(12f * unit, 6.2f * unit), Offset(12f * unit, 13.4f * unit), strokeWidth = 3.0f * unit, cap = StrokeCap.Round)
                                    drawCircle(mark, radius = 1.7f * unit, center = Offset(12f * unit, 17.6f * unit))
                                }
                            } else {
                                val size = if (first || last) DOT_SIZE + 5.dp else DOT_SIZE
                                Box(
                                    Modifier
                                        .size(size)
                                        .clip(CircleShape)
                                        .background(cardBg)
                                        .border(if (first || last) 4.dp else 3.dp, lineColor, CircleShape),
                                )
                            }
                        }
                        Column(
                            Modifier.weight(1f).padding(vertical = 10.dp, horizontal = 4.dp),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                texts.stationName(stop.stationId),
                                style = MaterialTheme.typography.bodyLarge.copy(
                                    fontWeight = if (first || last) FontWeight.Bold else FontWeight.Medium,
                                ).withSkin(skin.stopNameFont),
                                color = scheme.onSurface,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            when {
                                stop.level != null -> Text(
                                    texts.stopNote(stop).orEmpty(),
                                    style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                                    color = levelInk(stop.level),
                                )
                                stop.irregular || stop.shortTerminal -> Text(
                                    stringResource(if (stop.irregular) R.string.serviceStatus_someTrainsSkip else R.string.serviceStatus_someTrainsEnd),
                                    style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                                    color = scheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
