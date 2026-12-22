package com.betterrail.ui.status

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChangeIgnoreConsumed

/**
 * Before a row's click: a finger that slides along the row is not a tap. A click alone opens the row wherever on it the
 * finger lifts, as a sideways slide never scrolls the list (iOS StatusRowButtonStyle).
 */
internal fun Modifier.ignoreSlides(): Modifier = pointerInput(Unit) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        // Summed from the changes, which leave out the row's own movement under a still finger
        var travel = Offset.Zero
        var slid = false
        while (true) {
            val changes = awaitPointerEvent(PointerEventPass.Initial).changes
            changes.firstOrNull { it.id == down.id }?.let { travel += it.positionChangeIgnoreConsumed() }
            if (changes.size > 1 || travel.getDistance() > viewConfiguration.touchSlop) slid = true
            // The click waits for the last finger to lift
            if (changes.all { it.changedToUpIgnoreConsumed() }) {
                if (slid) changes.forEach { it.consume() }
                break
            }
            // The list scrolls, which cancels the click by itself and needs the lift for its fling
            if (awaitPointerEvent(PointerEventPass.Final).changes.any { it.isConsumed }) break
        }
    }
}
