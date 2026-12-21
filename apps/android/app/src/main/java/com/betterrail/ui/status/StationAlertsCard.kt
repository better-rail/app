package com.betterrail.ui.status

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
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
    val scheme = MaterialTheme.colorScheme
    val skin = BetterRailTheme.skin
    val context = LocalContext.current
    val alert = actions.alert
    val lines = remember(stationId) { rail.alertLinesFor(stationId) }
    // On while the permission dialog is up, so the switch doesn't snap back under it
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
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        stringResource(R.string.stationAlerts_toggle),
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                        color = scheme.onSurface,
                    )
                    Text(
                        stringResource(R.string.stationAlerts_cardDescription),
                        style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                        color = scheme.onSurfaceVariant,
                    )
                }
                Switch(
                    checked = on,
                    onCheckedChange = null,
                    thumbContent = if (on) {
                        {
                            Icon(
                                Icons.Filled.Check,
                                contentDescription = null,
                                modifier = Modifier.size(SwitchDefaults.IconSize),
                            )
                        }
                    } else {
                        null
                    },
                    colors = SwitchDefaults.colors(
                        checkedTrackColor = scheme.primary,
                        checkedThumbColor = scheme.onPrimary,
                        checkedIconColor = scheme.primary,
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
                    color = colors.destroy.tinted(if (colors.isDark) 0.16f else 0.10f),
                    border = BorderStroke(1.dp, colors.destroy.copy(alpha = 0.35f)),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp)
                        .padding(bottom = 14.dp)
                        .semantics(mergeDescendants = true) { role = Role.Button },
                ) {
                    Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(
                            stringResource(R.string.stationAlerts_permissionDenied),
                            style = MaterialTheme.typography.bodyMedium.withSkin(skin.labelFont),
                            color = scheme.onSurface,
                        )
                        Text(
                            stringResource(R.string.stationAlerts_openSettings),
                            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold).withSkin(skin.labelFont),
                            color = colors.link,
                        )
                    }
                }
            }

            AnimatedVisibility(
                visible = alert != null,
                enter = expandVertically() + fadeIn(),
                exit = shrinkVertically() + fadeOut(),
            ) {
                if (alert != null) {
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 16.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        HorizontalDivider(thickness = 0.5.dp, color = scheme.outlineVariant.copy(alpha = 0.55f))
                        if (lines.isNotEmpty()) {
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
                        Text(
                            stringResource(R.string.stationAlerts_nightHint),
                            style = MaterialTheme.typography.bodySmall.withSkin(skin.labelFont),
                            color = scheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ChoiceGroup(hint: String, chips: @Composable () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            hint,
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Medium).withSkin(BetterRailTheme.skin.labelFont),
            color = scheme.onSurfaceVariant,
        )
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) { chips() }
    }
}

/** One option: an M3 FilterChip, filled while chosen, with the line's colour as a crisp dot when it is a line. */
@Composable
private fun ChoiceChip(label: String, color: String?, selected: Boolean, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    FilterChip(
        selected = selected,
        onClick = onClick,
        shape = RoundedCornerShape(12.dp),
        label = {
            Text(
                label,
                style = MaterialTheme.typography.labelLarge.withSkin(BetterRailTheme.skin.labelFont),
                maxLines = 1,
            )
        },
        leadingIcon = color?.let {
            {
                val dotModifier = Modifier
                    .size(10.dp)
                    .clip(CircleShape)
                    .background(parseHex(it))
                    .then(if (selected) Modifier.border(1.dp, Color.White.copy(alpha = 0.85f), CircleShape) else Modifier)
                Box(dotModifier)
            }
        },
        colors = FilterChipDefaults.filterChipColors(
            containerColor = statusInsetContainer(),
            labelColor = scheme.onSurface,
            selectedContainerColor = scheme.primary,
            selectedLabelColor = scheme.onPrimary,
            selectedLeadingIconColor = scheme.onPrimary,
        ),
        border = FilterChipDefaults.filterChipBorder(
            enabled = true,
            selected = selected,
            borderColor = scheme.outlineVariant.copy(alpha = 0.7f),
            selectedBorderColor = Color.Transparent,
        ),
    )
}
