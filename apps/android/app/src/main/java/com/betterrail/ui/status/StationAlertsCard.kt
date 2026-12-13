package com.betterrail.ui.status

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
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
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.status.DAY_TYPES
import com.betterrail.data.status.DayType
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.alertFor
import com.betterrail.data.status.alertLinesFor
import com.betterrail.data.status.knownDayTypes
import com.betterrail.data.status.toggleChoice
import com.betterrail.data.telemetry.Analytics
import com.betterrail.notifications.Channels
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme

/**
 * Following a station (RN use-station-alert.ts): whether it is followed, and turning that on (asking for the
 * notification permission first) or off. Shared by the bell on the station's card and the card's alerts section.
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
    val alert = alerts.alertFor(stationId)
    return StationAlertActions(
        alert = alert,
        permission = permission,
        turnOn = { onDone ->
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
 * The card for being told about a station (RN station-alerts-card.tsx): a switch, and once on, whether every line
 * calling there counts or only some, and whether always or only on some of the timetable's days. The server watches
 * the station from then on and pushes when its status changes.
 */
@Composable
fun StationAlertsCard(stationId: String, actions: StationAlertActions, rail: RailLines, texts: StatusTexts) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val alert = actions.alert
    val lines = remember(stationId) { rail.alertLinesFor(stationId) }
    // On while the permission dialog is up, so the switch doesn't snap back under it
    var turningOn by remember { mutableStateOf(false) }
    val on = alert != null || turningOn
    val denied = alert != null && actions.permission.granted == false

    Column(Modifier.fillMaxWidth().clip(CardShape).background(colors.secondaryBackground).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(
            Modifier.fillMaxWidth().toggleable(on, role = Role.Switch) { checked ->
                if (!checked) actions.turnOff()
                else {
                    turningOn = true
                    actions.turnOn { turningOn = false }
                }
            },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(R.string.stationAlerts_toggle), style = skin.label(17f, FontWeight.SemiBold), color = colors.text)
                Text(stringResource(R.string.stationAlerts_cardDescription), style = skin.label(14f), color = colors.label)
            }
            Switch(checked = on, onCheckedChange = null, colors = SwitchDefaults.colors(checkedTrackColor = colors.primary, checkedThumbColor = colors.whiteText))
        }

        if (denied) {
            Column(
                Modifier.fillMaxWidth().clip(CardShape).background(colors.destroy.tinted(0.1f))
                    .clickable(role = Role.Button) { openNotificationSettings(context, Channels.STATION_ALERTS) }.padding(12.dp),
            ) {
                Text(stringResource(R.string.stationAlerts_permissionDenied), style = skin.label(14f), color = colors.text)
                Text(stringResource(R.string.stationAlerts_openSettings), style = skin.label(14f, FontWeight.SemiBold), color = colors.link)
            }
        }

        if (alert != null && lines.isNotEmpty()) {
            ChoiceGroup(stringResource(R.string.stationAlerts_linesHint)) {
                ChoiceChip(stringResource(R.string.stationAlerts_allLines), null, alert.lineIds == null) {
                    if (alert.lineIds != null) actions.setLines(null)
                }
                lines.forEach { line ->
                    ChoiceChip(line.name.forLanguage(texts.language), line.color, alert.lineIds?.contains(line.id) == true) {
                        actions.setLines(toggleChoice(alert.lineIds, line.id, lines.map { it.id }))
                    }
                }
            }
        }

        if (alert != null) {
            val days = knownDayTypes(alert.dayTypes)
            ChoiceGroup(stringResource(R.string.stationAlerts_daysHint)) {
                ChoiceChip(stringResource(R.string.stationAlerts_always), null, days == null) {
                    if (days != null) actions.setDays(null)
                }
                DAY_TYPES.forEach { day ->
                    ChoiceChip(texts.dayTypeLabel(day), null, days?.contains(day) == true) {
                        actions.setDays(toggleChoice(days, day, DAY_TYPES))
                    }
                }
            }
            Text(stringResource(R.string.stationAlerts_nightHint), style = skin.label(13f), color = colors.label)
        }
    }
}

@Composable
private fun ChoiceGroup(hint: String, chips: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(hint, style = BetterRailTheme.skin.label(14f), color = BetterRailTheme.colors.label)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) { chips() }
    }
}

/** One option: a chip, filled while chosen, with the line's colour as a dot when it is a line. */
@Composable
private fun ChoiceChip(label: String, color: String?, selected: Boolean, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    FilterChip(
        selected = selected,
        onClick = onClick,
        label = { Text(label, maxLines = 1) },
        leadingIcon = color?.let { { Box(Modifier.size(10.dp).clip(CircleShape).background(parseHex(it))) } },
        colors = FilterChipDefaults.filterChipColors(
            selectedContainerColor = colors.primary,
            selectedLabelColor = colors.whiteText,
            selectedLeadingIconColor = colors.whiteText,
        ),
    )
}
