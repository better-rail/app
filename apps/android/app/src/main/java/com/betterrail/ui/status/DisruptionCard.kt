package com.betterrail.ui.status

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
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
import com.betterrail.ui.theme.BetterRailTheme

private const val MAX_TRAINS_SHOWN = 12

internal val CardShape = RoundedCornerShape(14.dp)

/**
 * One thing wrong on a line, laid out to be scanned (RN disruption-card.tsx): what and where, why and until when on one
 * quiet line, a picture of where on the map, then the ways around it and the trains it concerns as two inset blocks.
 * With [lineId], the picture of where on the map, when the disruption names a stretch.
 */
@Composable
fun DisruptionCard(disruption: Disruption, lineId: String?, rail: RailLines, stations: StationsRepository, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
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

    Column(Modifier.fillMaxWidth().clip(CardShape).background(colors.secondaryBackground).padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        val title = texts.disruptionTitle(disruption)
        val level = texts.levelLabel(disruption.level)
        Row(
            Modifier.clearAndSetSemantics { contentDescription = "$title, $level"; heading() },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(Modifier.size(10.dp).clip(CircleShape).background(levelColor(disruption.level)))
            Text(title, style = skin.label(17f, FontWeight.Bold), color = colors.text)
        }
        summary?.let { Text(it, style = skin.label(15f), color = colors.text) }
        reason?.let { Text(it, style = skin.label(14f), color = colors.text) }
        if (meta.isNotEmpty()) Text(meta, style = skin.label(13f), color = colors.label)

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
                if (disruption.trains.size > trains.size) Text("+${disruption.trains.size - trains.size}", style = skin.label(13f), color = colors.label)
            }
        }
        disruption.link?.let { link ->
            TextButton(onClick = { ExternalActions.openLink(context, link) }, modifier = Modifier.padding(top = 4.dp)) {
                Text(stringResource(R.string.serviceStatus_moreInfo), style = skin.label(14f, FontWeight.SemiBold), color = colors.link)
            }
        }
    }
}

@Composable
private fun InsetBlock(title: String, content: @Composable () -> Unit) {
    val colors = BetterRailTheme.colors
    Column(
        Modifier.fillMaxWidth().padding(top = 8.dp).clip(RoundedCornerShape(10.dp)).background(colors.tertiaryBackground).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(title, style = BetterRailTheme.skin.label(13f, FontWeight.SemiBold), color = colors.label)
        content()
    }
}

/** One way around the disruption: an icon for its kind, the kind in bold with a green "free" tag, and what Israel Railways said. */
@Composable
private fun AlternativeRow(alternative: TravelAlternative, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(32.dp).clip(CircleShape).background(colors.secondaryBackground), contentAlignment = Alignment.Center) {
            ModeIcon(alternative.mode)
        }
        Column(Modifier.weight(1f)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(texts.modeLabel(alternative.mode), style = skin.label(14f, FontWeight.Bold), color = colors.text)
                if (alternative.free) Text(stringResource(R.string.serviceStatus_free), style = skin.label(13f, FontWeight.SemiBold), color = levelInk(ServiceStatusLevel.GoodService))
            }
            Text(texts.localizedText(alternative.description), style = skin.label(14f), color = colors.text)
        }
    }
}

// Material's bus and train glyphs, 24 × 24
private const val TRAIN_D = "M12 2c-4 0-8 .5-8 4v9.5C4 17.43 5.57 19 7.5 19L6 20.5v.5h2.23l2-2H14l2 2h2v-.5L16.5 19c1.93 0 3.5-1.57 3.5-3.5V6c0-3.5-3.58-4-8-4zM7.5 17c-.83 0-1.5-.67-1.5-1.5S6.67 14 7.5 14s1.5.67 1.5 1.5S8.33 17 7.5 17zm3.5-7H6V6h5v4zm5.5 7c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm1.5-7h-5V6h5v4z"
private const val BUS_D = "M4 16c0 .88.39 1.67 1 2.22V20c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1h8v1c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1.78c.61-.55 1-1.34 1-2.22V6c0-3.5-3.58-4-8-4s-8 .5-8 4v10zm3.5 1c-.83 0-1.5-.67-1.5-1.5S6.67 14 7.5 14s1.5.67 1.5 1.5S8.33 17 7.5 17zm9 0c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm1.5-6H6V6h12v5z"

/** A bus for the road alternatives, a train for the rail ones, in the app's blue. */
@Composable
private fun ModeIcon(mode: TransportMode) {
    val rail = mode == TransportMode.Train || mode == TransportMode.LightRail
    val path = remember(rail) { PathParser().parsePathString(if (rail) TRAIN_D else BUS_D).toPath() }
    val fill = if (BetterRailTheme.colors.isDark) Color(0xFF0A84FF) else Color(0xFF007AFF)
    Canvas(Modifier.size(18.dp)) {
        scale(size.width / 24f, size.height / 24f, pivot = androidx.compose.ui.geometry.Offset.Zero) { drawPath(path, fill) }
    }
}

/** A train by its number on a tag, where it is heading, and under that what has become of it. */
@Composable
private fun TrainRow(train: AffectedTrain, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(52.dp).clip(RoundedCornerShape(6.dp)).background(colors.secondaryBackground).padding(vertical = 4.dp), contentAlignment = Alignment.Center) {
            Text(train.trainNumber.toString(), style = skin.label(13f, FontWeight.Bold), color = colors.text, textAlign = TextAlign.Center)
        }
        Column(Modifier.weight(1f)) {
            Text(texts.stationName(train.destinationStationId), style = skin.label(14f, FontWeight.SemiBold), color = colors.text)
            val cancelled = train.status == AffectedTrainStatus.Cancelled
            Text(
                texts.trainConsequence(train),
                style = skin.label(13f),
                color = if (cancelled) colors.destroy else colors.label,
            )
        }
    }
}

/** The status couldn't be loaded: what happened, and a way to try again (RN status-error.tsx). */
@Composable
fun StatusError(onRetry: () -> Unit, modifier: Modifier = Modifier) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    Column(modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text("⚠️", style = skin.label(40f))
        Text(
            stringResource(R.string.serviceStatus_error),
            style = skin.heading(20f),
            color = colors.text,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 12.dp, bottom = 4.dp).semantics { heading() },
        )
        Text(stringResource(R.string.serviceStatus_errorDescription), style = skin.label(15f), color = colors.label, textAlign = TextAlign.Center)
        TextButton(onClick = onRetry, modifier = Modifier.padding(top = 8.dp)) {
            Text(stringResource(R.string.common_tryAgain), style = skin.button(16f), color = colors.link)
        }
    }
}

/** A row that can be tapped, for the status screens' grouped cards. */
internal fun Modifier.tappable(onClick: (() -> Unit)?): Modifier = if (onClick == null) this else clickable(onClick = onClick)
