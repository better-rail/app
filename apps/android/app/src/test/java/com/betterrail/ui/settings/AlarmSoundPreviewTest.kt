package com.betterrail.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

// alarm-sound-preview.test.ts
class AlarmSoundPreviewTest {
    private fun playing(sound: String, id: Int) = AlarmSoundPreview(sound, id, playing = true)

    @Test
    fun showsAsPlayingOnlyOnceTheDeviceSaysItStarted() {
        val requested = reducePreview(null, PreviewAction.Play("road", 1))
        assertEquals(AlarmSoundPreview("road", 1, playing = false), requested)
        assertEquals(playing("road", 1), reducePreview(requested, PreviewAction.Started(1, true)))
    }

    @Test
    fun clearsWhenTheSoundCantPlayOrEnds() {
        assertNull(reducePreview(reducePreview(null, PreviewAction.Play("road", 1)), PreviewAction.Started(1, false)))
        assertNull(reducePreview(playing("road", 1), PreviewAction.Ended(1)))
        assertNull(reducePreview(playing("road", 1), PreviewAction.Stop))
    }

    @Test
    fun ignoresTheEndOfAPreviewItReplaced() {
        val replaced = reducePreview(playing("road", 1), PreviewAction.Play("wedding", 2))
        val started = reducePreview(replaced, PreviewAction.Started(2, true))
        assertEquals(playing("wedding", 2), reducePreview(started, PreviewAction.Ended(1)))
        assertEquals(replaced, reducePreview(replaced, PreviewAction.Ended(1)))
    }

    @Test
    fun ignoresAStartThatResolvesAfterANewerPreviewOrAStop() {
        val replaced = reducePreview(playing("road", 1), PreviewAction.Play("wedding", 2))
        assertEquals(replaced, reducePreview(replaced, PreviewAction.Started(1, true)))
        assertNull(reducePreview(null, PreviewAction.Started(1, true)))
        // The end arrived before the start
        val ended = reducePreview(reducePreview(null, PreviewAction.Play("road", 1)), PreviewAction.Ended(1))
        assertNull(reducePreview(ended, PreviewAction.Started(1, true)))
    }
}
