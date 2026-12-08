package com.betterrail.alarm

import android.content.Context
import android.media.RingtoneManager
import android.net.Uri
import com.betterrail.R

/** What the arrival alarm rings with: the system's alarm sound, or one of the app's ringtones. */
enum class ArrivalAlarmSound(
    /** The id the app sends and the alarm state stores */
    val id: String,
    private val resource: Int?,
    /** Loops until the alarm stops, or plays once while the alarm keeps vibrating */
    val loops: Boolean,
) {
    DEFAULT("default", null, true),
    ROAD("road", R.raw.alarm_road, true),
    WEDDING("wedding", R.raw.alarm_wedding, true),
    SLEEPY("sleepy", R.raw.alarm_sleepy, true),
    SNOOZE("snooze", R.raw.alarm_snooze, false),
    MORNING("morning", R.raw.alarm_morning, false),
    // The file already holds the tune's two phrases, so once is twice.
    CANCAN("cancan", R.raw.alarm_cancan, false),
    SQUEAKY("squeaky", R.raw.alarm_squeaky, false);

    /** The app's own file, or null for the system's sound */
    fun ringtoneUri(context: Context): Uri? = resource?.let { Uri.parse("android.resource://${context.packageName}/$it") }

    /** The sounds to try, in order: the ringtone, then the system's alarm sounds in case it can't play */
    fun uris(context: Context): List<Uri> = listOfNotNull(
        ringtoneUri(context),
        RingtoneManager.getActualDefaultRingtoneUri(context, RingtoneManager.TYPE_ALARM),
        RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM),
        RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
        RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
    )

    companion object {
        /** Unknown ids, like one from a newer app version, ring with the system's sound. */
        fun fromId(id: String?): ArrivalAlarmSound = entries.find { it.id == id } ?: DEFAULT
    }
}
