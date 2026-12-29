package com.betterrail.ui.status

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddCircle
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.betterrail.R
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionKind
import com.betterrail.data.status.DisruptionSource
import com.betterrail.data.status.LineTrainEntry
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.TransportMode
import com.betterrail.data.status.TravelAlternative
import com.betterrail.data.status.trainKind
import com.betterrail.ui.ExternalActions
import com.betterrail.ui.theme.BetterRailTheme

private const val MAX_TRAINS_SHOWN = 12

internal val CardShape = StatusCardShape

/**
 * One thing wrong on a line, as a notice in its level's colour laid out to be scanned (iOS DisruptionCard.swift): what in
 * a few words, where in large type, why and until when on one quiet line, a picture of where on the map, then the ways
 * around it and the trains it concerns as two inset blocks.
 * With [lineId], the picture of where on the map, when the disruption names a stretch. The line's page lists the trains
 * of all its disruptions together under the cards, and leaves them out of each ([showTrains]). [inGroup] makes it a row
 * of the one card several disruptions share ([DisruptionCards]): plain, with colour in its title alone, and without its
 * source, which the card gives for all of them. With [onSelectTrain], a card about one train whose route changed opens
 * that train's page, on its line.
 */
@Composable
private fun DisruptionCard(
    disruption: Disruption,
    lineId: String?,
    rail: RailLines,
    stations: StationsRepository,
    texts: StatusTexts,
    showTrains: Boolean = true,
    showMap: Boolean = true,
    inGroup: Boolean = false,
    onSelectTrain: ((lineId: String, trainNumber: Int) -> Unit)? = null,
) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val ink = levelInk(disruption.level)
    val tint = levelColor(disruption.level).tinted(if (BetterRailTheme.colors.isDark) 0.2f else 0.09f)
    val line = rail.line(lineId)
    val summary = texts.disruptionSummary(disruption, line)
    val reason = disruption.reason?.let(texts::localizedText)?.takeIf { it.isNotEmpty() }
    val meta = listOfNotNull(
        texts.disruptionUntil(disruption),
        if (inGroup) null else sourceText(disruption),
    ).joinToString(" · ")
    val alternatives = disruption.alternatives.orEmpty()
    val trains = if (showTrains) disruption.trains.take(MAX_TRAINS_SHOWN) else emptyList()

    // The other kinds' trains have no page that adds to their rows. Several trains open from their own rows.
    val opensTrains = onSelectTrain != null && lineId != null && disruption.partlyCancelled
    val selectTrain: ((Int) -> Unit)? = if (opensTrains) { { number -> onSelectTrain(lineId, number) } } else null
    val openTrain: (() -> Unit)? = selectTrain?.let { select -> disruption.trains.singleOrNull()?.let { train -> { select(train.trainNumber) } } }
    val shape = if (inGroup) RectangleShape else StatusCardShape

    Card(
        shape = shape,
        colors = CardDefaults.cardColors(containerColor = if (inGroup) Color.Transparent else tint.compositeOver(statusCardContainer())),
        modifier = Modifier.fillMaxWidth().animateContentSize().clip(shape).tappable(openTrain),
    ) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            val title = texts.disruptionTitle(disruption)
            val level = texts.levelLabel(disruption.level)
            Row(
                Modifier
                    .fillMaxWidth()
                    .clearAndSetSemantics {
                        contentDescription = "$title, $level"
                        heading()
                    },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KindIcon(disruption.kind, ink, Modifier.size(17.dp))
                Text(
                    title,
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold, fontSize = 15.sp).withSkin(skin.labelFont),
                    color = ink,
                    modifier = Modifier.weight(1f),
                )
            }
            val section = disruption.section
            if (summary != null && section != null && disruption.kind != DisruptionKind.SkippedStops) {
                Stretch(
                    from = texts.stationName(section.fromStationId),
                    to = texts.stationName(section.toStationId),
                    arrow = ink,
                    inGroup = inGroup,
                    modifier = Modifier.clearAndSetSemantics { contentDescription = summary },
                )
            } else if (summary != null) {
                Text(
                    summary,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold, fontSize = if (inGroup) 16.sp else 17.sp).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
            }
            val why = listOfNotNull(reason, meta.takeIf { it.isNotEmpty() }).joinToString(" · ")
            if (why.isNotEmpty()) {
                Text(
                    why,
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    // The grey of quiet text is too faint on the notice's colour
                    color = scheme.onSurface.copy(alpha = 0.65f),
                )
            }

            // A partly cancelled train's stretch is in words on its row, and other trains run it
            if (showMap && lineId != null && !disruption.partlyCancelled) DisruptionMap(lineId, disruption, rail, stations, texts)

            if (alternatives.isNotEmpty()) {
                InsetBlock(stringResource(R.string.serviceStatus_alternatives), onNotice = !inGroup) {
                    alternatives.forEach { AlternativeRow(it, texts) }
                }
            }
            if (trains.isNotEmpty()) {
                val heading = if (disruption.trains.size == 1) stringResource(R.string.serviceStatus_affectedTrain)
                else stringResource(R.string.serviceStatus_affectedTrains, disruption.trains.size.toString())
                InsetBlock(heading, onNotice = !inGroup) {
                    trains.forEach { train ->
                        TrainListRow(
                            LineTrainEntry(train, trainKind(train, disruption)),
                            line,
                            rail,
                            stations,
                            texts,
                            onSelect = selectTrain.takeIf { openTrain == null },
                            showsDisclosure = openTrain != null,
                        )
                    }
                    if (disruption.trains.size > trains.size) {
                        Text(
                            "+${disruption.trains.size - trains.size}",
                            style = MaterialTheme.typography.labelMedium.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                        )
                    }
                }
            }
            disruption.link?.let { link ->
                TextButton(
                    onClick = { ExternalActions.openLink(context, link) },
                    modifier = Modifier.padding(top = 4.dp).heightIn(min = 48.dp),
                ) {
                    Text(
                        stringResource(R.string.serviceStatus_moreInfo),
                        style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                        color = colors.link,
                    )
                }
            }
        }
    }
}

/**
 * The two ends of a stretch, with an arrow either way between them: on one line, a little smaller if that is what it
 * takes, else one over the other beside the arrow, never with the arrow left at the end of a line.
 */
@Composable
private fun Stretch(from: String, to: String, arrow: Color, inGroup: Boolean, modifier: Modifier = Modifier) {
    val color = MaterialTheme.colorScheme.onSurface
    val base = MaterialTheme.typography.titleLarge.copy(fontWeight = if (inGroup) FontWeight.SemiBold else FontWeight.Bold)
    val skinFont = BetterRailTheme.skin.headingFont
    fun style(size: Int) = base.copy(fontSize = size.sp, lineHeight = (size * 1.36f).sp).withSkin(skinFont)
    val measurer = rememberTextMeasurer()
    BoxWithConstraints(modifier) {
        val room = constraints.maxWidth - with(LocalDensity.current) { (ArrowWidth + StretchGap * 2).roundToPx() }
        val fitting = remember(from, to, room, base) {
            (if (inGroup) listOf(16) else listOf(19, 17)).firstOrNull { size ->
                listOf(from, to).sumOf { measurer.measure(it, style(size), maxLines = 1).size.width } <= room
            }
        }
        if (fitting != null) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(StretchGap)) {
                Text(from, style = style(fitting), color = color, maxLines = 1)
                BothWays(arrow, Modifier.size(ArrowWidth, 12.dp))
                Text(to, style = style(fitting), color = color, maxLines = 1)
            }
        } else {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                BothWays(arrow, Modifier.size(12.dp, ArrowWidth))
                Column {
                    Text(from, style = style(if (inGroup) 16 else 17), color = color)
                    Text(to, style = style(if (inGroup) 16 else 17), color = color)
                }
            }
        }
    }
}

private val ArrowWidth = 17.dp
private val StretchGap = 10.dp

/** An arrow with a head at each end, along the longer side. */
@Composable
private fun BothWays(color: Color, modifier: Modifier) {
    Canvas(modifier) {
        val upright = size.height > size.width
        val (length, breadth) = if (upright) size.height to size.width else size.width to size.height
        fun at(along: Float, across: Float) = if (upright) Offset(across, along) else Offset(along, across)
        val stroke = breadth * 0.17f
        val head = breadth * 0.36f
        fun line(from: Offset, to: Offset) = drawLine(color, from, to, stroke, StrokeCap.Round)
        val (start, end) = stroke to length - stroke
        line(at(start, breadth / 2), at(end, breadth / 2))
        for (side in listOf(-head, head)) {
            line(at(start, breadth / 2), at(start + head, breadth / 2 + side))
            line(at(end, breadth / 2), at(end - head, breadth / 2 + side))
        }
    }
}

@Composable
private fun sourceText(disruption: Disruption): String? = when (disruption.source) {
    DisruptionSource.Announcement -> stringResource(R.string.serviceStatus_announced)
    DisruptionSource.Timetable -> stringResource(R.string.serviceStatus_fromTimetable)
    DisruptionSource.Realtime, null -> null
}

/**
 * Everything wrong on a line or at a station: a lone disruption as a notice in its colour, several as the rows of one
 * plain card, where a notice each would be a stack of colours shouting over one another.
 */
@Composable
fun DisruptionCards(
    disruptions: List<Disruption>,
    lineId: (Disruption) -> String?,
    rail: RailLines,
    stations: StationsRepository,
    texts: StatusTexts,
    showTrains: Boolean = true,
    showMap: Boolean = true,
    onSelectTrain: ((lineId: String, trainNumber: Int) -> Unit)? = null,
) {
    if (disruptions.size == 1) {
        DisruptionCard(disruptions.single(), lineId(disruptions.single()), rail, stations, texts, showTrains, showMap, onSelectTrain = onSelectTrain)
        return
    }
    val scheme = MaterialTheme.colorScheme
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.fillMaxWidth().clip(StatusCardShape).background(statusCardContainer())) {
            disruptions.forEachIndexed { index, disruption ->
                if (index > 0) RowSeparator()
                DisruptionCard(disruption, lineId(disruption), rail, stations, texts, showTrains, showMap, inGroup = true, onSelectTrain = onSelectTrain)
            }
        }
        // Where they came from, each source once
        val sources = disruptions.mapNotNull { sourceText(it) }.distinct()
        if (sources.isNotEmpty()) {
            Text(
                sources.joinToString(" · "),
                style = MaterialTheme.typography.bodySmall.withSkin(BetterRailTheme.skin.labelFont),
                color = scheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp),
            )
        }
    }
}

@Composable
private fun KindIcon(kind: DisruptionKind, color: Color, modifier: Modifier) {
    when (kind) {
        DisruptionKind.Suspension, DisruptionKind.Curtailment ->
            Icon(painterResource(R.drawable.symbol_block), contentDescription = null, tint = color, modifier = modifier)
        DisruptionKind.Delays -> Canvas(modifier) {
            val hand = Color.White
            drawCircle(color, radius = size.width * 0.44f)
            drawLine(hand, center, Offset(center.x, center.y - size.width * 0.24f), size.width * 0.1f, StrokeCap.Round)
            drawLine(hand, center, Offset(center.x + size.width * 0.18f, center.y), size.width * 0.1f, StrokeCap.Round)
        }
        DisruptionKind.ExtraTrains -> Icon(Icons.Filled.AddCircle, contentDescription = null, tint = color, modifier = modifier)
        DisruptionKind.Cancellations, DisruptionKind.SkippedStops ->
            Icon(Icons.Filled.Warning, contentDescription = null, tint = color, modifier = modifier)
    }
}

@Composable
private fun InsetBlock(title: String, onNotice: Boolean, content: @Composable () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Column(
        Modifier
            .fillMaxWidth()
            .padding(top = 6.dp)
            .clip(StatusInsetShape)
            // A notice is in its level's colour, where the page's grey would be mud
            .background(if (onNotice) statusCardContainer() else statusInsetContainer())
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            title,
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.subheadingFont),
            color = scheme.onSurfaceVariant,
        )
        content()
    }
}

/** One way around the disruption: an icon for its kind, the kind in bold with a green "free" tag, and what Israel Railways said. */
@Composable
private fun AlternativeRow(alternative: TravelAlternative, texts: StatusTexts) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark
    val goodColor = levelColor(ServiceStatusLevel.GoodService)
    Row(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.Top,
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
    ) {
        Box(
            Modifier.size(36.dp).clip(CircleShape).background(scheme.primary.tinted(if (dark) 0.20f else 0.12f)),
            contentAlignment = Alignment.Center,
        ) {
            ModeIcon(alternative.mode)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    texts.modeLabel(alternative.mode),
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold).withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
                if (alternative.free) {
                    Text(
                        stringResource(R.string.serviceStatus_free),
                        style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                        color = levelInk(ServiceStatusLevel.GoodService),
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(goodColor.tinted(if (dark) 0.18f else 0.13f))
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    )
                }
            }
            val desc = texts.localizedText(alternative.description)
            if (desc.isNotEmpty()) {
                Text(
                    desc,
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                )
            }
        }
    }
}

// Material's bus and train glyphs, 24 × 24
private const val TRAIN_D = "M12 2c-4 0-8 .5-8 4v9.5C4 17.43 5.57 19 7.5 19L6 20.5v.5h2.23l2-2H14l2 2h2v-.5L16.5 19c1.93 0 3.5-1.57 3.5-3.5V6c0-3.5-3.58-4-8-4zM7.5 17c-.83 0-1.5-.67-1.5-1.5S6.67 14 7.5 14s1.5.67 1.5 1.5S8.33 17 7.5 17zm3.5-7H6V6h5v4zm5.5 7c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm1.5-7h-5V6h5v4z"
private const val BUS_D = "M4 16c0 .88.39 1.67 1 2.22V20c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1h8v1c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1.78c.61-.55 1-1.34 1-2.22V6c0-3.5-3.58-4-8-4s-8 .5-8 4v10zm3.5 1c-.83 0-1.5-.67-1.5-1.5S6.67 14 7.5 14s1.5.67 1.5 1.5S8.33 17 7.5 17zm9 0c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm1.5-6H6V6h12v5z"

/** A bus for the road alternatives, a train for the rail ones, in the active theme's primary colour. */
@Composable
private fun ModeIcon(mode: TransportMode) {
    val rail = mode == TransportMode.Train || mode == TransportMode.LightRail
    val path = remember(rail) { PathParser().parsePathString(if (rail) TRAIN_D else BUS_D).toPath() }
    val fill = MaterialTheme.colorScheme.primary
    Canvas(Modifier.size(18.dp)) {
        scale(size.width / 24f, size.height / 24f, pivot = Offset.Zero) { drawPath(path, fill) }
    }
}

/** The status couldn't be loaded: what happened, and a way to try again (RN status-error.tsx). */
@Composable
fun StatusError(onRetry: () -> Unit, modifier: Modifier = Modifier) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Card(
        shape = StatusHeroShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = modifier.fillMaxWidth(),
    ) {
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            // As on iOS: an info circle in the error colour
            Icon(Icons.Filled.Info, contentDescription = null, tint = colors.destroy, modifier = Modifier.size(56.dp))
            Text(
                stringResource(R.string.serviceStatus_error),
                style = MaterialTheme.typography.titleLarge.withSkin(skin.headingFont),
                color = scheme.onSurface,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(top = 6.dp).semantics { heading() },
            )
            Text(
                stringResource(R.string.serviceStatus_errorDescription),
                style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                color = scheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
            FilledTonalButton(
                onClick = onRetry,
                modifier = Modifier.padding(top = 8.dp).heightIn(min = 48.dp),
                colors = ButtonDefaults.filledTonalButtonColors(
                    containerColor = scheme.primary.tinted(if (colors.isDark) 0.22f else 0.12f),
                    contentColor = colors.link,
                ),
            ) {
                Text(
                    stringResource(R.string.common_tryAgain),
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                )
            }
        }
    }
}

/** A row that can be tapped, for the status screens' grouped cards. */
internal fun Modifier.tappable(onClick: (() -> Unit)?): Modifier = if (onClick == null) this else clickable(role = Role.Button, onClick = onClick)
