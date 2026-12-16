package com.betterrail

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import com.betterrail.data.push.RecurringRideReminder
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * Where a tapped recurring ride reminder lands. Not exported, so only the reminder's own PendingIntent reaches it;
 * it hands the reminder to the main activity in-process and never through the exported launcher intent.
 */
class ReminderActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // On disk too, so a process death before the main screen opens it doesn't lose it
        parse(intent)?.let {
            keep(this, it)
            pending.value = it
        }
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        finish()
    }

    companion object {
        /** The reminder the main activity hasn't opened yet */
        val pending = MutableStateFlow<RecurringRideReminder?>(null)

        private const val PREFS = "reminder_pending"

        private fun keep(context: Context, reminder: RecurringRideReminder) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString("id", reminder.recurringRideId).putInt("origin", reminder.originId).putInt("destination", reminder.destinationId)
                .putLong("departureAt", reminder.departureAt).commit()
        }

        /** A tapped reminder a process death kept from opening; null without one */
        fun restore(context: Context): RecurringRideReminder? {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val id = prefs.getString("id", null) ?: return null
            return RecurringRideReminder(id, prefs.getInt("origin", 0), prefs.getInt("destination", 0), prefs.getLong("departureAt", 0)).takeIf { it.originId != 0 && it.destinationId != 0 }
        }

        fun opened(context: Context, reminder: RecurringRideReminder) {
            pending.compareAndSet(reminder, null)
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().commit()
        }

        fun intent(context: Context, reminder: RecurringRideReminder): Intent = Intent(context, ReminderActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra("recurringRideId", reminder.recurringRideId)
            .putExtra("originId", reminder.originId)
            .putExtra("destinationId", reminder.destinationId)
            .putExtra("departureAt", reminder.departureAt)

        private fun parse(intent: Intent?): RecurringRideReminder? {
            intent ?: return null
            return RecurringRideReminder(
                intent.getStringExtra("recurringRideId") ?: return null,
                intent.getIntExtra("originId", 0).takeIf { it != 0 } ?: return null,
                intent.getIntExtra("destinationId", 0).takeIf { it != 0 } ?: return null,
                intent.getLongExtra("departureAt", 0).takeIf { it != 0L } ?: return null,
            )
        }
    }
}
