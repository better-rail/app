package com.betterrail.ui.status

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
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
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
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
    val scheme = MaterialTheme.colorScheme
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

    val title = line?.name?.forLanguage(texts.language) ?: status?.let(texts::lineName).orEmpty()
    val bandColor = parseHex(line?.color ?: status?.line?.color)
    val bandText = line?.textColor?.let(::parseHex) ?: contrastText(bandColor)
    val levelText = when {
        status != null -> texts.levelLabel(status.level)
        state.data == null && state.error == null -> "…"
        else -> texts.levelLabel(ServiceStatusLevel.Unknown)
    }

    val scroll = rememberScrollState()
    val collapseThresholdPx = with(LocalDensity.current) { 96.dp.toPx() }
    val showLineInTopBar by remember { derivedStateOf { title.isNotEmpty() && scroll.value > collapseThresholdPx } }
    val defaultTitle = stringResource(R.string.serviceStatus_lineDetails)

    StatusScaffold(
        title = defaultTitle,
        onBack = onBack,
        titleContent = {
            AnimatedContent(
                targetState = showLineInTopBar,
                transitionSpec = { fadeIn(tween(180)) togetherWith fadeOut(tween(150)) },
                label = "lineTopBarTitle",
            ) { collapsed ->
                if (collapsed) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(Modifier.width(5.dp).height(20.dp).clip(CircleShape).background(bandColor))
                        Text(
                            title,
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
                            color = scheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                } else {
                    Text(
                        defaultTitle,
                        style = MaterialTheme.typography.titleLarge.withSkin(skin.headingFont),
                        color = scheme.onSurface,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        },
    ) { modifier ->
        Column(
            modifier
                .verticalScroll(scroll)
                .padding(horizontal = 16.dp)
                .padding(top = 8.dp, bottom = 28.dp)
                .navigationBarsPadding()
                .animateContentSize(),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            LineHeroBanner(title = title, levelText = levelText, bandColor = bandColor, bandText = bandText)

            when {
                state.data == null && state.error == null -> Box(Modifier.fillMaxWidth().padding(vertical = 24.dp), contentAlignment = Alignment.Center) {
                    LoadingIndicator(Modifier.size(48.dp), color = scheme.primary)
                }
                state.data == null -> StatusError(onRetry = viewModel::refresh)
                status != null && status.disruptions.isNotEmpty() -> Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    status.disruptions.forEach { DisruptionCard(it, lineId, rail, viewModel.stations, texts) }
                }
                status != null -> StatusSummary(status, texts)
            }

            if (line != null) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        stringResource(R.string.serviceStatus_lineStations),
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                        color = scheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
                    )
                    LineStations(line, status, dayType, rail, texts, select)
                }
            }
        }
    }
}

/** The line's expressive hero header in its own brand colour with a clean status pill underneath. */
@Composable
private fun LineHeroBanner(title: String, levelText: String, bandColor: Color, bandText: Color) {
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark
    Surface(
        shape = StatusHeroShape,
        color = bandColor,
        shadowElevation = if (dark) 0.dp else 2.dp,
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() },
    ) {
        Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(
                title,
                style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
                color = bandText,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
                modifier = Modifier
                    .clip(CircleShape)
                    .background(bandText.copy(alpha = 0.16f))
                    .padding(horizontal = 12.dp, vertical = 5.dp),
            ) {
                Box(Modifier.size(7.dp).clip(CircleShape).background(bandText))
                Text(
                    levelText,
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                    color = bandText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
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
        colors = CardDefaults.cardColors(containerColor = statusHeroContainer(status.level)),
        border = BorderStroke(1.dp, statusAccentBorder(color)),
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
                        stringResource(R.string.serviceStatus_trainsActive, status.trains.active.toString()),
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
private val BADGE_SIZE = 22.dp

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
    val stops = remember(line, status, dayType) { rail.lineStops(line, status, dayType) }
    Surface(
        shape = StatusCardShape,
        color = cardBg,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
            stops.forEachIndexed { index, stop ->
                val first = index == 0
                val last = index == stops.lastIndex
                val stopLevelColor = stop.level?.let { levelColor(it) }
                Column(Modifier.fillMaxWidth()) {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .height(IntrinsicSize.Min)
                            .heightIn(min = ROW_HEIGHT)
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
                            if (stopLevelColor != null) {
                                // A disruption badge on the track: high-contrast disc in the level's colour with a card halo
                                val mark = contrastText(stopLevelColor)
                                Canvas(Modifier.size(BADGE_SIZE)) {
                                    drawCircle(cardBg)
                                    drawCircle(stopLevelColor, radius = size.minDimension / 2f - 1.5.dp.toPx())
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
                                    texts.levelLabel(stop.level),
                                    style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                                    color = levelInk(stop.level),
                                )
                                stop.irregular -> Text(
                                    stringResource(R.string.serviceStatus_someTrainsSkip),
                                    style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                                    color = scheme.onSurfaceVariant,
                                )
                            }
                        }
                        Icon(
                            Icons.AutoMirrored.Filled.KeyboardArrowRight,
                            contentDescription = null,
                            tint = scheme.onSurfaceVariant.copy(alpha = 0.55f),
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    if (!last) {
                        HorizontalDivider(
                            modifier = Modifier.padding(start = 52.dp, end = 16.dp),
                            thickness = 0.5.dp,
                            color = scheme.outlineVariant.copy(alpha = 0.45f),
                        )
                    }
                }
            }
        }
    }
}
