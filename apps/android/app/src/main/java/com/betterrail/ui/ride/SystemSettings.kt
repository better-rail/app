package com.betterrail.ui.ride

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.liveride.LiveRideNotifier

/** The system settings pages the live ride and the arrival alarm send the rider to. */
object SystemSettings {
    fun notifications(context: Context) = open(
        context,
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName),
    )

    /** The live ride channel's own page, for when only that channel is off. */
    fun liveRideChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return notifications(context)
        open(
            context,
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, LiveRideNotifier.CHANNEL_ID),
        )
    }

    /** Android 16's Live Updates switch; devices without the page get the app's notification settings. */
    fun liveUpdates(context: Context) {
        val promotion = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA &&
            runCatching { context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)) }.isSuccess
        if (!promotion) notifications(context)
    }

    /** Whichever of exact alarms or notifications the alarm is missing. */
    fun alarmPermissions(context: Context) = open(
        context,
        if (!ArrivalAlarmScheduler.canScheduleExactAlarms(context) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, packageUri(context))
        } else {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        },
    )

    /** Lets the alarm take over the lock screen. */
    fun fullScreenAlarm(context: Context) = open(
        context,
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, packageUri(context))
        else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri(context)),
    )

    private fun packageUri(context: Context) = Uri.parse("package:${context.packageName}")

    private fun open(context: Context, intent: Intent) {
        try {
            context.startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri(context)))
        }
    }
}
