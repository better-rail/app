package com.betterrail.ui.status

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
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

    val iconTint by animateColorAsState(
        targetValue = light?.let { levelInk(it) } ?: colors.accentText.copy(alpha = 0.75f),
        animationSpec = tween(250),
        label = "statusButtonTint",
    )
    val badgeBg by animateColorAsState(
        targetValue = light?.let { levelColor(it).tinted(if (colors.isDark) 0.20f else 0.14f) } ?: Color.Transparent,
        animationSpec = tween(250),
        label = "statusButtonBg",
    )

    IconButton(
        onClick = {
            onOpen()
            Analytics.track("service_status_icon_pressed")
        },
        modifier = Modifier.size(48.dp),
    ) {
        Box(
            Modifier.size(36.dp).clip(CircleShape).background(badgeBg),
            contentAlignment = Alignment.Center,
        ) {
            TintedIcon(R.drawable.symbol_route, iconTint, 22.dp, contentDescription = label)
        }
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
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val dark = BetterRailTheme.colors.isDark

    AnimatedContent(
        targetState = first to (found.size - 1),
        transitionSpec = { fadeIn(tween(200)) togetherWith fadeOut(tween(160)) },
        modifier = modifier.fillMaxWidth().animateContentSize(),
        label = "disruptionBanner",
    ) { (item, more) ->
        val status = item.status
        val disruption = item.disruption
        val lineColor = parseHex(viewModel.rail.line(status.lineId)?.color ?: status.line.color)
        val severityColor = levelColor(disruption.level)
        val title = "${texts.disruptionTitle(disruption)} · ${texts.lineName(status)}"
        val summary = texts.disruptionSummary(disruption) ?: texts.levelLabel(disruption.level)
        val spoken = "$title. $summary"

        Surface(
            onClick = {
                haptics.perform(HapticFeedbackType.ContextClick)
                Analytics.track("service_status_banner_pressed", mapOf("lineId" to status.lineId, "disruptionId" to disruption.id))
                onOpenLine(status.lineId)
            },
            shape = RoundedCornerShape(16.dp),
            color = statusCardContainer(),
            border = BorderStroke(1.dp, statusAccentBorder(severityColor)),
            shadowElevation = if (dark) 0.dp else 1.dp,
            modifier = Modifier
                .fillMaxWidth()
                .semantics(mergeDescendants = true) {
                    role = Role.Button
                    contentDescription = spoken
                },
        ) {
            Row(
                Modifier.fillMaxWidth().height(IntrinsicSize.Min).heightIn(min = 58.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.width(5.dp).fillMaxHeight().background(lineColor))
                Column(
                    Modifier.weight(1f).padding(start = 14.dp, end = 8.dp, top = 12.dp, bottom = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(severityColor))
                        Text(
                            title,
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                            color = scheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Text(
                        summary,
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (more > 0) {
                        Text(
                            stringResource(R.string.serviceStatus_moreDisruptions, more.toString()),
                            style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                            color = levelInk(disruption.level),
                        )
                    }
                }
                Icon(
                    Icons.AutoMirrored.Filled.KeyboardArrowRight,
                    contentDescription = null,
                    tint = scheme.onSurfaceVariant.copy(alpha = 0.7f),
                    modifier = Modifier.padding(end = 12.dp).size(20.dp),
                )
            }
        }
    }
}
