package com.betterrail.ui.status

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.status.DayType
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.alertFor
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
 * Compact Material 3 `ListItem` card on a station's page (iOS `StationAlertsCard`): single row with leading
 * line-color/bell indicator, switch to toggle, and tapping the row when active opens `StationAlertSheet`.
 */
@Composable
fun StationAlertsCard(
    stationId: String,
    actions: StationAlertActions,
    rail: RailLines,
    texts: StatusTexts,
    onCustomize: () -> Unit,
) {
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val alert = actions.alert
    var turningOn by remember { mutableStateOf(false) }
    val on = alert != null || turningOn
    val denied = alert != null && actions.permission.granted == false
    val summary = alert?.let { rememberAlertSummary(it, rail, texts) }

    val toggleSwitch: (Boolean) -> Unit = { checked ->
        if (!checked) {
            actions.turnOff()
        } else {
            turningOn = true
            actions.turnOn { turningOn = false }
        }
    }

    Card(
        shape = StatusCardShape,
        colors = CardDefaults.cardColors(containerColor = statusCardContainer()),
        modifier = Modifier.fillMaxWidth().animateContentSize(),
    ) {
        Column(Modifier.fillMaxWidth()) {
            ListItem(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button) {
                        if (alert != null) onCustomize() else toggleSwitch(true)
                    },
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                leadingContent = {
                    StationAlertLeadingIndicator(
                        selectedLines = summary?.selectedLines.orEmpty(),
                        active = on,
                        paused = denied,
                    )
                },
                headlineContent = {
                    Text(
                        stringResource(if (alert != null) R.string.stationAlerts_alertsOn else R.string.stationAlerts_toggle),
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                },
                supportingContent = summary?.let { s ->
                    {
                        Text(
                            s.label,
                            style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                },
                trailingContent = {
                    Switch(
                        checked = on,
                        onCheckedChange = toggleSwitch,
                    )
                },
            )

            AnimatedVisibility(
                visible = denied,
                enter = expandVertically() + fadeIn(),
                exit = shrinkVertically() + fadeOut(),
            ) {
                Column(Modifier.fillMaxWidth()) {
                    HorizontalDivider(color = scheme.outlineVariant.copy(alpha = 0.5f))
                    ListItem(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(role = Role.Button) { openNotificationSettings(context, Channels.STATION_ALERTS) },
                        colors = ListItemDefaults.colors(
                            containerColor = scheme.errorContainer.copy(alpha = 0.65f),
                            headlineColor = scheme.onErrorContainer,
                            leadingIconColor = scheme.onErrorContainer,
                        ),
                        leadingContent = {
                            TintedIcon(R.drawable.symbol_notifications_off, scheme.onErrorContainer, 20.dp)
                        },
                        headlineContent = {
                            Text(
                                stringResource(R.string.stationAlerts_notificationsOff),
                                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium).withSkin(skin.labelFont),
                            )
                        },
                        trailingContent = {
                            TextButton(onClick = { openNotificationSettings(context, Channels.STATION_ALERTS) }) {
                                Text(
                                    stringResource(R.string.stationAlerts_openSettings),
                                    color = scheme.onErrorContainer,
                                )
                            }
                        },
                    )
                }
            }
        }
    }
}
