package com.betterrail.notifications

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import com.betterrail.R
import com.betterrail.ui.Feedback

/** The app's notification channels. Ids are shared with the RN app, so an upgrade keeps the rider's channel settings. */
object Channels {
    /** Recurring ride reminders (RN expo-notifications' "better-rail" channel) */
    const val REMINDERS = "better-rail"
    /** The quiet note that the arrival alarm moved with a delay */
    const val ALARM_UPDATES = "better-rail-alarm-updates"
    /** Disruptions at the stations the rider follows (the server sends them as data messages) */
    const val STATION_ALERTS = "better-rail-station-alerts"
    /** The rider's usual trains running late */
    const val DELAY_GUARD = "better-rail-delay-guard"

    /** Creates the channels the RN app set up at launch. */
    fun ensureAppChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = manager(context)
        manager.createNotificationChannel(NotificationChannel(REMINDERS, "Better Rail", NotificationManager.IMPORTANCE_HIGH))
        manager.createNotificationChannel(
            NotificationChannel(ALARM_UPDATES, "Better Rail Alarm Updates", NotificationManager.IMPORTANCE_LOW).apply {
                enableVibration(false)
                vibrationPattern = longArrayOf(0)
            },
        )
        // Named in the app language: this runs again when it changes
        val words = com.betterrail.data.ride.AppLanguages.localized(context)
        manager.createNotificationChannel(
            NotificationChannel(STATION_ALERTS, words.getString(R.string.stationAlerts_settingsTitle), NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
            },
        )
        manager.createNotificationChannel(
            NotificationChannel(DELAY_GUARD, words.getString(R.string.delayGuard_title), NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
            },
        )
    }

    /**
     * The channel to post on. In the debug quiet mode it's a silent, non-vibrating copy, since a channel's sound and
     * vibration are fixed once it exists; release builds never create the copies.
     */
    fun resolve(context: Context, id: String): String {
        if (!Feedback.quiet || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return id
        val quietId = "$id-quiet"
        val manager = manager(context)
        if (manager.getNotificationChannel(quietId) == null) {
            val original = manager.getNotificationChannel(id)
            manager.createNotificationChannel(
                NotificationChannel(quietId, "${original?.name ?: id} (quiet)", original?.importance ?: NotificationManager.IMPORTANCE_DEFAULT).apply {
                    setSound(null, null)
                    enableVibration(false)
                    vibrationPattern = null
                    lockscreenVisibility = original?.lockscreenVisibility ?: lockscreenVisibility
                },
            )
        }
        return quietId
    }

    private fun manager(context: Context) = context.getSystemService(NotificationManager::class.java)
}
