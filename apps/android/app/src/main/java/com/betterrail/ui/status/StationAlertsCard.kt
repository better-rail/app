package com.betterrail.ui.status

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.status.DayType
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.alertFor
import com.betterrail.data.status.alertLinesFor
import com.betterrail.data.telemetry.Analytics
import com.betterrail.notifications.Channels
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme

/**
 * Following a station (RN use-station-alert.ts): whether it is followed, and turning that on (asking for the
 * notification permission first) or off. Shared by the bell on the station's card, the card's alerts section,
 * and `StationAlertSheet`.
 */
class StationAlertActions(
    val alert: StationAlert?,
    val permission: PushPermissionState,
    val turnOn: (onDone: (Boolean) -> Unit) -> Unit,
    val turnOff: () -> Unit,
    val setLines: (List<String>?) -> Unit,
    val setDays: (List<DayType>?) -> Unit,
)

@Composable
fun rememberStationAlert(stationId: String, source: String, alerts: List<StationAlert>, viewModel: NotificationsViewModel): StationAlertActions {
    val haptics = rememberHaptics()
    val permission = rememberPushPermission(Channels.STATION_ALERTS, onGranted = viewModel::syncAll)
    val limit = rememberStationLimit()
    val alert = alerts.alertFor(stationId)
    return StationAlertActions(
        alert = alert,
        permission = permission,
        turnOn = turnOn@{ onDone ->
            if (!limit.allows(alerts, stationId)) {
                onDone(false)
                return@turnOn
            }
            permission.ensure("station_alerts", R.string.stationAlerts_cardTitle, R.string.stationAlerts_permissionDenied) { allowed ->
                if (allowed) {
                    haptics.perform(HapticFeedbackType.ToggleOn)
                    Analytics.track("station_alert_enabled", mapOf("stationId" to stationId, "source" to source))
                    viewModel.followStation(stationId)
                }
                onDone(allowed)
            }
        },
        turnOff = {
            haptics.perform(HapticFeedbackType.ToggleOff)
            Analytics.track("station_alert_disabled", mapOf("stationId" to stationId, "source" to source))
            viewModel.unfollowStation(stationId)
        },
        setLines = { lineIds ->
            haptics.perform(HapticFeedbackType.SegmentTick)
            Analytics.track("station_alert_lines_changed", mapOf("stationId" to stationId, "lines" to (lineIds?.joinToString(",") ?: "all")))
            viewModel.setAlertLines(stationId, lineIds)
        },
        setDays = { dayTypes ->
            haptics.perform(HapticFeedbackType.SegmentTick)
            Analytics.track("station_alert_days_changed", mapOf("stationId" to stationId, "days" to (dayTypes?.joinToString(",") { it.key } ?: "always")))
            viewModel.setAlertDays(stationId, dayTypes)
        },
    )
}

/**
 * Compact station alerts card on a station's page (iOS `StationAlertsCard`): a one-tap switch showing the active
 * line/day summary, a warning strip if notifications are off, and a single row to customize lines & days in
 * `StationAlertSheet`.
 */
@Composable
fun StationAlertsCard(
    stationId: String,
    actions: StationAlertActions,
    rail: RailLines,
    texts: StatusTexts,
    onCustomize: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val alert = actions.alert
    val hasMultipleLines = remember(stationId) { rail.alertLinesFor(stationId).size > 1 }
    // Keeps the switch on while the OS permission dialog is up
    var turningOn by remember { mutableStateOf(false) }
    val on = alert != null || turningOn
    val denied = alert != null && actions.permission.granted == false

    Card(
        shape = StatusCardShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = Modifier.fillMaxWidth().animateContentSize(),
    ) {
        Column(Modifier.fillMaxWidth()) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = 64.dp)
                    .toggleable(on, role = Role.Switch) { checked ->
                        if (!checked) actions.turnOff()
                        else {
                            turningOn = true
                            actions.turnOn { turningOn = false }
                        }
                    }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                val badgeTint = when {
                    denied -> colors.destroy
                    on -> scheme.primary
                    else -> scheme.onSurfaceVariant
                }
                Box(
                    Modifier
                        .size(36.dp)
                        .clip(CircleShape)
                        .background(badgeTint.tinted(if (colors.isDark) 0.22f else 0.12f)),
                    contentAlignment = Alignment.Center,
                ) {
                    if (denied) {
                        TintedIcon(R.drawable.symbol_notifications_off, badgeTint, 18.dp)
                    } else {
                        Icon(
                            if (on) Icons.Filled.Notifications else Icons.Outlined.Notifications,
                            contentDescription = null,
                            tint = badgeTint,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }

                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        stringResource(if (alert != null) R.string.stationAlerts_alertsOn else R.string.stationAlerts_toggle),
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                        color = scheme.onSurface,
                    )
                    if (alert != null) {
                        StationAlertSummaryRow(rememberAlertSummary(alert, rail, texts))
                    } else {
                        Text(
                            stringResource(R.string.stationAlerts_cardDescription),
                            style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                        )
                    }
                }

                Switch(
                    checked = on,
                    onCheckedChange = null,
                    colors = SwitchDefaults.colors(
                        checkedTrackColor = colors.success,
                        checkedThumbColor = Color.White,
                        checkedBorderColor = Color.Transparent,
                    ),
                )
            }

            AnimatedVisibility(
                visible = denied,
                enter = expandVertically() + fadeIn(),
                exit = shrinkVertically() + fadeOut(),
            ) {
                Surface(
                    onClick = { openNotificationSettings(context, Channels.STATION_ALERTS) },
                    shape = StatusInsetShape,
                    color = colors.destroy.tinted(if (colors.isDark) 0.16f else 0.09f),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp)
                        .padding(bottom = 12.dp)
                        .semantics(mergeDescendants = true) { role = Role.Button },
                ) {
                    Row(Modifier.fillMaxWidth().padding(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        TintedIcon(R.drawable.symbol_notifications_off, colors.destroy, 18.dp, Modifier.padding(top = 1.dp))
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                stringResource(R.string.stationAlerts_permissionDenied),
                                style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                                color = colors.destroy,
                            )
                            Text(
                                stringResource(R.string.stationAlerts_openSettings),
                                style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                                color = colors.link,
                            )
                        }
                    }
                }
            }

            AnimatedVisibility(
                visible = alert != null,
                enter = expandVertically() + fadeIn(),
                exit = shrinkVertically() + fadeOut(),
            ) {
                Column(Modifier.fillMaxWidth()) {
                    HorizontalDivider(
                        modifier = Modifier.padding(start = 16.dp),
                        thickness = Dp.Hairline,
                        color = colors.separator,
                    )
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .clickable(role = Role.Button, onClick = onCustomize)
                            .padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            stringResource(
                                if (hasMultipleLines) R.string.stationAlerts_customize else R.string.stationAlerts_customizeDays,
                            ),
                            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                            color = colors.link,
                            modifier = Modifier.weight(1f),
                        )
                        Icon(
                            Icons.AutoMirrored.Filled.KeyboardArrowRight,
                            contentDescription = null,
                            tint = scheme.onSurfaceVariant.copy(alpha = 0.7f),
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
            }
        }
    }
}
