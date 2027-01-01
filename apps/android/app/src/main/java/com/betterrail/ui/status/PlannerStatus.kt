package com.betterrail.ui.status

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.UserDisruption
import com.betterrail.data.status.stopsService
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.ResolvedFont

/**
 * The way into the service status, over the planner's title: how the network is running, in a word (iOS
 * PlannerStatusChip). The page's name while that isn't known. It shortens its text beside a live ride and a voucher.
 */
@Composable
fun ServiceStatusChip(onOpen: () -> Unit, modifier: Modifier = Modifier, viewModel: ServiceStatusBannerViewModel = hiltViewModel()) {
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val network = snapshot?.let { networkSubtitle(it, texts) }
    val title = stringResource(R.string.serviceStatus_title)
    val label = listOfNotNull(title, network?.text).joinToString(", ")
    val fontScale = minOf(LocalDensity.current.fontScale, 1.3f)
    val pill = RoundedCornerShape(30.dp)
    // A plain pill rather than a Surface, which would stretch it to the 48dp touch size
    Row(
        modifier
            .clip(pill)
            .background(colors.inputBackground)
            .clickable(role = Role.Button) {
                haptics.perform(HapticFeedbackType.ContextClick)
                onOpen()
                Analytics.track("service_status_icon_pressed")
            }
            .clearAndSetSemantics { contentDescription = label }
            .padding(horizontal = 12.dp, vertical = (6 * fontScale).dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        when (val level = network?.level) {
            null, ServiceStatusLevel.Unknown -> TintedIcon(R.drawable.symbol_route, colors.text, 18.dp)
            ServiceStatusLevel.GoodService -> TintedIcon(Icons.Filled.CheckCircle, levelColor(level), 18.dp)
            ServiceStatusLevel.NoService -> TintedIcon(R.drawable.symbol_block, levelColor(level), 18.dp)
            else -> TintedIcon(Icons.Filled.Warning, levelColor(level), 18.dp)
        }
        Text(
            network?.text ?: title,
            style = BetterRailTheme.skin.label(15f, FontWeight.Medium).copy(
                lineHeight = 20.sp,
                platformStyle = PlatformTextStyle(includeFontPadding = false),
            ),
            color = colors.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Deeper crimson for dark mode, so the red card reads as rich red with white text rather than salmon */
private val DarkRedAlert = Color(0xFFB41E22)

/**
 * A disruption on the lines between the route list's two stations, on the part of them the rider travels (iOS
 * RouteListDisruptionCard): a short tinted card at the foot of the list with a status glyph, the first disruption's
 * headline and line, and a tap through to the line's page. Nothing when there is none.
 */
@Composable
fun RouteListDisruptionCard(
    originId: String,
    destinationId: String,
    onOpenLine: (String) -> Unit,
    modifier: Modifier = Modifier,
    viewModel: ServiceStatusBannerViewModel = hiltViewModel(),
) {
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val disruptions = remember(rail, snapshot, originId, destinationId) { viewModel.disruptions(rail, snapshot, originId, destinationId) }
    val first = disruptions.firstOrNull() ?: return
    val texts = rememberStatusTexts(viewModel.stations, rail)
    val haptics = rememberHaptics()
    val dark = BetterRailTheme.colors.isDark
    val skin = BetterRailTheme.skin
    RouteListDisruptionCardContent(
        found = first,
        headline = texts.disruptionTitle(first.disruption),
        lineName = texts.lineName(first.status),
        levelLabel = texts.levelLabel(first.disruption.level),
        dark = dark,
        labelFont = skin.labelFont,
        modifier = modifier,
        onClick = {
            haptics.perform(HapticFeedbackType.ContextClick)
            Analytics.track("service_status_banner_pressed", mapOf("lineId" to first.status.lineId, "disruptionId" to first.disruption.id))
            onOpenLine(first.status.lineId)
        },
    )
}

@Composable
private fun RouteListDisruptionCardContent(
    found: UserDisruption,
    headline: String,
    lineName: String,
    levelLabel: String,
    dark: Boolean,
    labelFont: ResolvedFont?,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    val disruption = found.disruption
    // No trains on the rider's stretch reads as an alert: red, whatever the line's level
    val redAlert = disruption.kind.stopsService || disruption.level == ServiceStatusLevel.SevereDelays
    val tint = when {
        redAlert && dark -> DarkRedAlert
        redAlert -> statusLevelColor(ServiceStatusLevel.SevereDelays, dark = false)
        else -> statusLevelColor(disruption.level, dark = false)
    }
    val ink = inkOn(tint)
    val lineDetails = stringResource(R.string.serviceStatus_lineDetails)
    // Slides up from under the list's foot once
    val shown = remember { MutableTransitionState(false).apply { targetState = true } }
    AnimatedVisibility(shown, enter = slideInVertically(tween(350)) { it * 2 }, modifier = modifier) {
        Surface(
            onClick = onClick,
            shape = RoundedCornerShape(16.dp),
            color = tint,
            contentColor = ink,
            shadowElevation = 3.dp,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .semantics(mergeDescendants = true) {
                    role = Role.Button
                    contentDescription = "$headline · $lineName, $levelLabel"
                    onClick(label = lineDetails) { onClick(); true }
                },
        ) {
            Row(
                Modifier.heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (disruption.kind.stopsService) {
                    TintedIcon(R.drawable.symbol_block, ink, 26.dp)
                } else {
                    TintedIcon(Icons.Outlined.Warning, ink, 26.dp)
                }
                // What's wrong leads; the line it's on sits under it, smaller
                Column(Modifier.weight(1f)) {
                    Text(
                        headline,
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold).withSkin(labelFont),
                        color = ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        lineName,
                        style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Medium).withSkin(labelFont),
                        color = ink.copy(alpha = 0.88f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/** White or near-black, whichever has the higher WCAG contrast on the card's colour */
private fun inkOn(color: Color): Color {
    val luminance = color.luminance()
    val onWhite = 1.05f / (luminance + 0.05f)
    val onDark = (luminance + 0.05f) / 0.062f
    return if (onWhite >= onDark) Color.White else Color(0xFF1C1C1F)
}
