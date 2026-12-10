package com.betterrail.ui.ride

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.betterrail.R
import com.betterrail.data.ride.ARRIVAL_ALARM_LEAD_MINUTES
import com.betterrail.data.ride.EnableAlarmResult
import com.betterrail.data.ride.RideProgress
import com.betterrail.data.ride.RideState
import com.betterrail.data.ride.RideStatus
import com.betterrail.data.ride.arrivalAlarmStops
import com.betterrail.data.ride.epochToIsrael
import com.betterrail.data.ride.nextArrivalAlarmStop
import com.betterrail.data.ride.nextStopTrain
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.use12HourClock
import kotlinx.coroutines.delay

/** The secondary-colored "Start Ride" button; a tap while it's disabled says why (start-ride-button.tsx). */
@Composable
fun StartRideButton(loading: Boolean, enabled: Boolean, onClick: () -> Unit, onDisabledClick: () -> Unit, modifier: Modifier = Modifier) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val scale = minOf(LocalDensity.current.fontScale, 1.2f)
    Surface(
        onClick = {
            if (enabled) {
                haptics.perform(HapticFeedbackType.Confirm)
                onClick()
            } else {
                haptics.perform(HapticFeedbackType.Reject)
                onDisabledClick()
            }
        },
        enabled = !loading,
        shape = RoundedCornerShape(6.dp),
        color = if (enabled) colors.secondary else colors.disabled,
        shadowElevation = 4.dp,
        modifier = modifier.width((148 * scale).dp).heightIn(min = 55.dp),
    ) {
        Box(Modifier.padding(16.dp * scale), contentAlignment = Alignment.Center) {
            if (loading) {
                CircularProgressIndicator(Modifier.size(22.dp), color = colors.whiteText, strokeWidth = 2.5.dp)
            } else {
                Text(stringResource(R.string.ride_startRide), style = BetterRailTheme.skin.button(18f), color = colors.whiteText, textAlign = TextAlign.Center, maxLines = 1)
            }
        }
    }
}

/** What the bar says about the ride's progress (live-ride-sheet.tsx). */
@Composable
private fun progressText(ride: RideState, progress: RideProgress?): String {
    val minutes = progress?.minutesLeft ?: 0
    return when {
        ride.id == null || progress == null || progress.status == RideStatus.Loading -> stringResource(R.string.ride_activatingRide)
        progress.status == RideStatus.InTransit && minutes < 2 -> stringResource(R.string.ride_trainArriving)
        progress.status == RideStatus.InTransit -> stringResource(R.string.ride_arrivingIn, minutes)
        progress.status == RideStatus.Arrived -> stringResource(R.string.ride_arrived)
        (progress.status == RideStatus.WaitForTrain || progress.status == RideStatus.InExchange) && minutes < 1 -> stringResource(R.string.ride_departsNow)
        else -> stringResource(R.string.ride_departsIn, minutes)
    }
}

/** The bar pinned to the bottom of route details during a ride: progress, the alarm and Stop. */
@Composable
fun LiveRideSheet(
    ride: RideState,
    progress: RideProgress?,
    now: Long,
    stations: StationsRepository,
    onStop: () -> Unit,
    onEnableAlarm: (Int) -> Unit,
    onToggleAlarmStop: (Int) -> Unit,
    onTurnOffAlarm: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = BetterRailTheme.colors
    val twelveHour = use12HourClock()
    Column(modifier.fillMaxWidth().background(colors.tertiaryBackground)) {
        HorizontalDivider(color = if (colors.isDark) Color(0xFF454545) else Color(0xFFC6C6C6))
        Row(
            Modifier.fillMaxWidth().navigationBarsPadding().heightIn(min = 60.dp).padding(horizontal = 20.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Column(Modifier.weight(1f, fill = false)) {
                Text(progressText(ride, progress), style = BetterRailTheme.skin.label(20f, FontWeight.Bold), color = colors.success)
                ride.arrivalAlarm?.let { alarm ->
                    val next = nextArrivalAlarmStop(alarm.stops, now)
                    Text(
                        stringResource(R.string.ride_alarmSetFor, DateFormatting.time(epochToIsrael(next.fireDate), twelveHour)),
                        style = BetterRailTheme.skin.label(14f),
                        color = colors.text.copy(alpha = 0.6f),
                    )
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                if (ride.id != null) ArrivalAlarmButton(ride, now, stations, onEnableAlarm, onToggleAlarmStop, onTurnOffAlarm)
                StopButton(loading = ride.id == null, onClick = onStop)
            }
        }
    }
}

/** Disabled for a few seconds while the ride starts, so a quick start and stop can't race the request. */
@Composable
private fun StopButton(loading: Boolean, onClick: () -> Unit) {
    var disabled by remember { mutableStateOf(loading) }
    LaunchedEffect(loading) {
        if (loading) {
            delay(5_000)
        }
        disabled = false
    }
    val label = stringResource(R.string.ride_stopRide)
    Surface(
        onClick = onClick,
        enabled = !disabled,
        shape = CircleShape,
        color = BetterRailTheme.colors.stop,
        // Labelled while it shows the spinner too
        modifier = Modifier.size(42.5.dp).semantics { contentDescription = label },
    ) {
        Box(contentAlignment = Alignment.Center) {
            if (loading) CircularProgressIndicator(Modifier.size(20.dp), color = Color.White, strokeWidth = 2.dp)
            else TintedIcon(R.drawable.symbol_stop_filled, Color.White, 28.dp)
        }
    }
}

/** Rings before the rider's stops: lead times, the stops to ring before, and turning it off (arrival-alarm-button.android.tsx). */
@Composable
private fun ArrivalAlarmButton(
    ride: RideState,
    now: Long,
    stations: StationsRepository,
    onEnable: (Int) -> Unit,
    onToggleStop: (Int) -> Unit,
    onTurnOff: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val alarm = ride.arrivalAlarm
    var open by remember { mutableStateOf(false) }
    val nextAlarm = alarm?.let { DateFormatting.time(epochToIsrael(nextArrivalAlarmStop(it.stops, now).fireDate), twelveHour) }
    val label = stringResource(R.string.ride_alarmButton)
    Box {
        Surface(
            onClick = { open = true },
            shape = CircleShape,
            color = if (alarm != null) Color(0xFFFBA928) else colors.dimmer,
            modifier = Modifier.size(42.5.dp).semantics {
                contentDescription = label
                if (nextAlarm != null) stateDescription = nextAlarm
            },
        ) {
            Box(contentAlignment = Alignment.Center) {
                TintedIcon(R.drawable.symbol_alarm, if (alarm != null) Color.Black else colors.text, 24.dp)
            }
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            ARRIVAL_ALARM_LEAD_MINUTES.forEach { minutes ->
                MenuOption(stringResource(R.string.ride_alarmLeadOption, minutes), selected = alarm?.leadMinutes == minutes) {
                    open = false
                    onEnable(minutes)
                }
            }
            val route = ride.route
            if (route != null && route.trains.size > 1) {
                HorizontalDivider()
                val next = nextStopTrain(route, now)
                val chosen = arrivalAlarmStops(route, ride.arrivalAlarmStops, now)
                val pending = chosen.filter { it !in ride.arrivalAlarmRangStops }
                route.trains.forEachIndexed { index, train ->
                    val checked = index in chosen
                    // A stop passed or already rung is done, and the only one left to ring can't be unchecked
                    val disabled = next == -1 || index < next || index in ride.arrivalAlarmRangStops || (checked && pending == listOf(index))
                    MenuOption(stations[train.destinationStationId.toString()]?.name(language).orEmpty(), selected = checked, enabled = !disabled) {
                        open = false
                        onToggleStop(index)
                    }
                }
            }
            if (alarm != null) {
                HorizontalDivider()
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.ride_alarmTurnOff), color = colors.destroy) },
                    onClick = {
                        open = false
                        onTurnOff()
                    },
                )
            }
        }
    }
}

@Composable
private fun MenuOption(title: String, selected: Boolean, enabled: Boolean = true, onClick: () -> Unit) {
    DropdownMenuItem(
        text = { Text(title) },
        onClick = onClick,
        enabled = enabled,
        trailingIcon = if (selected) ({ Icon(Icons.Filled.Check, contentDescription = null) }) else null,
        colors = MenuDefaults.itemColors(),
    )
}

/** How setting the alarm went, as RN's alerts: the ones that need a setting offer to open it. */
@Composable
fun AlarmResultDialog(result: EnableAlarmResult, leadMinutes: Int, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val (title, message, settings) = when (result) {
        EnableAlarmResult.TooLate -> Triple(R.string.ride_alarmTooLateTitle, stringResource(R.string.ride_alarmTooLateMessage, leadMinutes), null)
        EnableAlarmResult.Denied -> Triple(R.string.ride_alarmDeniedTitle, stringResource(R.string.ride_alarmDeniedMessageAndroid), { SystemSettings.alarmPermissions(context) })
        EnableAlarmResult.EnabledWithoutFullScreen ->
            Triple(R.string.ride_alarmFullScreenTitle, stringResource(R.string.ride_alarmFullScreenMessage), { SystemSettings.fullScreenAlarm(context) })
        EnableAlarmResult.Failed -> Triple(null, stringResource(R.string.ride_alarmFailed), null)
        // Nothing to tell (the view model doesn't report it)
        EnableAlarmResult.Enabled -> return
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = title?.let { { Text(stringResource(it)) } },
        text = { Text(message) },
        confirmButton = {
            if (settings != null) {
                TextButton(onClick = {
                    onDismiss()
                    settings()
                }) { Text(stringResource(R.string.settings_title)) }
            } else {
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_ok)) }
            }
        },
        dismissButton = if (settings != null) ({ TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_cancel)) } }) else null,
    )
}
