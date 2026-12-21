package com.betterrail.ui.status

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Refresh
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
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.AffectedTrain
import com.betterrail.data.status.AffectedTrainStatus
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionSource
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.TransportMode
import com.betterrail.data.status.TravelAlternative
import com.betterrail.ui.ExternalActions
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.theme.BetterRailTheme

private const val MAX_TRAINS_SHOWN = 12

internal val CardShape = StatusCardShape

/**
 * One thing wrong on a line, laid out to be scanned (RN disruption-card.tsx): what and where, why and until when on one
 * quiet line, a picture of where on the map, then the ways around it and the trains it concerns as two inset blocks.
 * With [lineId], the picture of where on the map, when the disruption names a stretch.
 */
@Composable
fun DisruptionCard(disruption: Disruption, lineId: String?, rail: RailLines, stations: StationsRepository, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val severityColor = levelColor(disruption.level)
    val summary = texts.disruptionSummary(disruption)
    val reason = disruption.reason?.let(texts::localizedText)?.takeIf { it.isNotEmpty() }
    val meta = listOfNotNull(
        texts.disruptionUntil(disruption),
        when (disruption.source) {
            DisruptionSource.Announcement -> stringResource(R.string.serviceStatus_announced)
            DisruptionSource.Timetable -> stringResource(R.string.serviceStatus_fromTimetable)
            DisruptionSource.Realtime, null -> null
        },
    ).joinToString(" · ")
    val alternatives = disruption.alternatives.orEmpty()
    val trains = disruption.trains.take(MAX_TRAINS_SHOWN)

    Card(
        shape = StatusCardShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        border = BorderStroke(1.dp, statusAccentBorder(severityColor)),
        modifier = Modifier.fillMaxWidth().animateContentSize(),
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
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(Modifier.size(10.dp).clip(CircleShape).background(severityColor))
                Text(
                    title,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold).withSkin(skin.headingFont),
                    color = scheme.onSurface,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    level,
                    style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                    color = levelInk(disruption.level),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(severityColor.tinted(if (colors.isDark) 0.18f else 0.12f))
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
            summary?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodyLarge.withSkin(skin.labelFont),
                    color = scheme.onSurface,
                )
            }
            reason?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                )
            }
            if (meta.isNotEmpty()) {
                Text(
                    meta,
                    style = MaterialTheme.typography.labelMedium.withSkin(skin.labelFont),
                    color = scheme.onSurfaceVariant,
                )
            }

            if (lineId != null) DisruptionMap(lineId, disruption, rail, stations, texts)

            if (alternatives.isNotEmpty()) {
                InsetBlock(stringResource(R.string.serviceStatus_alternatives)) {
                    alternatives.forEach { AlternativeRow(it, texts) }
                }
            }
            if (trains.isNotEmpty()) {
                val heading = if (disruption.trains.size == 1) stringResource(R.string.serviceStatus_affectedTrain)
                else stringResource(R.string.serviceStatus_affectedTrains, disruption.trains.size.toString())
                InsetBlock(heading) {
                    trains.forEach { TrainRow(it, texts) }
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
                    Spacer(Modifier.width(6.dp))
                    TintedIcon(R.drawable.symbol_open_in_new, colors.link, 16.dp)
                }
            }
        }
    }
}

@Composable
private fun InsetBlock(title: String, content: @Composable () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Column(
        Modifier
            .fillMaxWidth()
            .padding(top = 6.dp)
            .clip(StatusInsetShape)
            .background(statusInsetContainer())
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

/** A train by its number on a tag, where it is heading, and under that what has become of it. */
@Composable
private fun TrainRow(train: AffectedTrain, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    Row(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
    ) {
        Box(
            Modifier
                .widthIn(min = 54.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(statusPillContainer())
                .padding(horizontal = 8.dp, vertical = 5.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                train.trainNumber.toString(),
                style = MaterialTheme.typography.labelMedium.copy(
                    fontWeight = FontWeight.Bold,
                    fontFeatureSettings = "tnum",
                ).withSkin(skin.labelFont),
                color = scheme.onSurface,
                textAlign = TextAlign.Center,
                maxLines = 1,
            )
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                texts.stationName(train.destinationStationId),
                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                color = scheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val cancelled = train.status == AffectedTrainStatus.Cancelled
            Text(
                texts.trainConsequence(train),
                style = MaterialTheme.typography.bodySmall.copy(
                    fontWeight = if (cancelled) FontWeight.Medium else FontWeight.Normal,
                ).withSkin(skin.labelFont),
                color = if (cancelled) colors.destroy else scheme.onSurfaceVariant,
            )
        }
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
            Box(
                Modifier.size(56.dp).clip(CircleShape).background(colors.destroy.tinted(if (colors.isDark) 0.20f else 0.12f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.Warning, contentDescription = null, tint = colors.destroy, modifier = Modifier.size(28.dp))
            }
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
                Icon(Icons.Filled.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(
                    stringResource(R.string.common_tryAgain),
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.buttonFont),
                )
            }
        }
    }
}

/** A row that can be tapped, for the status screens' grouped cards. */
internal fun Modifier.tappable(onClick: (() -> Unit)?): Modifier = if (onClick == null) this else clickable(onClick = onClick)
