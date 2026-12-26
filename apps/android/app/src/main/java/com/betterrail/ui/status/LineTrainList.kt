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
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.status.LineTrainEntry
import com.betterrail.data.status.LineTrains
import com.betterrail.data.status.RailLine
import com.betterrail.data.status.SEVERE_DELAY_MINUTES
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.TrainDirection
import com.betterrail.data.status.TrainKind
import com.betterrail.data.status.directionsOf
import com.betterrail.ui.theme.BetterRailTheme
import kotlin.math.roundToInt

/** A list this short is read faster than a filter over it */
private const val MAX_TRAINS_UNFILTERED = 8

/** The rows a way opens with when its list is long: more when it is the only way, as the other isn't waiting under it */
private const val MAX_TRAINS_ONE_WAY = 8
private const val MAX_TRAINS_EACH_WAY = 4

/** A way that is only this many rows longer is shown whole: a button isn't worth the two rows it hides */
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
 * The line page's trains that aren't running as scheduled, as one list: by the way they head and then in the order
 * they leave, under a heading that says how many they are, with a filter by what became of them when the list is long
 * (iOS LineTrainList.swift). On a day of many changes a card per kind made the rider read the page four times over to
 * find one train. A row is a line of a departure board: the time, right beside it what became of the train after a dot
 * in the colour of how bad that is, and under that the train's number, quieter.
 *
 * [bleed] is the page's margin at either side, which the filter scrolls across.
 */
@Composable
fun LineTrainList(trains: LineTrains, line: RailLine?, texts: StatusTexts, modifier: Modifier = Modifier, bleed: Dp = 0.dp) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    var chosen by rememberSaveable { mutableStateOf<TrainKind?>(null) }
    // The ways whose list was opened in full, by the station they head towards
    var opened by rememberSaveable { mutableStateOf(emptyList<String>()) }
    val kinds = trains.kinds
    val filtered = kinds.size > 1 && trains.entries.size > MAX_TRAINS_UNFILTERED
    // A kind the last refresh emptied is no filter
    val filter = chosen?.takeIf { filtered && it in kinds }
    val directions = remember(trains, filter, line) { directionsOf(trains.entries(filter), line, among = trains.entries) }
    val limit = if (directions.size == 1) MAX_TRAINS_ONE_WAY else MAX_TRAINS_EACH_WAY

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
                    opened = emptyList()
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
            Column(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                val stretch = trains.stretch
                if (stretch != null && (filter == null || filter == TrainKind.PartlyCancelled)) {
                    Text(
                        texts.stretchSummary(stretch),
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium, lineBreak = LineBreak.Heading).withSkin(skin.labelFont),
                        color = scheme.onSurface,
                        modifier = Modifier
                            .padding(horizontal = 10.dp, vertical = 4.dp)
                            .fillMaxWidth()
                            .clip(StatusInsetShape)
                            .background(statusInsetContainer())
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                    )
                }
                directions.forEachIndexed { at, direction ->
                    if (at > 0) HorizontalDivider(Modifier.padding(top = 6.dp), color = scheme.outlineVariant.copy(alpha = 0.75f))
                    DirectionTrains(
                        direction = direction,
                        limit = if (direction.towardsStationId in opened) Int.MAX_VALUE else limit,
                        line = line,
                        texts = texts,
                        onShowAll = { opened = opened + direction.towardsStationId },
                    )
                }
            }
        }
    }
}

/** The trains heading one way, under where that is; a long list opens with its first rows and a button for the rest. */
@Composable
private fun DirectionTrains(direction: TrainDirection, limit: Int, line: RailLine?, texts: StatusTexts, onShowAll: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val entries = direction.entries
    val shown = if (entries.size <= limit.toLong() + MAX_TRAINS_SLACK) entries else entries.take(limit)
    val divider = scheme.outlineVariant.copy(alpha = 0.4f)
    Text(
        texts.trainDirection(direction.towardsStationId),
        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold).withSkin(skin.labelFont),
        color = scheme.onSurface,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 10.dp, bottom = 4.dp).semantics { heading() },
    )
    shown.forEachIndexed { index, entry ->
        TrainListRow(
            entry, line, texts,
            Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
            // Only a train that ends short of where the others head says where
            showsHeading = entry.train.destinationStationId != direction.towardsStationId,
        )
        if (index < shown.lastIndex || shown.size < entries.size) HorizontalDivider(Modifier.padding(horizontal = 16.dp), thickness = 0.5.dp, color = divider)
    }
    if (shown.size < entries.size) {
        Box(
            Modifier
                .fillMaxWidth()
                .clickable(role = Role.Button, onClick = onShowAll)
                .heightIn(min = 44.dp)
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

/**
 * The chosen one is the strong one: everything in the page's ink, a kind as a wash of its colour with a border. The
 * others are plain, the card's surface with a hairline around it. A kind carries the dot its rows carry.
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
        if (level != null) Box(Modifier.size(StatusDotSize).background(levelColor(level), CircleShape))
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
 * A train on a list of them: when it leaves, beside the time what became of it (what a train that runs part of its
 * route does instead, how late it is, or that it is cancelled), and under that its number. The news is in the page's
 * ink after a dot in the colour of how bad it is: as coloured text, three colours down a long list were hard on the
 * eye. On a list that isn't under the way its trains head, where it is heading comes first.
 */
@Composable
internal fun TrainListRow(
    entry: LineTrainEntry,
    line: RailLine?,
    texts: StatusTexts,
    modifier: Modifier = Modifier,
    showsHeading: Boolean = true,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val note = remember(entry, line, texts) { texts.trainNote(entry, line) }
    val description = remember(entry, line, texts) { texts.trainDescription(entry, line) }
    val cancelled = entry.kind == TrainKind.Cancelled
    val body = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont)
    val small = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont)
    Row(modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = description }, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.widthIn(min = 50.dp).alignByBaseline()) {
            Text(
                texts.trainTime(entry),
                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum").withSkin(skin.labelFont),
                color = if (cancelled) scheme.onSurfaceVariant else scheme.onSurface,
                textDecoration = if (cancelled) TextDecoration.LineThrough else null,
                maxLines = 1,
            )
        }
        Column(Modifier.weight(1f).alignByBaseline(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            if (showsHeading) {
                Text(
                    texts.trainHeading(entry),
                    style = body.copy(fontWeight = FontWeight.SemiBold),
                    color = if (cancelled) scheme.onSurfaceVariant else scheme.onSurface,
                )
            }
            note.news.forEach {
                NewsLine(it, entry.kind.level, body.copy(fontWeight = FontWeight.SemiBold, lineBreak = LineBreak.Heading))
            }
            note.detail?.let { Text(it, style = small, color = scheme.onSurfaceVariant) }
            val late = texts.trainLateness(entry)
            if (cancelled) {
                NewsLine(stringResource(R.string.serviceStatus_cancelled), ServiceStatusLevel.SevereDelays, body.copy(fontWeight = FontWeight.SemiBold))
            } else if (late != null) {
                val severe = entry.train.delayMinutes >= SEVERE_DELAY_MINUTES
                // Under a change to the train's route it is the lesser news, and smaller
                val style = if (note.news.isEmpty()) body else MaterialTheme.typography.labelMedium.withSkin(skin.labelFont)
                NewsLine(
                    late,
                    if (severe) ServiceStatusLevel.SevereDelays else ServiceStatusLevel.MinorDelays,
                    style.copy(fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum"),
                )
            }
            Text(texts.trainNumber(entry), style = small.copy(fontFeatureSettings = "tnum"), color = scheme.onSurfaceVariant)
            note.replacement?.let { Text(it, style = small, color = scheme.onSurfaceVariant) }
        }
    }
}

/** The dot that says how bad a piece of news is */
private val StatusDotSize = 7.dp

/** A piece of news about a train: a dot in the colour of how bad it is, level with the first line, and the news in the page's ink. */
@Composable
private fun NewsLine(text: String, level: ServiceStatusLevel, style: TextStyle) {
    // Its middle at the middle of the letters, which stand some 0.7 of the type's size over the baseline
    val rise = with(LocalDensity.current) { ((style.fontSize.toPx() * 0.7f - StatusDotSize.toPx()) / 2).roundToInt() }
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(
            Modifier
                .alignBy { it.measuredHeight + rise }
                .size(StatusDotSize)
                .background(levelColor(level), CircleShape),
        )
        Text(text, style = style, color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.weight(1f, fill = false).alignByBaseline())
    }
}
