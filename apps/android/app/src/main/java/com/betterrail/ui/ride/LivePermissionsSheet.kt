package com.betterrail.ui.ride

import com.betterrail.data.ride.canStartRide
import android.Manifest
import android.app.Activity
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.betterrail.R
import com.betterrail.data.ride.NotificationPermissionState
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet

/**
 * What a live ride needs before it starts: notifications, exact alarms and, on Android 16, Live Updates
 * (live-permissions-screen.android.tsx). Each row grants its permission; Start Ride is enabled once the first two are.
 */
@Composable
fun LivePermissionsSheet(
    permissions: NotificationPermissionState?,
    onRefresh: () -> Unit,
    onStartRide: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val context = LocalContext.current
    var showNotificationsOff by remember { mutableStateOf(false) }
    // Returning from a settings page is the only sign a permission changed
    LifecycleResumeEffect(Unit) {
        onRefresh()
        onPauseOrDispose { }
    }
    val requestNotifications = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        onRefresh()
        // No dialog showed, or the rider declined: only the system settings can turn notifications on now
        if (!granted) showNotificationsOff = true
    }
    val grantNotifications = {
        val activity = context as? Activity
        if (NotificationManagerCompat.from(context).areNotificationsEnabled()) {
            // The app may post, but the live ride's own channel is off
            SystemSettings.liveRideChannel(context)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && activity != null) {
            requestNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            showNotificationsOff = true
        }
    }

    val rows = buildList {
        add(Triple(stringResource(R.string.ride_notificationPermission3), permissions?.granted == true, grantNotifications))
        add(Triple(stringResource(R.string.ride_notificationPermission4), permissions?.canScheduleExactAlarms == true, { SystemSettings.alarmPermissions(context) }))
        if (permissions?.canPromoteOngoing != null) {
            add(Triple(stringResource(R.string.ride_notificationPermissionLiveUpdates), permissions.canPromoteOngoing, { SystemSettings.liveUpdates(context) }))
        }
    }
    val canStart = canStartRide(permissions)

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberBottomSheetState(initialValue = SheetValue.Hidden, enabledValues = setOf(SheetValue.Hidden, SheetValue.Expanded)), containerColor = BetterRailTheme.colors.formSheet) {
        Column(
            // Taller than a phone in landscape, which would squash the button
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text(stringResource(R.string.ride_notificationPermission1), style = BetterRailTheme.skin.label(18f), color = colors.text, textAlign = TextAlign.Center)
            Text(stringResource(R.string.ride_notificationPermission2), style = BetterRailTheme.skin.label(18f), color = colors.text, textAlign = TextAlign.Center)
            Column(Modifier.fillMaxWidth().padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                rows.forEachIndexed { index, (label, permitted, grant) ->
                    // Grouped rows, as in Android 16 Settings: large outer corners, small inner ones
                    val top = if (index == 0) 20.dp else 4.dp
                    val bottom = if (index == rows.lastIndex) 20.dp else 4.dp
                    ListItem(
                        trailingContent = {
                            if (permitted) {
                                Icon(Icons.Filled.Check, contentDescription = null, tint = colors.success, modifier = Modifier.size(24.dp))
                            } else {
                                FilledTonalButton(onClick = grant) { Text(stringResource(R.string.common_allow), style = BetterRailTheme.skin.label(16f)) }
                            }
                        },
                        colors = ListItemDefaults.colors(containerColor = colors.inputBackground),
                        modifier = Modifier.clip(RoundedCornerShape(topStart = top, topEnd = top, bottomStart = bottom, bottomEnd = bottom)),
                    ) {
                        Text(label, style = BetterRailTheme.skin.label(17f), color = colors.text)
                    }
                }
            }
            Button(
                onClick = onStartRide,
                enabled = canStart,
                colors = ButtonDefaults.buttonColors(
                    containerColor = colors.primary,
                    contentColor = colors.whiteText,
                    disabledContainerColor = colors.disabled,
                    disabledContentColor = colors.whiteText,
                ),
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp).height(56.dp),
            ) {
                Text(stringResource(R.string.ride_startRide), style = BetterRailTheme.skin.label(18f, FontWeight.Medium))
            }
        }
    }

    if (showNotificationsOff) {
        AlertDialog(
            onDismissRequest = { showNotificationsOff = false },
            title = { Text(stringResource(R.string.ride_notificationsDisabledTitle)) },
            text = { Text(stringResource(R.string.ride_notificationsDisabledMessage)) },
            confirmButton = {
                TextButton(onClick = {
                    showNotificationsOff = false
                    SystemSettings.notifications(context)
                }) { Text(stringResource(R.string.settings_title)) }
            },
            dismissButton = { TextButton(onClick = { showNotificationsOff = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
}

/** A ride is already running: starting another stops it first (RN's "ride exists" alert, a real choice). */
@Composable
fun RideExistsDialog(onStartNew: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.ride_rideExistsTitle)) },
        text = { Text(stringResource(R.string.ride_rideExistsMessage)) },
        confirmButton = { TextButton(onClick = onStartNew) { Text(stringResource(R.string.ride_startNewRide)) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_cancel)) } },
    )
}
