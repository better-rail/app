package com.betterrail.ui.status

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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.status.ReplacementTrain
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionKind
import com.betterrail.data.status.LineTrainEntry
import com.betterrail.data.status.RailLine
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.TrainStop
import com.betterrail.data.status.dayTypeForLine
import com.betterrail.data.status.trainList
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme

/**
 * A train whose route changed, pushed from its line's page (iOS LineTrainScreen.swift): where it runs on the map, its
 * heading and delay, any replacement train, and its stations in travel order with skipped or cancelled stops struck
 * through in place. Tapping any station opens its card.
 */
@Composable
fun LineTrainScreen(
    lineId: String,
    trainNumber: Int,
    onBack: () -> Unit,
    onSelectStation: (String) -> Unit,
    viewModel: ServiceStatusViewModel = hiltViewModel(),
) {
    val state by viewModel.status.collectAsStateWithLifecycle()
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val resolvedLineId = remember(rail, lineId) { rail.lineInForce(lineId)?.id ?: lineId }
    val line = rail.line(resolvedLineId)
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val haptics = rememberHaptics()
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark

    val liveEntry = remember(state.data, resolvedLineId, trainNumber) {
        state.data?.lines?.firstOrNull { it.lineId == resolvedLineId }?.trainList()?.entries?.firstOrNull {
            it.train.trainNumber == trainNumber
        }
    }
    var lastEntry by remember(resolvedLineId, trainNumber) { mutableStateOf<LineTrainEntry?>(null) }
    LaunchedEffect(liveEntry) { if (liveEntry != null) lastEntry = liveEntry }
    val entry = liveEntry ?: lastEntry

    val selectStation = { stationId: String ->
        haptics.perform(HapticFeedbackType.ContextClick)
        Analytics.track("service_status_station_pressed", mapOf("stationId" to stationId, "source" to "line_train"))
        onSelectStation(stationId)
    }

    val scroll = rememberScrollState()

    StatusScaffold(title = stringResource(R.string.serviceStatus_trainNumber, trainNumber.toString()), onBack = onBack) { modifier ->
        Column(
            modifier
                .verticalScroll(scroll)
                .padding(horizontal = 16.dp)
                .padding(top = 8.dp, bottom = 28.dp)
                .navigationBarsPadding()
                .testTag("line-train-screen"),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            when {
                line != null && entry != null -> {
                    // Over the status map, that map shows the train
                    if (!isLineOnMap()) {
                        val missed = remember(entry, line) {
                            entry.missedSection(line)?.let {
                                Disruption("train-${entry.train.trainNumber}", DisruptionKind.SkippedStops, ServiceStatusLevel.PartSuspended, section = it)
                            }
                        }
                        if (missed != null) {
                            DisruptionMap(line.id, missed, rail, viewModel.stations, texts)
                        } else {
                            val dayType = remember(rail, line.id) { rail.dayTypeForLine(line.id, IsraelTime.now()) }
                            RailMap(
                                rail = rail,
                                stations = viewModel.stations,
                                status = emptyList(),
                                dayType = dayType,
                                selectedLineId = line.id,
                                interactive = false,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(260.dp)
                                    .clip(StatusCardShape)
                                    .border(1.dp, scheme.outlineVariant.copy(alpha = 0.55f), StatusCardShape),
                            )
                        }
                    }

                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            texts.trainHeading(entry),
                            style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
                            color = scheme.onSurface,
                            modifier = Modifier.semantics { heading() },
                        )
                        texts.trainLateness(entry)?.let { late ->
                            Text(
                                late,
                                style = MaterialTheme.typography.bodyLarge.copy(fontFeatureSettings = "tnum").withSkin(skin.labelFont),
                                color = scheme.onSurfaceVariant,
                            )
                        }
                    }

                    entry.train.replacement?.let { ReplacementTrainCard(it, texts) }

                    val stops = remember(entry, line, rail) { entry.stops(line, rail) }
                    TrainStopsStrip(
                        stops = stops,
                        lineColor = parseHex(line.color),
                        greyColor = if (dark) Color(0xFF737373) else Color(0xFFB8B8B8),
                        texts = texts,
                        onSelectStation = selectStation,
                    )
                }
                state.data == null && state.error == null -> Box(Modifier.fillMaxWidth().padding(vertical = 24.dp), contentAlignment = Alignment.Center) {
                    LoadingIndicator(Modifier.size(48.dp), color = scheme.primary)
                }
                state.data == null -> StatusError(onRetry = viewModel::refresh)
            }
        }
    }
}

@Composable
private fun ReplacementTrainCard(replacement: ReplacementTrain, texts: StatusTexts) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Card(
        shape = StatusCardShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.testTag("line-train-replacement"),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(14.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                replacement.trainNumber.toString(),
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum").withSkin(skin.labelFont),
                color = scheme.onSurface,
                textAlign = TextAlign.Center,
                maxLines = 1,
                modifier = Modifier
                    .clip(RoundedCornerShape(7.dp))
                    .background(statusPillContainer())
                    .widthIn(min = 50.dp)
                    .padding(horizontal = 6.dp, vertical = 4.dp),
            )
            Text(
                stringResource(
                    R.string.serviceStatus_partlyCancelled_replacement,
                    replacement.trainNumber.toString(),
                    texts.stationName(replacement.originStationId),
                    clockTime(replacement.departureTime),
                ),
                style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum").withSkin(skin.labelFont),
                color = scheme.onSurface,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

private val TRAIN_STOP_ROW_HEIGHT = 48.dp
private val TRAIN_STOP_DOT_SIZE = 14.dp

@Composable
private fun TrainStopsStrip(
    stops: List<TrainStop>,
    lineColor: Color,
    greyColor: Color,
    texts: StatusTexts,
    onSelectStation: (String) -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val cardBg = statusCardContainer()
    val notStopping = stringResource(R.string.serviceStatus_trainList_notStopping)
    Surface(
        shape = StatusCardShape,
        color = cardBg,
        modifier = Modifier.fillMaxWidth().testTag("train-stops"),
    ) {
        Column(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
            stops.forEachIndexed { index, stop ->
                val first = index == 0
                val last = index == stops.lastIndex
                val stationName = texts.stationName(stop.stationId)
                val clock = stop.time?.let(::clockTime)
                val description = buildList {
                    add(stationName)
                    if (clock != null) add(clock)
                    if (!stop.calls) add(notStopping)
                }.joinToString(", ")

                Row(
                    Modifier
                        .fillMaxWidth()
                        .height(IntrinsicSize.Min)
                        .heightIn(min = TRAIN_STOP_ROW_HEIGHT)
                        .ignoreSlides()
                        .clickable(role = Role.Button) { onSelectStation(stop.stationId) }
                        .clearAndSetSemantics { contentDescription = description }
                        .testTag("train-stop-${stop.stationId}")
                        .padding(end = 16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(Modifier.width(52.dp).fillMaxHeight(), contentAlignment = Alignment.Center) {
                        Column(Modifier.fillMaxHeight().width(6.dp)) {
                            Box(
                                Modifier.weight(1f).fillMaxWidth().background(
                                    when {
                                        first -> Color.Transparent
                                        stop.railAboveRuns -> lineColor
                                        else -> greyColor
                                    },
                                ),
                            )
                            Box(
                                Modifier.weight(1f).fillMaxWidth().background(
                                    when {
                                        last -> Color.Transparent
                                        stop.railBelowRuns -> lineColor
                                        else -> greyColor
                                    },
                                ),
                            )
                        }
                        if (stop.calls) {
                            val size = if (stop.isEndpoint) TRAIN_STOP_DOT_SIZE + 4.dp else TRAIN_STOP_DOT_SIZE
                            Box(
                                Modifier
                                    .size(size)
                                    .clip(CircleShape)
                                    .background(cardBg)
                                    .border(if (stop.isEndpoint) 4.dp else 3.dp, lineColor, CircleShape),
                            )
                        }
                    }

                    Text(
                        stationName,
                        style = MaterialTheme.typography.bodyLarge.copy(
                            fontWeight = if (stop.isEndpoint) FontWeight.Bold else FontWeight.Normal,
                            textDecoration = if (stop.calls) TextDecoration.None else TextDecoration.LineThrough,
                        ).withSkin(skin.stopNameFont),
                        color = if (stop.calls) scheme.onSurface else scheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f).padding(end = 12.dp),
                    )

                    if (clock != null) {
                        Text(
                            clock,
                            style = MaterialTheme.typography.bodyLarge.copy(
                                fontWeight = if (stop.calls) FontWeight.Bold else FontWeight.Normal,
                                fontFeatureSettings = "tnum",
                                textDecoration = if (stop.calls) TextDecoration.None else TextDecoration.LineThrough,
                            ).withSkin(skin.labelFont),
                            color = if (stop.calls) scheme.onSurface else scheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
}
