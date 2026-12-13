package com.betterrail

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import com.betterrail.data.push.AlertTarget
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * Where a tapped station alert or Delay Notification lands. Not exported, so only the alert's own PendingIntent
 * reaches it; it hands the target to the main activity in-process, as [ReminderActivity] does.
 */
class AlertActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val extras = intent?.extras
        val data = extras?.keySet()?.associateWith { extras.getString(it) }.orEmpty()
        AlertTarget.parse(data)?.let { pending.value = it }
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        finish()
    }

    companion object {
        /** The alert the main activity hasn't opened yet */
        val pending = MutableStateFlow<AlertTarget?>(null)

        fun intent(context: Context, data: Map<String, String>): Intent = Intent(context, AlertActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .apply { data.forEach { (key, value) -> putExtra(key, value) } }
    }
}
