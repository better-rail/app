package com.betterrail.alarm

import android.content.Context
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.betterrail.ui.Feedback

/** Plays an arrival alarm sound once from the sound picker, on the alarm stream so it's as loud as the alarm. */
object ArrivalAlarmSoundPreview {
    private const val TAG = "ArrivalAlarmPreview"

    // The system's alarm sound can be long or loop forever, so a preview of it stops by itself.
    private const val MAX_PREVIEW_MS = 30_000L
    private const val QUIET_PREVIEW_MS = 3_000L

    private val handler = Handler(Looper.getMainLooper())
    private val stopRunnable = Runnable { stopNow() }
    private var player: MediaPlayer? = null
    private var onEnded: (() -> Unit)? = null
    private var focusRequest: AudioFocusRequest? = null
    private var audio: AudioManager? = null

    /**
     * Calls `done` with false when no sound could play. Otherwise calls `onEnded` once the sound stops playing,
     * for any reason: it finished, hit the time limit, was stopped, or another preview or the alarm replaced it.
     */
    fun play(context: Context, sound: ArrivalAlarmSound, onEnded: () -> Unit, done: (Boolean) -> Unit) {
        val app = context.applicationContext
        handler.post {
            stopNow()
            // A ringing alarm isn't interrupted by a preview.
            val isPlaying = !ArrivalAlarmService.isRinging && start(app, sound)
            if (isPlaying) this.onEnded = onEnded
            done(isPlaying)
        }
    }

    fun stop() {
        handler.post { stopNow() }
    }

    private fun start(context: Context, sound: ArrivalAlarmSound): Boolean {
        // Debug quiet mode: "plays" in silence for a few seconds, so the picker's playing state can still be checked
        if (Feedback.quiet) {
            handler.postDelayed(stopRunnable, QUIET_PREVIEW_MS)
            return true
        }
        for (uri in sound.uris(context)) {
            val mediaPlayer = MediaPlayer()
            try {
                mediaPlayer.setAudioAttributes(ArrivalAlarmService.ALARM_AUDIO)
                mediaPlayer.setDataSource(context, uri)
                mediaPlayer.isLooping = false
                mediaPlayer.setOnCompletionListener { if (player === it) stopNow() }
                mediaPlayer.prepare()
            } catch (e: Exception) {
                mediaPlayer.release()
                continue
            }

            requestFocus(context)
            player = mediaPlayer
            try {
                mediaPlayer.start()
            } catch (e: IllegalStateException) {
                stopNow()
                continue
            }
            handler.postDelayed(stopRunnable, MAX_PREVIEW_MS)
            return true
        }
        Log.w(TAG, "No playable sound for ${sound.id}")
        return false
    }

    private fun requestFocus(context: Context) {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        this.audio = audio
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(ArrivalAlarmService.ALARM_AUDIO)
                .build()
                .also(audio::requestAudioFocus)
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(null, AudioManager.STREAM_ALARM, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        }
    }

    private fun stopNow() {
        handler.removeCallbacks(stopRunnable)
        player?.run {
            try {
                stop()
            } catch (e: IllegalStateException) {
            }
            release()
        }
        player = null
        val ended = onEnded
        onEnded = null
        ended?.invoke()

        val audio = audio ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let(audio::abandonAudioFocusRequest)
        } else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(null)
        }
        focusRequest = null
        this.audio = null
    }
}
