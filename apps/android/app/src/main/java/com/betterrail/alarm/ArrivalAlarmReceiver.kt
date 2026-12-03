package com.betterrail.alarm

import android.app.AlarmManager
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class ArrivalAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_FIRE -> {
                val train = intent.getIntExtra(EXTRA_TRAIN, -1)
                val fireDate = intent.getLongExtra(EXTRA_FIRE_DATE, -1)
                val stop = ArrivalAlarmScheduler.markRang(context, train, fireDate)
                if (stop != null) {
                    // Start the service right away: the exact alarm only exempts this moment from the
                    // background foreground-service start restrictions.
                    ArrivalAlarmService.start(context, stop.title)
                }
            }

            // The alarm notification's Stop, and its swipe away
            ACTION_STOP_RINGING -> {
                ArrivalAlarmService.stopRinging()
                // The fallback notification, when the service couldn't take the foreground
                (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(ArrivalAlarmService.NOTIFICATION_ID)
            }

            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED -> ArrivalAlarmScheduler.restore(context)
        }
    }

    companion object {
        const val ACTION_FIRE = "com.betterrail.alarm.ACTION_FIRE"
        const val ACTION_STOP_RINGING = "com.betterrail.alarm.ACTION_STOP_RINGING"
        const val EXTRA_TRAIN = "train"
        const val EXTRA_FIRE_DATE = "fireDate"
    }
}
