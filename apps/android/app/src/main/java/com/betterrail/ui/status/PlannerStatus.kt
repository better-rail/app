package com.betterrail.ui.status

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.status.trafficLight
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme

/**
 * The planner's way into the status screens (RN planner-screen-header.tsx): the icon as a traffic light, green while
 * all is well, orange for minor delays, red for worse; the header's own tint while the status isn't known.
 */
@Composable
fun ServiceStatusButton(onOpen: () -> Unit, viewModel: ServiceStatusBannerViewModel = hiltViewModel()) {
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val colors = BetterRailTheme.colors
    val networkLevel = snapshot?.network?.level
    val light = trafficLight(networkLevel)
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val label = listOfNotNull(stringResource(R.string.serviceStatus_title), networkLevel?.let(texts::levelLabel)).joinToString(", ")
    IconButton(
        onClick = {
            onOpen()
            Analytics.track("service_status_icon_pressed")
        },
        modifier = Modifier.size(40.dp),
    ) {
        TintedIcon(R.drawable.symbol_route, light?.let { levelColor(it) } ?: colors.accentText.copy(alpha = 0.7f), 24.dp, contentDescription = label)
    }
}

/**
 * A word on the home screen when something is wrong on a line the rider travels (RN service-disruption-banner.tsx):
 * the worst of it, with the line's colour down its edge. Tap it for the line's status. Nothing when all is well.
 */
@Composable
fun ServiceDisruptionBanner(onOpenLine: (String) -> Unit, modifier: Modifier = Modifier, viewModel: ServiceStatusBannerViewModel = hiltViewModel()) {
    val found by viewModel.disruptions.collectAsStateWithLifecycle()
    val first = found.firstOrNull() ?: return
    val texts = rememberStatusTexts(viewModel.stations, viewModel.rail)
    val haptics = rememberHaptics()
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val status = first.status
    val disruption = first.disruption
    val lineColor = parseHex(viewModel.rail.line(status.lineId)?.color ?: status.line.color)
    val title = "${texts.disruptionTitle(disruption)} · ${texts.lineName(status)}"
    val summary = texts.disruptionSummary(disruption) ?: texts.levelLabel(disruption.level)
    val more = found.size - 1
    val spoken = "$title. $summary"

    Row(
        modifier.fillMaxWidth().height(IntrinsicSize.Min).clip(RoundedCornerShape(14.dp)).background(colors.secondaryBackground)
            .clickable(role = Role.Button) {
                haptics.perform(HapticFeedbackType.ContextClick)
                Analytics.track("service_status_banner_pressed", mapOf("lineId" to status.lineId, "disruptionId" to disruption.id))
                onOpenLine(status.lineId)
            }
            .semantics(mergeDescendants = true) { contentDescription = spoken },
    ) {
        Box(Modifier.width(5.dp).fillMaxHeight().background(lineColor))
        Column(Modifier.weight(1f).padding(horizontal = 12.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(levelColor(disruption.level)))
                Text(title, style = skin.label(15f, FontWeight.SemiBold), color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(summary, style = skin.label(14f), color = colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (more > 0) Text(stringResource(R.string.serviceStatus_moreDisruptions, more.toString()), style = skin.label(13f), color = colors.label)
        }
    }
}
