package com.betterrail.ui.status

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.betterrail.R
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.push.PushPermission
import com.betterrail.data.status.canFollow
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.findActivity
import com.betterrail.ui.ride.SystemSettings

/**
 * The notification permission for a feature, re-read whenever the screen resumes (it can change in the device
 * settings meanwhile), and [ensure]: ask for it when it isn't granted, pointing at the settings when it was refused
 * (RN use-push-permission.ts). With a channel, that channel muted counts as refused.
 */
@Stable
class PushPermissionState internal constructor(private val channelId: String?) {
    /** Null until first read */
    var granted by mutableStateOf<Boolean?>(null)
        internal set

    /**
     * Whether asking can still bring up the system's dialog: false once the permission was refused for good (or the
     * notifications were turned off in the settings), when only the settings can turn them back on (iOS `.denied`).
     */
    var canAsk by mutableStateOf(false)
        internal set

    internal var request: ((String, Int, Int, (Boolean) -> Unit) -> Unit)? = null

    /** Calls [onResult] with whether notifications are allowed, after asking if need be. [source] names the asker in analytics. */
    fun ensure(source: String, @StringRes deniedTitle: Int, @StringRes deniedMessage: Int, onResult: (Boolean) -> Unit) {
        request?.invoke(source, deniedTitle, deniedMessage, onResult) ?: onResult(false)
    }

    internal fun read(context: Context) {
        granted = PushPermission.granted(context, channelId)
        canAsk = granted != true && appMayAsk(context) && !refusedForGood(context)
    }
}

private class Denied(val title: Int, val message: Int)

@Composable
fun rememberPushPermission(channelId: String?, onGranted: () -> Unit = {}): PushPermissionState {
    val context = LocalContext.current
    val state = remember(channelId) { PushPermissionState(channelId) }
    var denied by remember { mutableStateOf<Denied?>(null) }
    var pending by remember { mutableStateOf<Triple<String, Denied, (Boolean) -> Unit>?>(null) }

    LifecycleResumeEffect(channelId) {
        state.read(context)
        onPauseOrDispose { }
    }

    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        state.read(context)
        val asked = pending ?: return@rememberLauncherForActivityResult
        pending = null
        val ok = state.granted == true
        if (ok) {
            Analytics.track("notification_permission_granted", mapOf("source" to asked.first))
            onGranted()
        } else {
            denied = asked.second
        }
        asked.third(ok)
    }

    state.request = { source, title, message, onResult ->
        state.read(context)
        when {
            state.granted == true -> onResult(true)
            // Android 13+ asks; a permission refused for good answers at once, and the dialog then points at the settings
            appMayAsk(context) -> {
                pending = Triple(source, Denied(title, message), onResult)
                markAsked(context)
                launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
            else -> {
                denied = Denied(title, message)
                onResult(false)
            }
        }
    }

    denied?.let { shown ->
        AlertDialog(
            onDismissRequest = { denied = null },
            title = { Text(stringResource(shown.title)) },
            text = { Text(stringResource(shown.message)) },
            confirmButton = {
                TextButton(onClick = {
                    denied = null
                    openNotificationSettings(context, channelId)
                }) { Text(stringResource(R.string.stationAlerts_openSettings)) }
            },
            dismissButton = { TextButton(onClick = { denied = null }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
    return state
}

/**
 * The server takes a limited number of stations: [allows] says whether one more fits, and when it doesn't, says so in a
 * dialog, so the list never holds more than the server would accept.
 */
@Stable
class StationLimitState internal constructor() {
    internal var shown by mutableStateOf(false)

    fun allows(alerts: List<StationAlert>, stationId: String): Boolean = alerts.canFollow(stationId).also { if (!it) shown = true }
}

@Composable
fun rememberStationLimit(): StationLimitState {
    val state = remember { StationLimitState() }
    if (state.shown) {
        AlertDialog(
            onDismissRequest = { state.shown = false },
            title = { Text(stringResource(R.string.stationAlerts_settingsTitle)) },
            text = { Text(stringResource(R.string.stationAlerts_stationLimit)) },
            confirmButton = { TextButton(onClick = { state.shown = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
    return state
}

/** Whether the app's notifications are off only for want of the Android 13+ runtime permission, which can be asked for. */
private fun appMayAsk(context: Context): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED

private const val ASKED_PREFS = "push_permission"
private const val ASKED_KEY = "asked"

private fun markAsked(context: Context) {
    context.getSharedPreferences(ASKED_PREFS, Context.MODE_PRIVATE).edit().putBoolean(ASKED_KEY, true).apply()
}

/**
 * Asked before, and the system no longer wants a rationale shown: the rider refused for good, and the dialog won't
 * come up again. (Before the first ask the rationale is false too, hence the note that it was asked.)
 */
private fun refusedForGood(context: Context): Boolean {
    val activity = context.findActivity() ?: return false
    val asked = context.getSharedPreferences(ASKED_PREFS, Context.MODE_PRIVATE).getBoolean(ASKED_KEY, false)
    return asked && !ActivityCompat.shouldShowRequestPermissionRationale(activity, Manifest.permission.POST_NOTIFICATIONS)
}

/** The app's notification settings, or the feature's channel page when only that channel is off. */
fun openNotificationSettings(context: Context, channelId: String?) {
    val appOff = !NotificationManagerCompat.from(context).areNotificationsEnabled()
    if (appOff || channelId == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return SystemSettings.notifications(context)
    try {
        context.startActivity(
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, channelId),
        )
    } catch (e: ActivityNotFoundException) {
        SystemSettings.notifications(context)
    }
}
