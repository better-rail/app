package com.betterrail.ui.status

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionKind
import com.betterrail.data.status.LineTrainEntry
import com.betterrail.data.status.LineTrains
import com.betterrail.data.status.RailLine
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.TrainKind
import com.betterrail.ui.theme.BetterRailTheme

/** The rows a long list opens with. One this short is also read faster than a filter over it. */
private const val MAX_TRAINS = 8

/** A list only this many rows longer is shown whole: a button isn't worth the two rows it hides */
private const val MAX_TRAINS_SLACK = 2

/** The status level whose colours the kind takes */
internal val TrainKind.level: ServiceStatusLevel
    get() = when (this) {
        TrainKind.PartlyCancelled -> ServiceStatusLevel.PartSuspended
        TrainKind.Cancelled -> ServiceStatusLevel.SevereDelays
        TrainKind.Delayed -> ServiceStatusLevel.MinorDelays
        TrainKind.Added -> ServiceStatusLevel.GoodService
    }

/**
 * The line page's trains that aren't running as scheduled, as one list in the order they leave, with a filter by what
 * became of them when it is long (iOS LineTrainList.swift). Every row has the same two lines, whatever became of the
 * train, so the list can be run down: rows that each said as much as there was to say were a headache to read.
 *
 * [bleed] is the page's margin at either side, which the filter scrolls across.
 */
@Composable
fun LineTrainList(
    trains: LineTrains,
    line: RailLine?,
    rail: RailLines,
    stations: StationsRepository,
    texts: StatusTexts,
    modifier: Modifier = Modifier,
    bleed: Dp = 0.dp,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    var chosen by rememberSaveable { mutableStateOf<TrainKind?>(null) }
    var showsAll by rememberSaveable { mutableStateOf(false) }
    val kinds = trains.kinds
    val filtered = kinds.size > 1 && trains.entries.size > MAX_TRAINS
    // A kind the last refresh emptied is no filter
    val filter = chosen?.takeIf { filtered && it in kinds }
    val entries = trains.entries(filter)
    val shown = if (showsAll || entries.size <= MAX_TRAINS + MAX_TRAINS_SLACK) entries else entries.take(MAX_TRAINS)

    Column(modifier.fillMaxWidth().testTag("line-trains"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(
            texts.trainListTitle(trains),
            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
            color = scheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
        )
        if (filtered) {
            Row(
                Modifier
                    // As wide as the screen, so a filter too long for it runs off the edge instead of stopping short of it
                    .layout { measurable, constraints ->
                        val extra = bleed.roundToPx()
                        val placeable = measurable.measure(constraints.copy(maxWidth = constraints.maxWidth + extra * 2))
                        layout(constraints.maxWidth, placeable.height) { placeable.place(-extra, 0) }
                    }
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = bleed),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                val choose = { kind: TrainKind? ->
                    chosen = kind
                    showsAll = false
                }
                KindChip(stringResource(R.string.serviceStatus_trainList_all), trains.entries.size, null, filter == null) { choose(null) }
                kinds.forEach { kind ->
                    KindChip(texts.trainKindLabel(kind), trains.count(kind), kind, filter == kind) { choose(kind) }
                }
            }
        }
        Card(
            shape = StatusCardShape,
            colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
            modifier = Modifier.fillMaxWidth(),
        ) {
            shown.forEachIndexed { index, entry ->
                // Which row is open stays with its train when a refresh moves it
                key(entry.train.trainNumber) {
                    TrainListRow(entry, line, rail, stations, texts, horizontalPadding = 16.dp, verticalPadding = 12.dp)
                }
                if (index < shown.lastIndex || shown.size < entries.size) {
                    HorizontalDivider(Modifier.padding(start = 16.dp), thickness = 0.5.dp, color = scheme.outlineVariant.copy(alpha = 0.6f))
                }
            }
            if (shown.size < entries.size) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .clickable(role = Role.Button) { showsAll = true }
                        .heightIn(min = 48.dp)
                        .testTag("line-trains-show-more"),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        stringResource(R.string.serviceStatus_trainList_showMore, (entries.size - shown.size).toString()),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                        color = BetterRailTheme.colors.link,
                    )
                }
            }
        }
    }
}

/**
 * The chosen one is the strong one: everything in the page's ink, a kind as a wash of its colour with a border. The
 * others are plain, the card's surface with a hairline around it.
 */
@Composable
private fun KindChip(label: String, count: Int, kind: TrainKind?, selected: Boolean, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark
    val level = kind?.level
    val ink = if (selected && level == null) scheme.surface else scheme.onSurface
    val fill = when {
        !selected -> statusCardContainer()
        level != null -> levelColor(level).tinted(if (dark) 0.28f else 0.16f)
        else -> scheme.onSurface
    }
    val border = when {
        !selected -> Modifier.border(1.dp, scheme.outlineVariant, CircleShape)
        level != null -> Modifier.border(1.5.dp, levelColor(level).copy(alpha = 0.65f), CircleShape)
        else -> Modifier
    }
    Row(
        Modifier
            .clip(CircleShape)
            .background(fill)
            .then(border)
            .selectable(selected = selected, role = Role.Tab, onClick = onClick)
            .heightIn(min = 40.dp)
            .padding(horizontal = 12.dp)
            .clearAndSetSemantics { contentDescription = "$label, $count" }
            .testTag("line-trains-filter-${kind?.name ?: "all"}"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            label,
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium).withSkin(skin.labelFont),
            color = ink,
            maxLines = 1,
        )
        Text(
            count.toString(),
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Normal, fontFeatureSettings = "tnum").withSkin(skin.labelFont),
            color = ink.copy(alpha = 0.75f),
            maxLines = 1,
        )
    }
}

/**
 * A train on a list of them: its number on a tag, where it is heading, and under that one quiet line on what became of
 * it. Tapping a train with a change to its route opens the rest: when it leaves, the stations and a map of them.
 */
@Composable
internal fun TrainListRow(
    entry: LineTrainEntry,
    line: RailLine?,
    rail: RailLines,
    stations: StationsRepository,
    texts: StatusTexts,
    horizontalPadding: Dp = 0.dp,
    verticalPadding: Dp = 0.dp,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    var isOpen by rememberSaveable { mutableStateOf(false) }
    val chevron by animateFloatAsState(if (isOpen) 180f else 0f, label = "chevron")
    val details = remember(entry, line, texts) { texts.trainNote(entry, line).details }
    val summary = remember(entry, line, texts) { texts.trainSummary(entry, line) }
    val description = remember(entry, line, texts) { texts.trainDescription(entry, line) }
    // The map draws disruptions: this one is the train's alone
    val missed = remember(entry, line) {
        line?.let(entry::missedSection)?.let {
            Disruption("train-${entry.train.trainNumber}", DisruptionKind.SkippedStops, ServiceStatusLevel.PartSuspended, section = it)
        }
    }
    val opens = details.isNotEmpty() || missed != null
    Column(Modifier.fillMaxWidth()) {
        Row(
            Modifier
                .fillMaxWidth()
                .then(if (opens) Modifier.clickable(role = Role.Button) { isOpen = !isOpen } else Modifier)
                .clearAndSetSemantics {
                    contentDescription = description
                    if (opens && isOpen) collapse { isOpen = false; true }
                    if (opens && !isOpen) expand { isOpen = true; true }
                }
                .testTag("line-train-${entry.train.trainNumber}")
                .padding(horizontal = horizontalPadding, vertical = verticalPadding),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                entry.train.trainNumber.toString(),
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum").withSkin(skin.labelFont),
                color = scheme.onSurface,
                textAlign = TextAlign.Center,
                maxLines = 1,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .background(statusPillContainer())
                    .widthIn(min = 50.dp)
                    .padding(horizontal = 6.dp, vertical = 4.dp),
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(
                    texts.trainHeading(entry),
                    style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
                Text(
                    summary,
                    style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum").withSkin(skin.labelFont),
                    color = if (entry.kind == TrainKind.Cancelled) BetterRailTheme.colors.destroy else scheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (opens) {
                Icon(
                    Icons.Filled.KeyboardArrowDown,
                    contentDescription = null,
                    tint = scheme.onSurfaceVariant,
                    modifier = Modifier.size(20.dp).graphicsLayer { rotationZ = chevron },
                )
            }
        }
        AnimatedVisibility(
            visible = isOpen && opens,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            Column(
                Modifier.fillMaxWidth().padding(horizontal = horizontalPadding).padding(bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                details.forEach {
                    Text(it, style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont), color = scheme.onSurface)
                }
                if (line != null && missed != null) DisruptionMap(line.id, missed, rail, stations, texts)
            }
        }
    }
}
