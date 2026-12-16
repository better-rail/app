package com.betterrail.ui.settings

/**
 * The preview the sound picker started last (alarm-sound-preview.ts). `playing` once the device says the sound
 * started; each preview gets a new id, so news about one it replaced doesn't touch it.
 */
data class AlarmSoundPreview(val sound: String, val id: Int, val playing: Boolean)

sealed interface PreviewAction {
    data class Play(val sound: String, val id: Int) : PreviewAction
    data class Started(val id: Int, val isPlaying: Boolean) : PreviewAction
    data class Ended(val id: Int) : PreviewAction
    data object Stop : PreviewAction
}

fun reducePreview(preview: AlarmSoundPreview?, action: PreviewAction): AlarmSoundPreview? = when (action) {
    is PreviewAction.Play -> AlarmSoundPreview(action.sound, action.id, playing = false)
    is PreviewAction.Started -> when {
        preview?.id != action.id -> preview
        action.isPlaying -> preview.copy(playing = true)
        else -> null
    }
    is PreviewAction.Ended -> if (preview?.id == action.id) null else preview
    PreviewAction.Stop -> null
}

/** The sounds in the order the picker lists them (arrival-alarm-sounds.ts). */
val ARRIVAL_ALARM_SOUNDS = listOf("default", "road", "wedding", "sleepy", "snooze", "morning", "cancan", "squeaky")
