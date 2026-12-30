package com.betterrail.ui.status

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
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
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
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.stations.StationsRepository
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
 * The line page's trains that aren't running as scheduled (iOS LineTrainList.swift): one crisp row per train (number
 * badge, destination, and trailing status), with a filter by kind and a "Show more" fold when the list is long. A train
 * whose route changed opens its own detail page on tap; a cancelled one says when and where it was due to leave.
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
    showHeading: Boolean = false,
    onSelectTrain: ((Int) -> Unit)? = null,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    var chosen by rememberSaveable { mutableStateOf<TrainKind?>(null) }
    var showsAll by rememberSaveable { mutableStateOf(false) }
    val kinds = trains.kinds
    val filtered = kinds.size > 1 && trains.entries.size > MAX_TRAINS
    // A kind the last refresh emptied is no filter
    val filter = chosen?.takeIf { filtered && it in kinds }
    val entries = if (filter == null) trains.displayEntries else trains.entries(filter)
    val shown = if (showsAll || entries.size <= MAX_TRAINS + MAX_TRAINS_SLACK) entries else entries.take(MAX_TRAINS)

    Column(modifier.fillMaxWidth().testTag("line-trains"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (showHeading) {
            Text(
                texts.trainListTitle(trains),
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
                color = scheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() },
            )
        }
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
        Column(Modifier.fillMaxWidth()) {
            shown.forEachIndexed { index, entry ->
                if (index > 0) {
                    HorizontalDivider(thickness = 0.5.dp, color = scheme.outlineVariant.copy(alpha = 0.6f))
                }
                key(entry.train.trainNumber) {
                    TrainListRow(
                        entry = entry,
                        line = line,
                        rail = rail,
                        stations = stations,
                        texts = texts,
                        verticalPadding = 12.dp,
                        onSelect = if (entry.kind == TrainKind.PartlyCancelled) onSelectTrain else null,
                    )
                }
            }
            if (shown.size < entries.size) {
                HorizontalDivider(thickness = 0.5.dp, color = scheme.outlineVariant.copy(alpha = 0.6f))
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
 * One affected train row (iOS TrainListRow): its number badge, its destination, and its short trailing status. Tapping
 * a rerouted train opens its details.
 */
@Composable
internal fun TrainListRow(
    entry: LineTrainEntry,
    line: RailLine?,
    @Suppress("UNUSED_PARAMETER") rail: RailLines,
    @Suppress("UNUSED_PARAMETER") stations: StationsRepository,
    texts: StatusTexts,
    horizontalPadding: Dp = 0.dp,
    verticalPadding: Dp = 8.dp,
    onSelect: ((Int) -> Unit)? = null,
    showsDisclosure: Boolean = false,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val opens = onSelect != null
    val statusText = remember(entry, texts) { texts.trainRowStatus(entry) }
    val detail = remember(entry, line, opens, texts) {
        texts.trainScheduled(entry) ?: if (!opens && entry.kind == TrainKind.PartlyCancelled) texts.trainSummary(entry, line) else null
    }
    val description = remember(entry, line, texts) { texts.trainDescription(entry, line) }
    val statusColor = when (entry.kind) {
        TrainKind.Cancelled -> BetterRailTheme.colors.destroy
        TrainKind.Added -> levelInk(ServiceStatusLevel.GoodService)
        TrainKind.PartlyCancelled, TrainKind.Delayed -> scheme.onSurfaceVariant
    }

    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .then(if (opens) Modifier.clickable(role = Role.Button) { onSelect(entry.train.trainNumber) } else Modifier)
            .clearAndSetSemantics { contentDescription = description }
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
                .clip(RoundedCornerShape(7.dp))
                .background(statusPillContainer())
                .widthIn(min = 50.dp)
                .padding(horizontal = 6.dp, vertical = 4.dp),
        )
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                texts.trainHeading(entry),
                style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                color = scheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (detail != null) {
                Text(
                    detail,
                    style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum").withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (opens || entry.kind != TrainKind.PartlyCancelled) {
            Text(
                statusText,
                style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum").withSkin(skin.labelFont),
                color = statusColor,
                maxLines = 1,
            )
        }
        if (opens || showsDisclosure) {
            Icon(
                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = scheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
        }
    }
}
